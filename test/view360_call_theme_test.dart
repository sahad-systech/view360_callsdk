// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view360_call/view360_call.dart';

void main() {
  testWidgets('of(context) falls back to the default theme', (tester) async {
    late View360CallTheme found;
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          found = View360CallTheme.of(context);
          return const SizedBox();
        },
      ),
    );
    expect(found.accent, const Color(0xFF38BDF8));
  });

  testWidgets('scope overrides only the given colors', (tester) async {
    late View360CallTheme found;
    await tester.pumpWidget(
      View360CallThemeScope(
        theme: const View360CallTheme(accent: Color(0xFFFF6A00)),
        child: Builder(
          builder: (context) {
            found = View360CallTheme.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(found.accent, const Color(0xFFFF6A00));
    expect(found.surface, const Color(0xFF1E293B));
  });
}
