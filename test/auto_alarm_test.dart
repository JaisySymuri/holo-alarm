import 'package:flutter_test/flutter_test.dart';
import 'package:holo_alarm/models/stream_video.dart';
import 'package:holo_alarm/services/auto_alarm.dart';

void main() {
  final now = DateTime(2026, 12, 29, 17, 10);

  StreamVideo video({
    String id = 'v1',
    String topic = 'singing',
    String type = 'stream',
    String status = 'upcoming',
    DateTime? scheduled,
    DateTime? actual,
  }) =>
      StreamVideo(
        id: id, title: 't', type: type, status: status, channelName: 'c',
        topicId: topic, org: 'Hololive', startScheduled: scheduled, startActual: actual,
      );

  AutoArmAction? action(StreamVideo v,
          {Set<String> watched = const {}, Set<String> dismissed = const {}}) =>
      autoArmAction(v,
          autoTopics: {'singing'}, watchedIds: watched, dismissed: dismissed, now: now);

  group('hasStarted / waiting room', () {
    test('live with start_actual has started', () {
      final v = video(status: 'live', actual: now);
      expect(v.hasStarted, isTrue);
      expect(v.isWaitingRoom, isFalse);
    });

    test('live without start_actual is a waiting room', () {
      final v = video(status: 'live');
      expect(v.hasStarted, isFalse);
      expect(v.isWaitingRoom, isTrue);
    });

    test('start_actual is parsed from JSON', () {
      final v = StreamVideo.fromJson({
        'id': 'x', 'status': 'live', 'start_actual': '2026-12-29T10:07:53.000Z',
        'channel': {'name': 'c', 'org': 'Hololive'},
      });
      expect(v.hasStarted, isTrue);
      expect(v.startActual, DateTime.utc(2026, 12, 29, 10, 7, 53).toLocal());
    });
  });

  group('autoArmAction', () {
    test('upcoming stream in an auto topic -> arm', () {
      expect(action(video(scheduled: now.add(const Duration(hours: 2)))),
          AutoArmAction.armScheduled);
    });

    test('other topics, placeholders, watched or switched-off streams -> nothing', () {
      final later = now.add(const Duration(hours: 2));
      expect(action(video(topic: 'talk', scheduled: later)), isNull);
      expect(action(video(type: 'placeholder', scheduled: later)), isNull);
      expect(action(video(scheduled: later), watched: {'v1'}), isNull);
      expect(action(video(scheduled: later), dismissed: {'v1'}), isNull);
    });

    test('started without a schedule, within 70 min -> ring now', () {
      expect(action(video(status: 'live', actual: now.subtract(const Duration(minutes: 69)))),
          AutoArmAction.ringNow);
    });

    test('started long ago -> nothing', () {
      expect(action(video(status: 'live', actual: now.subtract(const Duration(minutes: 71)))),
          isNull);
    });

    test('past its time but not started (late or waiting room) -> watch until live', () {
      final past = now.subtract(const Duration(minutes: 10));
      expect(action(video(scheduled: past)), AutoArmAction.watchUntilLive);
      expect(action(video(status: 'live', scheduled: past)), AutoArmAction.watchUntilLive);
    });

    test('waiting room scheduled long ago -> nothing', () {
      expect(action(video(status: 'live', scheduled: now.subtract(const Duration(days: 1)))),
          isNull);
    });

    test('no start time at all -> nothing', () {
      expect(action(video()), isNull);
    });
  });

  group('nextAutoScanTime', () {
    test('before xx:10 -> this hour', () {
      expect(nextAutoScanTime(DateTime(2026, 12, 29, 17, 5)), DateTime(2026, 12, 29, 17, 10));
    });

    test('at or after xx:10 -> next hour', () {
      expect(nextAutoScanTime(DateTime(2026, 12, 29, 17, 10)), DateTime(2026, 12, 29, 18, 10));
      expect(nextAutoScanTime(DateTime(2026, 12, 29, 17, 45)), DateTime(2026, 12, 29, 18, 10));
    });

    test('across midnight', () {
      expect(nextAutoScanTime(DateTime(2026, 12, 31, 23, 30)), DateTime(2027, 1, 1, 0, 10));
    });
  });
}
