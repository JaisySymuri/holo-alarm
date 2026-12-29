import 'dart:math';
import 'dart:ui';

import 'package:alarm/alarm.dart';
import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter/foundation.dart';

import '../models/stream_video.dart';
import 'alarm_service.dart';
import 'background_sync.dart';
import 'holodex_api.dart';
import 'live_check.dart';
import 'settings_store.dart';

/// AlarmManager id of the hourly scan (live checks use ids >= 100).
const autoScanAlarmId = 2;

/// The scan runs every hour at this minute (xx:10): streams scheduled for xx:00
/// have usually started by then, and so have streams that went live with no schedule.
const autoScanMinute = 10;

/// A stream found already started rings right away if it started within this time.
/// A bit over an hour, so nothing that started between two scans is missed.
const autoRingStartedWithin = Duration(minutes: 70);

enum AutoArmAction {
  /// Upcoming: the usual alarm (scheduled ring + live check).
  armScheduled,

  /// Past its scheduled time but not started (late, or a waiting room): live check only.
  watchUntilLive,

  /// Already started: ring "LIVE now" right away.
  ringNow,
}

/// What to do with [v] for the auto-alarm topics, or null to leave it alone.
AutoArmAction? autoArmAction(
  StreamVideo v, {
  required Set<String> autoTopics,
  required Set<String> watchedIds,
  required Set<String> dismissed,
  required DateTime now,
}) {
  if (!autoTopics.contains(v.topicId)) return null;
  if (v.isPlaceholder) return null; // rough times, no live check
  if (watchedIds.contains(v.id) || dismissed.contains(v.id)) return null;

  if (v.hasStarted) {
    return now.difference(v.startActual!) <= autoRingStartedWithin ? AutoArmAction.ringNow : null;
  }
  final start = v.startScheduled;
  if (start == null) return null;
  if (start.isAfter(now)) return AutoArmAction.armScheduled;
  return now.difference(start) <= liveCheckWindow ? AutoArmAction.watchUntilLive : null;
}

/// Switches on the alarm for every stream in [all] that matches an auto-alarm topic.
/// Returns how many were switched on.
Future<int> autoArm(SettingsStore store, List<StreamVideo> all) async {
  await store.reload();
  final topics = store.autoTopics.toSet();
  final dismissed = store.autoDismissed;

  // Forget switched-off streams that left the schedule (ended), so the list stays small.
  final current = {for (final v in all) v.id};
  final pruned = dismissed.intersection(current);
  if (pruned.length != dismissed.length) await store.setAutoDismissed(pruned);
  if (topics.isEmpty) return 0;

  var count = 0;
  for (final v in all) {
    final action = autoArmAction(v,
        autoTopics: topics,
        watchedIds: store.watched.keys.toSet(),
        dismissed: pruned,
        now: DateTime.now());
    switch (action) {
      case AutoArmAction.armScheduled:
        if (await AlarmService.arm(store, v)) count++;
      case AutoArmAction.watchUntilLive:
        await AlarmService.watchUntilLive(store, v);
        count++;
      case AutoArmAction.ringNow:
        await AlarmService.watchAndRingNow(store, v);
        count++;
      case null:
        break;
    }
  }
  return count;
}

/// The next xx:10 strictly after [now].
DateTime nextAutoScanTime(DateTime now) {
  final t = DateTime(now.year, now.month, now.day, now.hour, autoScanMinute);
  return t.isAfter(now) ? t : t.add(const Duration(hours: 1));
}

/// Schedules the next hourly scan, or cancels it when there are no auto-alarm topics.
/// 0-59 s of jitter keeps users of the shared key from all calling in the same second.
Future<void> updateAutoScan(SettingsStore store) async {
  await store.reload();
  if (store.autoTopics.isEmpty) {
    await AndroidAlarmManager.cancel(autoScanAlarmId);
    return;
  }
  await AndroidAlarmManager.oneShotAt(
    nextAutoScanTime(DateTime.now()).add(Duration(seconds: Random().nextInt(60))),
    autoScanAlarmId,
    autoScanCallback,
    alarmClock: true, // HyperOS holds plain exact alarms back; see scheduleLiveCheck
    exact: true,
    wakeup: true,
    allowWhileIdle: true,
    rescheduleOnReboot: true,
  );
}

/// Runs in a background isolate started by AlarmManager, every hour at xx:10.
/// Like the live check, it hands the network work to an urgent WorkManager job.
@pragma('vm:entry-point')
Future<void> autoScanCallback(int id) async {
  DartPluginRegistrant.ensureInitialized();
  final store = await SettingsStore.open();
  await updateAutoScan(store); // schedule the next one first, so a failure can't end the chain
  if (store.autoTopics.isEmpty || store.isRateLimited(DateTime.now())) return;
  await enqueueAutoScanJob();
}

/// The scan itself (run by the WorkManager job): one /live request, then auto
/// alarms and the usual sync.
Future<void> runAutoScan() async {
  await Alarm.init();
  final store = await SettingsStore.open();
  if (store.autoTopics.isEmpty || store.isRateLimited(DateTime.now())) return;
  try {
    final all = await HolodexApi(store.apiKey).fetchAllStreams();
    await AlarmService.sync(store, filterAndSort(all, store.shownTopics));
    await autoArm(store, all);
  } on HolodexRateLimited catch (e) {
    await store.setRateLimitedUntil(e.until);
  } catch (e) {
    debugPrint('Auto-alarm scan failed: $e');
  }
}
