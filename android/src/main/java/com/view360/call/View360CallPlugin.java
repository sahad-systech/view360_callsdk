package com.view360.call;

import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;

/**
 * Entry point Flutter needs to build this module. It exists to merge the
 * call SDK's Android manifest (permissions) into the host app; there is no
 * native behavior to run.
 */
public class View360CallPlugin implements FlutterPlugin {
    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {}

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {}
}
