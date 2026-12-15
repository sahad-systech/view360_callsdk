// Checks (and optionally fixes) the native setup a host app needs for
// view360_call: Android permissions/activity flags and iOS Info.plist keys.
//
//   dart run view360_call:doctor            # report only
//   dart run view360_call:doctor --fix      # add what is missing
//   dart run view360_call:doctor path/to/app
import 'dart:io';

const _androidPermissions = [
  'INTERNET',
  'ACCESS_NETWORK_STATE',
  'CHANGE_NETWORK_STATE',
  'RECORD_AUDIO',
  'CAMERA',
  'MODIFY_AUDIO_SETTINGS',
  'POST_NOTIFICATIONS',
  'USE_FULL_SCREEN_INTENT',
  'VIBRATE',
  'WAKE_LOCK',
  'FOREGROUND_SERVICE',
  'FOREGROUND_SERVICE_PHONE_CALL',
  'FOREGROUND_SERVICE_MICROPHONE',
];

const _activityAttributes = {
  'android:showWhenLocked': 'true',
  'android:turnScreenOn': 'true',
};

const _iosBackgroundModes = ['fetch', 'remote-notification', 'voip', 'audio'];

const _iosUsageStrings = {
  'NSMicrophoneUsageDescription':
      'This app requires microphone access for audio/video calling.',
  'NSCameraUsageDescription':
      'This app requires camera access for video calling.',
};

int _problems = 0;
int _fixed = 0;

void _ok(String m) => stdout.writeln('  ✓ $m');
void _fixedMsg(String m) {
  _fixed++;
  stdout.writeln('  ➕ fixed: $m');
}

void _problem(String m) {
  _problems++;
  stdout.writeln('  ✗ $m');
}

void main(List<String> args) {
  final fix = args.contains('--fix');
  final paths = args.where((a) => !a.startsWith('--')).toList();
  final root = Directory(paths.isEmpty ? '.' : paths.first);

  if (!File('${root.path}/pubspec.yaml').existsSync()) {
    stderr.writeln('No pubspec.yaml in ${root.path}. Run from the app root.');
    exit(2);
  }

  stdout.writeln('view360_call doctor (${fix ? "fix" : "check"} mode)\n');
  _checkAndroid(root, fix);
  _checkIos(root, fix);

  stdout.writeln('');
  if (_problems == 0) {
    stdout.writeln(
      _fixed == 0 ? 'All good.' : 'Done: $_fixed item(s) fixed. All good.',
    );
  } else {
    stdout.writeln(
      '$_problems issue(s) remaining'
      '${fix ? "" : " — re-run with --fix to patch what can be patched"}.',
    );
    exit(1);
  }
}

// --- Android ---

void _checkAndroid(Directory root, bool fix) {
  stdout.writeln('Android');
  final file = File('${root.path}/android/app/src/main/AndroidManifest.xml');
  if (!file.existsSync()) {
    _problem('AndroidManifest.xml not found (no android/ folder?)');
    return;
  }
  var xml = file.readAsStringSync();
  var changed = false;

  for (final p in _androidPermissions) {
    final name = 'android.permission.$p';
    if (xml.contains('"$name"')) continue;
    if (fix) {
      xml = xml.replaceFirstMapped(
        RegExp(r'(<manifest[^>]*>)'),
        (m) => '${m[1]}\n    <uses-permission android:name="$name"/>',
      );
      changed = true;
      _fixedMsg('added permission $p');
    } else {
      _problem('missing permission $p');
    }
  }

  final activity = RegExp(
    r'<activity\b[^>]*android:name="[^"]*MainActivity"[^>]*>',
  ).firstMatch(xml);
  if (activity == null) {
    _problem('MainActivity declaration not found');
  } else {
    final tag = activity[0]!;
    var newTag = tag;
    _activityAttributes.forEach((attr, value) {
      if (RegExp('$attr="$value"').hasMatch(tag)) return;
      if (fix) {
        newTag = newTag.replaceFirst(
          RegExp(r'<activity\b'),
          '<activity $attr="$value"',
        );
        changed = true;
        _fixedMsg('set $attr="$value" on MainActivity');
      } else {
        _problem('MainActivity needs $attr="$value"');
      }
    });
    if (newTag != tag) xml = xml.replaceFirst(tag, newTag);
  }

  if (changed) file.writeAsStringSync(xml);
  if (_problems == 0 && !changed) _ok('manifest permissions and activity flags');

  final gs = File('${root.path}/android/app/google-services.json');
  gs.existsSync()
      ? _ok('google-services.json present')
      : _problem('android/app/google-services.json missing (Firebase)');
}

// --- iOS ---

void _checkIos(Directory root, bool fix) {
  stdout.writeln('iOS');
  final file = File('${root.path}/ios/Runner/Info.plist');
  if (!file.existsSync()) {
    _problem('Info.plist not found (no ios/ folder?)');
    return;
  }
  var plist = file.readAsStringSync();
  var changed = false;

  // Background modes.
  final modes = RegExp(
    r'<key>UIBackgroundModes</key>\s*<array>(.*?)</array>',
    dotAll: true,
  ).firstMatch(plist);
  if (modes == null) {
    if (fix) {
      final items = _iosBackgroundModes
          .map((m) => '\t\t<string>$m</string>')
          .join('\n');
      plist = _insertBeforeEnd(
        plist,
        '\t<key>UIBackgroundModes</key>\n\t<array>\n$items\n\t</array>\n',
      );
      changed = true;
      _fixedMsg('added UIBackgroundModes');
    } else {
      _problem('UIBackgroundModes missing');
    }
  } else {
    for (final m in _iosBackgroundModes) {
      if (modes[1]!.contains('<string>$m</string>')) continue;
      if (fix) {
        plist = plist.replaceFirst(
          modes[0]!,
          modes[0]!.replaceFirst('</array>', '\t<string>$m</string>\n\t</array>'),
        );
        changed = true;
        _fixedMsg('added background mode "$m"');
      } else {
        _problem('background mode "$m" missing');
      }
    }
  }

  _iosUsageStrings.forEach((key, text) {
    if (plist.contains('<key>$key</key>')) return;
    if (fix) {
      plist = _insertBeforeEnd(
        plist,
        '\t<key>$key</key>\n\t<string>$text</string>\n',
      );
      changed = true;
      _fixedMsg('added $key');
    } else {
      _problem('$key missing');
    }
  });

  if (changed) file.writeAsStringSync(plist);

  // Things that cannot be patched safely from here.
  final entitlements = Directory('${root.path}/ios/Runner')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.entitlements'));
  final hasAps = entitlements.any(
    (f) => f.readAsStringSync().contains('aps-environment'),
  );
  hasAps
      ? _ok('Push Notifications entitlement (aps-environment)')
      : _problem(
          'Push Notifications capability missing — add it in Xcode '
          '(Signing & Capabilities)',
        );

  File('${root.path}/ios/Runner/GoogleService-Info.plist').existsSync()
      ? _ok('GoogleService-Info.plist present')
      : _problem('ios/Runner/GoogleService-Info.plist missing (Firebase)');

  stdout.writeln(
    '  ℹ Also upload your APNs key to Firebase, and enable Background Modes '
    '(Voice over IP, Audio, Remote notifications) in Xcode.',
  );
}

String _insertBeforeEnd(String plist, String entry) {
  final i = plist.lastIndexOf('</dict>');
  return i < 0 ? plist : plist.replaceRange(i, i, entry);
}
