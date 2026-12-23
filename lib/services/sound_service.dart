import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'alarm_service.dart';
import 'settings_store.dart';

const builtinChimeAsset = 'assets/sounds/chime.wav'; // 10 s source, trimmed to ring length

/// Prepares the file the alarm plays: the built-in chime or the user's own file,
/// decoded natively (AudioTrimmer.kt), leading silence skipped, cut to the ring length.
class SoundService {
  static const _channel = MethodChannel('dev.holoalarm/audio');

  static Future<Directory> _dir() async {
    final d = Directory('${(await getApplicationSupportDirectory()).path}/sounds');
    await d.create(recursive: true);
    return d;
  }

  /// Makes sure a ring file exists (first launch, or after it was deleted).
  static Future<void> ensurePrepared(SettingsStore store) async {
    final p = store.ringSoundPath;
    if (p != null && File(p).existsSync()) return;
    await rebuild(store);
  }

  /// Re-trims the current source to the current ring length, then moves every
  /// scheduled alarm onto the new file. Returns the real length in ms.
  static Future<int> rebuild(SettingsStore store) async {
    final dir = await _dir();
    final source = store.customSourcePath ?? await _builtinSource(dir);
    final out = '${dir.path}/ring_${DateTime.now().millisecondsSinceEpoch}.wav';
    final ms = await _channel.invokeMethod<int>('trimToWav', {
      'input': source,
      'output': out,
      'maxMs': (store.ringSeconds * 1000).round(),
    });
    final old = store.ringSoundPath;
    await store.setRingSound(out, ms!);
    await AlarmService.rearmAll(store);
    if (old != null && old != out) await _delete(old);
    return ms;
  }

  /// Lets the user choose an audio file. Returns its name, or null if cancelled.
  /// Throws if Android can't decode it (the previous sound is kept).
  static Future<String?> pickCustom(SettingsStore store) async {
    final picked = await FilePicker.pickFile(type: FileType.audio);
    if (picked == null) return null;

    final dir = await _dir();
    final ext = picked.extension ?? 'audio';
    final copy = File('${dir.path}/source_${DateTime.now().millisecondsSinceEpoch}.$ext');
    await copy.writeAsBytes(await picked.xFile.readAsBytes(), flush: true);

    final oldPath = store.customSourcePath;
    final oldName = store.customSourceName;
    await store.setCustomSource(copy.path, picked.name);
    try {
      await rebuild(store);
    } catch (_) {
      await store.setCustomSource(oldPath, oldName); // keep the previous sound
      await _delete(copy.path);
      rethrow;
    }
    if (oldPath != null) await _delete(oldPath);
    return picked.name;
  }

  static Future<void> useBuiltin(SettingsStore store) async {
    final old = store.customSourcePath;
    await store.setCustomSource(null, null);
    await rebuild(store);
    if (old != null) await _delete(old);
  }

  /// Copies the bundled chime out of the APK so the native decoder can read it.
  static Future<String> _builtinSource(Directory dir) async {
    final f = File('${dir.path}/builtin_chime.wav');
    final data = await rootBundle.load(builtinChimeAsset);
    await f.writeAsBytes(data.buffer.asUint8List(), flush: true);
    return f.path;
  }

  static Future<void> _delete(String path) async {
    try {
      await File(path).delete();
    } catch (_) {}
  }
}
