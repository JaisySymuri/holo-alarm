import 'package:flutter_test/flutter_test.dart';
import 'package:holo_alarm/models/stream_video.dart';
import 'package:holo_alarm/services/settings_store.dart';

void main() {
  test('alarmIdFor is stable, positive and avoids reserved ids', () {
    expect(alarmIdFor('abc123'), alarmIdFor('abc123'));
    expect(alarmIdFor('abc123'), isNot(alarmIdFor('abc124')));
    for (final id in ['a', 'xyz', 'dQw4w9WgXcQ']) {
      expect(alarmIdFor(id), greaterThanOrEqualTo(100));
      expect(alarmIdFor(id), lessThanOrEqualTo(0x7fffffff));
    }
  });

  test('StreamVideo parses Holodex JSON', () {
    final v = StreamVideo.fromJson({
      'id': 'vid1',
      'title': 'Karaoke',
      'type': 'stream',
      'topic_id': 'singing',
      'status': 'upcoming',
      'start_scheduled': '2026-12-24T12:00:00.000Z',
      'channel': {'name': 'Ch', 'english_name': 'Channel EN', 'org': 'Hololive'},
    });
    expect(v.displayChannel, 'Channel EN');
    expect(v.watchUrl, 'https://www.youtube.com/watch?v=vid1');
    expect(v.startScheduled!.toUtc(), DateTime.utc(2026, 12, 24, 12));
    expect(v.isLive, isFalse);
  });

  test('placeholder uses its own link', () {
    final v = StreamVideo.fromJson({
      'id': 'ph1', 'title': 'x', 'type': 'placeholder', 'status': 'upcoming',
      'link': 'https://x.com/post/1', 'channel': {'name': 'c', 'org': 'Hololive'},
    });
    expect(v.watchUrl, 'https://x.com/post/1');
  });
}
