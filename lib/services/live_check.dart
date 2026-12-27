import 'dart:math';
import 'dart:ui';

import 'package:alarm/alarm.dart';
import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter/foundation.dart';

import 'alarm_service.dart';
import 'holodex_api.dart';
import 'settings_store.dart';

/// After the scheduled time, poll Holodex this often until the stream is live...
const liveCheckInterval = Duration(minutes: 1);

/// ...for at most this long after the scheduled start.
const liveCheckWindow = Duration(minutes: 60);

/// While Holodex says "too many requests", wait at least this long between checks.
const rateLimitedCheckInterval = Duration(minutes: 5);

enum LiveCheckDecision { ringLive, checkAgain, stop }

/// When to check again: normally in [liveCheckInterval]; while rate-limited,
/// not before the limit lifts and at least [rateLimitedCheckInterval] from now.
DateTime nextLiveCheckTime(DateTime now, DateTime? rateLimitedUntil) {
  if (rateLimitedUntil == null || !rateLimitedUntil.isAfter(now)) {
    return now.add(liveCheckInterval);
  }
  final slow = now.add(rateLimitedCheckInterval);
  return rateLimitedUntil.isAfter(slow) ? rateLimitedUntil : slow;
}

/// What to do after one status check. [status] is null when the request failed.
LiveCheckDecision decideLiveCheck({
  required String? status,
  required DateTime scheduled,
  required DateTime now,
  Duration window = liveCheckWindow,
}) {
  if (status == 'live') return LiveCheckDecision.ringLive;
  if (status == 'past' || status == 'missing') return LiveCheckDecision.stop; // ended / deleted
  if (now.isAfter(scheduled.add(window))) return LiveCheckDecision.stop; // gave up waiting
  return LiveCheckDecision.checkAgain; // upcoming, new, or the request failed
}

/// Exact, wake-up alarm that runs [liveCheckCallback] even if the app is closed.
/// Uses the stream's alarm id (a separate namespace from the ringing alarms).
/// Adds 0-30 s of jitter so users sharing the app key don't all hit Holodex
/// in the same second when a popular stream is due.
Future<void> scheduleLiveCheck(WatchedStream w, DateTime at) async {
  if (w.isPlaceholder || w.liveRung) return;
  await AndroidAlarmManager.oneShotAt(
    at.add(Duration(seconds: Random().nextInt(30))),
    w.alarmId,
    liveCheckCallback,
    exact: true,
    wakeup: true,
    allowWhileIdle: true,
    rescheduleOnReboot: true,
  );
}

Future<void> cancelLiveCheck(int alarmId) => AndroidAlarmManager.cancel(alarmId);

/// Runs in a background isolate started by AlarmManager.
@pragma('vm:entry-point')
Future<void> liveCheckCallback(int alarmId) async {
  DartPluginRegistrant.ensureInitialized();
  await Alarm.init();
  final store = await SettingsStore.open();
  final w = store.watchedByAlarmId(alarmId);
  if (w == null || w.liveRung) return; // alarm switched off, or already rang

  String? status;
  if (!store.isRateLimited(DateTime.now())) {
    try {
      status = await HolodexApi(store.apiKey).fetchStatus(w.videoId);
    } on HolodexRateLimited catch (e) {
      await store.setRateLimitedUntil(e.until);
    } catch (e) {
      debugPrint('Live check for ${w.videoId} failed: $e'); // treated as "check again"
    }
  }

  final now = DateTime.now();
  switch (decideLiveCheck(status: status, scheduled: w.startScheduled, now: now)) {
    case LiveCheckDecision.ringLive:
      await AlarmService.ringLive(store, w);
    case LiveCheckDecision.checkAgain:
      await scheduleLiveCheck(w, nextLiveCheckTime(now, store.rateLimitedUntil));
    case LiveCheckDecision.stop:
      break;
  }
}
