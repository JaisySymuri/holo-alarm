import 'package:alarm/alarm.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'alarm_service.dart';
import 'settings_store.dart';

const _channel = MethodChannel('dev.holoalarm/alarm_launch');

/// Only plain https links with a host may be opened (docs/SECURITY.md).
/// Placeholder links come from Holodex and are untrusted: this blocks
/// `intent:`, `file:`, `javascript:`, `http:` and anything else.
bool isSafeExternalUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}

/// Opens [url] in an external app (YouTube, browser). Returns false, and opens
/// nothing, if the link is not a safe https link.
Future<bool> openExternal(String url) async {
  if (!isSafeExternalUrl(url)) return false;
  return launchUrl(Uri.parse(url.trim()), mode: LaunchMode.externalApplication);
}

/// If the app was opened by tapping a ringing alarm notification, stop the alarm
/// and jump straight to the stream on YouTube. Call on startup and on every resume.
/// Returns true if it handled an alarm tap.
Future<bool> handleAlarmLaunch() async {
  final int? alarmId = await _channel.invokeMethod<int>('consumeAlarmLaunch');
  if (alarmId == null) return false;

  await Alarm.stop(alarmId);

  if (alarmId == testAlarmId) {
    await openExternal('https://www.youtube.com/');
    return true;
  }
  final store = await SettingsStore.open();
  final w = store.watchedByAlarmId(alarmId);
  if (w != null) {
    await openExternal(w.watchUrl);
    return true;
  }
  return false;
}
