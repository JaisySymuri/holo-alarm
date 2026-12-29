import 'package:alarm/alarm.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'alarm_service.dart';
import 'auto_alarm.dart';
import 'holodex_api.dart';
import 'live_check.dart';
import 'settings_store.dart';

const _taskName = 'holodex-sync';
const _liveCheckTask = 'live-check';
const _autoScanTask = 'auto-scan';

/// WorkManager entry point. Runs in a separate isolate, even if the app was closed.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      switch (task) {
        case _liveCheckTask:
          await runLiveCheck(inputData?['alarmId'] as int);
        case _autoScanTask:
          await runAutoScan();
        default:
          await runSync();
      }
      return true;
    } catch (e) {
      debugPrint('Background sync failed: $e');
      return false; // WorkManager retries with backoff
    }
  });
}

/// Fetch the schedule, move alarms if start times changed, and switch on auto alarms
/// from the same response. Returns early (no network) when nothing is being watched
/// or Holodex rate-limited us; the hourly xx:10 scan covers auto-alarm topics then.
Future<void> runSync() async {
  final store = await SettingsStore.open();
  if (store.watched.isEmpty) return;
  if (store.isRateLimited(DateTime.now())) return; // Holodex asked us to wait
  await Alarm.init();
  try {
    final all = await HolodexApi(store.apiKey).fetchAllStreams();
    await AlarmService.sync(store, filterAndSort(all, store.shownTopics));
    await autoArm(store, all);
  } on HolodexRateLimited catch (e) {
    await store.setRateLimitedUntil(e.until); // not an error: don't let WorkManager retry
  }
}

/// Queues an urgent one-off job that runs as soon as there is network. Used by the
/// exact alarms (live checks, xx:10 scan): a job with a network constraint gets
/// network even when the app was swiped away and the screen is off, which the
/// alarm's own process doesn't on HyperOS. Without quota for an urgent job, it
/// runs as a normal job (maybe a bit later).
Future<void> _enqueueUrgent(String uniqueName, String task,
    {Map<String, dynamic>? input, ForegroundServiceConfig? foreground}) async {
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().registerOneOffTask(
    uniqueName,
    task,
    inputData: input,
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingWorkPolicy.replace,
    expedited: true,
    outOfQuotaPolicy: OutOfQuotaPolicy.runAsNonExpeditedWorkRequest,
    foregroundServiceConfig: foreground,
  );
}

/// [foregroundTitle] set: run as a short foreground service with a silent
/// "Checking if … is live" notification while it runs (a few seconds).
Future<void> enqueueLiveCheckJob(int alarmId, {String? foregroundTitle}) => _enqueueUrgent(
      'live-check-$alarmId',
      _liveCheckTask,
      input: {'alarmId': alarmId},
      foreground: foregroundTitle == null
          ? null
          : ForegroundServiceConfig(
              notificationTitle: 'Checking if $foregroundTitle is live',
              notificationText: 'Holo Alarm is asking Holodex',
              notificationChannelId: 'live_check',
              notificationChannelName: 'Live checks',
              notificationId: 9001,
              foregroundServiceType: ForegroundServiceType.shortService,
            ),
    );

Future<void> enqueueAutoScanJob() => _enqueueUrgent('auto-scan', _autoScanTask);

Future<void> registerBackgroundSync() async {
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().registerPeriodicTask(
    _taskName,
    _taskName,
    frequency: const Duration(minutes: 15), // Android's minimum
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
  );
}
