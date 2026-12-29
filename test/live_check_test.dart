import 'package:flutter_test/flutter_test.dart';
import 'package:holo_alarm/services/live_check.dart';
import 'package:holo_alarm/services/settings_store.dart';

void main() {
  final scheduled = DateTime(2026, 12, 25, 20, 0);

  /// [started]: YouTube reported an actual start time (start_actual).
  LiveCheckDecision decide(String? status, Duration afterScheduled, {bool started = false}) =>
      decideLiveCheck(
        status: status,
        startActual: started ? scheduled.add(const Duration(minutes: 1)) : null,
        scheduled: scheduled,
        now: scheduled.add(afterScheduled),
      );

  group('decideLiveCheck', () {
    test('live with start_actual -> ring', () {
      expect(decide('live', const Duration(minutes: 3), started: true), LiveCheckDecision.ringLive);
    });

    test('live with start_actual even after the window -> still ring', () {
      expect(decide('live', const Duration(minutes: 90), started: true), LiveCheckDecision.ringLive);
    });

    test('live without start_actual (waiting room) -> check again, then stop', () {
      expect(decide('live', const Duration(minutes: 3)), LiveCheckDecision.checkAgain);
      expect(decide('live', const Duration(minutes: 61)), LiveCheckDecision.stop);
    });

    test('upcoming / new within the window -> check again', () {
      expect(decide('upcoming', const Duration(minutes: 1)), LiveCheckDecision.checkAgain);
      expect(decide('new', const Duration(minutes: 59)), LiveCheckDecision.checkAgain);
    });

    test('request failed (null) within the window -> check again', () {
      expect(decide(null, const Duration(minutes: 5)), LiveCheckDecision.checkAgain);
    });

    test('still upcoming after 60 min -> stop', () {
      expect(decide('upcoming', const Duration(minutes: 61)), LiveCheckDecision.stop);
      expect(decide(null, const Duration(minutes: 61)), LiveCheckDecision.stop);
    });

    test('ended or deleted -> stop', () {
      expect(decide('past', const Duration(minutes: 2)), LiveCheckDecision.stop);
      expect(decide('missing', const Duration(minutes: 2)), LiveCheckDecision.stop);
    });
  });

  test('WatchedStream keeps liveRung through JSON, defaults to false for old data', () {
    final w = WatchedStream(
      videoId: 'v1', alarmId: 123, title: 't', channel: 'c',
      startScheduled: scheduled, liveRung: true,
    );
    expect(WatchedStream.fromJson(w.toJson()).liveRung, isTrue);

    final old = w.toJson()..remove('liveRung'); // saved by the previous app version
    expect(WatchedStream.fromJson(old).liveRung, isFalse);
  });

  test('placeholders are not live-checked', () {
    final ph = WatchedStream(
      videoId: 'p', alarmId: 1, title: '', channel: '', startScheduled: scheduled,
      link: 'https://x.com/post/1',
    );
    expect(ph.isPlaceholder, isTrue);
  });
}
