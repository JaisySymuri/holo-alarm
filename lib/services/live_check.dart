import 'dart:math';
import 'dart:ui';

import 'package:alarm/alarm.dart';
import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter/foundation.dart';

import 'alarm_service.dart';
import 'background_sync.dart';
import 'holodex_api.dart';
import 'settings_store.dart';

/// After the scheduled time, poll Holodex this often until the stream is live...
const liveCheckInterval = Duration(minutes: 1);

/// ...for at most this long after the scheduled start.
const liveCheckWindow = Duration(minutes: 60);

/// While Holodex says "too many requests", wait at least this long between checks.
const rateLimitedCheckInterval = Duration(minutes: 5);

/// After failed requests (no network yet), retry sooner than [liveCheckInterval]:
/// 15 s, 15 s, 30 s, then every minute. On HyperOS a just swiped-away app gets no
/// network for a minute or two after the screen turns off.
Duration liveCheckRetryDelay(int failures) => switch (failures) {
      <= 2 => const Duration(seconds: 15),
      3 => const Duration(seconds: 30),
      _ => liveCheckInterval,
    };

enum LiveCheckDecision { ringLive, checkAgain, stop }

/// When to check again: normally in [liveCheckInterval], or [liveCheckRetryDelay]
/// after [failures] failed requests in a row; while rate-limited, not before the
/// limit lifts and at least [rateLimitedCheckInterval] from now.
DateTime nextLiveCheckTime(DateTime now, DateTime? rateLimitedUntil, {int failures = 0}) {
  if (rateLimitedUntil == null || !rateLimitedUntil.isAfter(now)) {
    return now.add(failures > 0 ? liveCheckRetryDelay(failures) : liveCheckInterval);
  }
  final slow = now.add(rateLimitedCheckInterval);
  return rateLimitedUntil.isAfter(slow) ? rateLimitedUntil : slow;
}

/// What to do after one status check. [status] is null when the request failed.
/// Rings only when the stream really started: "live" with a [startActual].
/// "live" without one is a waiting room: keep checking.
LiveCheckDecision decideLiveCheck({
  required String? status,
  required DateTime? startActual,
  required DateTime scheduled,
  required DateTime now,
  Duration window = liveCheckWindow,
}) {
  if (status == 'live' && startActual != null) return LiveCheckDecision.ringLive;
  if (status == 'past' || status == 'missing') return LiveCheckDecision.stop; // ended / deleted
  if (now.isAfter(scheduled.add(window))) return LiveCheckDecision.stop; // gave up waiting
  return LiveCheckDecision.checkAgain; // upcoming, new, waiting room, or the request failed
}

/// Wake-up alarm that runs [liveCheckCallback] even if the app is closed.
/// Uses the stream's alarm id (a separate namespace from the ringing alarms).
/// An alarm-clock alarm: HyperOS held plain exact alarms back by minutes for a
/// swiped-away app; alarm clocks ring on time (but show as the "next alarm").
/// Adds 0-30 s of [jitter] so users sharing the app key don't all hit Holodex
/// in the same second when a popular stream is due.
Future<void> scheduleLiveCheck(WatchedStream w, DateTime at, {bool jitter = true}) async {
  if (w.isPlaceholder || w.liveRung) return;
  await AndroidAlarmManager.oneShotAt(
    jitter ? at.add(Duration(seconds: Random().nextInt(30))) : at,
    w.alarmId,
    liveCheckCallback,
    alarmClock: true,
    exact: true,
    wakeup: true,
    allowWhileIdle: true,
    rescheduleOnReboot: true,
  );
}

Future<void> cancelLiveCheck(int alarmId) => AndroidAlarmManager.cancel(alarmId);

/// Runs in a background isolate started by AlarmManager. It doesn't call Holodex
/// itself: with the app swiped away and the screen off, HyperOS parks this process
/// and its request times out. It queues an urgent WorkManager job that needs
/// network instead (Android gives such jobs network), which does the check.
@pragma('vm:entry-point')
Future<void> liveCheckCallback(int alarmId) async {
  DartPluginRegistrant.ensureInitialized();
  final store = await SettingsStore.open();
  final w = store.watchedByAlarmId(alarmId);
  if (w == null || w.liveRung) return; // alarm switched off, or already rang
  final now = DateTime.now();
  if (now.isAfter(w.startScheduled.add(liveCheckWindow))) return; // gave up waiting

  // Safety net: if the job never runs, this alarm comes back in a minute anyway.
  // The job replaces it with the real next check (or cancels it).
  await scheduleLiveCheck(w, now.add(liveCheckInterval), jitter: false);
  // A retry after a failure runs as a short foreground service (brief silent
  // notification): HyperOS treats it as active and is more likely to let it online.
  await enqueueLiveCheckJob(alarmId,
      foregroundTitle: store.liveCheckFailures(alarmId) > 0 ? w.channel : null);
}

/// The check itself, run by the WorkManager job [enqueueLiveCheckJob] queued.
Future<void> runLiveCheck(int alarmId) async {
  await Alarm.init();
  final store = await SettingsStore.open();
  final w = store.watchedByAlarmId(alarmId);
  if (w == null || w.liveRung) {
    await cancelLiveCheck(alarmId); // drop the safety net
    return;
  }

  VideoStatus? status;
  var failed = false;
  if (!store.isRateLimited(DateTime.now())) {
    try {
      status = await HolodexApi(store.apiKey).fetchStatus(w.videoId);
    } on HolodexRateLimited catch (e) {
      await store.setRateLimitedUntil(e.until);
    } catch (e) {
      failed = true;
      debugPrint('Live check for ${w.videoId} failed: $e'); // treated as "check again"
    }
  }

  final now = DateTime.now();
  final failures = failed ? store.liveCheckFailures(alarmId) + 1 : 0;
  switch (decideLiveCheck(
      status: status?.status, startActual: status?.startActual,
      scheduled: w.startScheduled, now: now)) {
    case LiveCheckDecision.ringLive:
      await store.setLiveCheckFailures(alarmId, 0);
      await AlarmService.ringLive(store, w);
    case LiveCheckDecision.checkAgain:
      await store.setLiveCheckFailures(alarmId, failures);
      await scheduleLiveCheck(
          w, nextLiveCheckTime(now, store.rateLimitedUntil, failures: failures),
          jitter: failures == 0);
    case LiveCheckDecision.stop:
      await store.setLiveCheckFailures(alarmId, 0);
      await cancelLiveCheck(alarmId);
  }
}
