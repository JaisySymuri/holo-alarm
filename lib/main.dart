import 'package:alarm/alarm.dart';
import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter/material.dart';

import 'screens/schedule_screen.dart';
import 'services/auto_alarm.dart';
import 'services/background_sync.dart';
import 'services/settings_store.dart';
import 'services/sound_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Alarm.init();
  await AndroidAlarmManager.initialize(); // for the live checks
  await registerBackgroundSync();
  final store = await SettingsStore.open();
  await updateAutoScan(store); // hourly xx:10 scan, only while auto-alarm topics are set
  try {
    await SoundService.ensurePrepared(store);
  } catch (e) {
    debugPrint('Preparing alarm sound failed: $e'); // falls back to the bundled chime
  }
  runApp(const HoloAlarmApp());
}

class HoloAlarmApp extends StatelessWidget {
  const HoloAlarmApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Holo Alarm',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF00B7FF),
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: const ScheduleScreen(),
    );
  }
}
