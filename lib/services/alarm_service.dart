import 'dart:io';

import 'package:alarm/alarm.dart';
import 'package:flutter/material.dart';

import '../models/stream_video.dart';
import 'settings_store.dart';

const testAlarmId = 1;
/// The trimmed WAV prepared by SoundService (ring + vibration stop when it ends).
/// Falls back to the bundled chime if it was never prepared.
String _soundFor(SettingsStore store) {
  final p = store.ringSoundPath;
  return (p != null && File(p).existsSync()) ? p : 'assets/sounds/chime.wav';
}

/// Builds the alarm for a watched stream.
/// - loopAudio=false: the ring is short (the length of the sound file).
/// - androidFullScreenIntent=false: it rings + shows a heads-up notification but does
///   NOT pop the app open by itself. Tapping the notification is what opens YouTube.
/// - keepNotificationAfterAlarmEnds: the notification stays after the ring is over.
AlarmSettings _settingsFor({
  required String sound,
  required int id,
  required DateTime at,
  required String title,
  required String body,
  String? payload,
}) =>
    AlarmSettings(
      id: id,
      dateTime: at,
      assetAudioPath: sound,
      loopAudio: false,
      vibrate: true,
      androidFullScreenIntent: false,
      warningNotificationOnKill: false,
      allowSameSecondScheduling: true, // several streams often start at :00
      allowAlarmOverlap: false, // ...and then ring one after another
      volumeSettings: const VolumeSettings.fixed(volume: null),
      payload: payload,
      notificationSettings: NotificationSettings(
        title: title,
        body: body,
        stopButton: 'Stop',
        keepNotificationAfterAlarmEnds: true,
        iconColor: const Color(0xFF00B7FF),
      ),
    );

class AlarmService {
  /// Turns the alarm on for [v]. Returns false if the stream has no future start time.
  static Future<bool> arm(SettingsStore store, StreamVideo v) async {
    final start = v.startScheduled;
    if (start == null || !start.isAfter(DateTime.now())) return false;
    final w = WatchedStream(
      videoId: v.id,
      alarmId: alarmIdFor(v.id),
      title: v.title,
      channel: v.displayChannel,
      startScheduled: start,
      link: v.isPlaceholder ? v.link : null,
    );
    await store.reload();
    final all = store.watched..[w.videoId] = w;
    await store.saveWatched(all);
    await _set(store, w, start);
    return true;
  }

  static Future<void> disarm(SettingsStore store, String videoId) async {
    await store.reload();
    final all = store.watched;
    final w = all.remove(videoId);
    await store.saveWatched(all);
    await Alarm.stop(w?.alarmId ?? alarmIdFor(videoId));
  }

  static Future<void> _set(SettingsStore store, WatchedStream w, DateTime at) => Alarm.set(
        alarmSettings: _settingsFor(
          sound: _soundFor(store),
          id: w.alarmId,
          at: at,
          title: '🔴 ${w.channel} is starting',
          body: '${w.title}\nTap to open YouTube',
          payload: w.videoId,
        ),
      );

  /// Reconciles watched streams with a fresh Holodex result. Runs after every
  /// refresh in the app and every ~15 min from WorkManager.
  /// - start time moved      -> move the alarm
  /// - went live early       -> ring now
  /// - alarm lost (reboot, data clear) but still in the future -> set it again
  /// - long past and gone from Holodex -> forget it
  static Future<void> sync(SettingsStore store, List<StreamVideo> fresh) async {
    await store.reload();
    final all = store.watched;
    if (all.isEmpty) return;
    final byId = {for (final v in fresh) v.id: v};
    final now = DateTime.now();
    var changed = false;

    for (final w in all.values.toList()) {
      final v = byId[w.videoId];
      final existing = await Alarm.getAlarm(w.alarmId);

      if (v == null) {
        if (now.difference(w.startScheduled) > const Duration(hours: 6)) {
          all.remove(w.videoId);
          await Alarm.stop(w.alarmId);
          changed = true;
        }
        continue;
      }

      if (v.isLive) {
        // Started earlier than scheduled and our alarm hasn't rung yet: ring now.
        if (existing != null && existing.dateTime.isAfter(now.add(const Duration(seconds: 30)))) {
          await _set(store, w, now.add(const Duration(seconds: 3)));
        }
        continue;
      }

      final start = v.startScheduled;
      if (start == null || !start.isAfter(now)) continue;

      if (start != w.startScheduled || v.title != w.title) {
        all[w.videoId] = w.copyWith(startScheduled: start, title: v.title);
        changed = true;
      }
      if (existing == null || existing.dateTime != start) {
        await _set(store, all[w.videoId]!, start);
      }
    }
    if (changed) await store.saveWatched(all);
  }

  /// Re-sets every scheduled alarm (same time) so it uses the current sound file.
  static Future<void> rearmAll(SettingsStore store) async {
    await store.reload();
    final now = DateTime.now();
    for (final w in store.watched.values) {
      final existing = await Alarm.getAlarm(w.alarmId);
      final at = existing?.dateTime ?? w.startScheduled;
      if (at.isAfter(now)) await _set(store, w, at);
    }
  }

  /// Rings in [delay] so you can hear the sound and test the notification tap.
  static Future<void> testAlarm(SettingsStore store,
          {Duration delay = const Duration(seconds: 10)}) =>
      Alarm.set(
        alarmSettings: _settingsFor(
          sound: _soundFor(store),
          id: testAlarmId,
          at: DateTime.now().add(delay),
          title: '🔴 Test alarm',
          body: 'Tap to open YouTube',
          payload: null,
        ),
      );
}
