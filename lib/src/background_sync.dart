import 'dart:io';
import 'package:flutter/services.dart';

class BackgroundSync {
  static const _channel = MethodChannel('field_visit/background_sync');

  static Future<void> schedule() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('schedule');
    } on PlatformException {
      // The local queue remains available to foreground sync and later scheduling.
    } on MissingPluginException {
      // A freshly rebuilt Android runner is required for background work.
    }
  }
}
