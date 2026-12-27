import 'package:alarm/alarm.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'alarm_service.dart';
import 'holodex_api.dart';
import 'settings_store.dart';

const _taskName = 'holodex-sync';

/// WorkManager entry point. Runs in a separate isolate, even if the app was closed.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      await runSync();
      return true;
    } catch (e) {
      debugPrint('Background sync failed: $e');
      return false; // WorkManager retries with backoff
    }
  });
}

/// Fetch the schedule and move alarms if start times changed.
/// Returns early (no network) when nothing is being watched or Holodex rate-limited us.
Future<void> runSync() async {
  final store = await SettingsStore.open();
  if (store.watched.isEmpty) return;
  if (store.isRateLimited(DateTime.now())) return; // Holodex asked us to wait
  await Alarm.init();
  try {
    final streams = await HolodexApi(store.apiKey).fetchStreams(store.topics);
    await AlarmService.sync(store, streams);
  } on HolodexRateLimited catch (e) {
    await store.setRateLimitedUntil(e.until); // not an error: don't let WorkManager retry
  }
}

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
