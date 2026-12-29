import 'package:flutter_test/flutter_test.dart';
import 'package:holo_alarm/models/stream_video.dart';
import 'package:holo_alarm/services/holodex_api.dart';
import 'package:holo_alarm/services/live_check.dart';
import 'package:holo_alarm/services/settings_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

StreamVideo video(String id,
        {String? topic = 'singing', String org = 'Hololive', String status = 'upcoming', String? start}) =>
    StreamVideo.fromJson({
      'id': id,
      'title': id,
      'type': 'stream',
      'topic_id': topic,
      'status': status,
      'start_scheduled': start,
      'channel': {'name': 'c', 'org': org},
    });

void main() {
  group('filterAndSort (topics filtered in the app, not by Holodex)', () {
    test('keeps only Hololive streams in the chosen topics', () {
      final out = filterAndSort([
        video('a', topic: 'singing'),
        video('b', topic: 'minecraft'), // topic not chosen
        video('c', topic: null), // no topic
        video('d', topic: 'talk', org: 'Nijisanji'), // other org
        video('e', topic: 'talk'),
      ], ['singing', 'talk']);
      expect(out.map((v) => v.id), unorderedEquals(['a', 'e']));
    });

    test('topic match is exact (Holodex ids are case-sensitive)', () {
      expect(filterAndSort([video('a', topic: 'Singing')], ['singing']), isEmpty);
    });

    test('dedupes by id, live first, then by start time', () {
      final out = filterAndSort([
        video('late', start: '2026-12-27T15:00:00Z'),
        video('live', status: 'live', start: '2026-12-27T09:00:00Z'),
        video('early', start: '2026-12-27T10:00:00Z'),
        video('early', start: '2026-12-27T10:00:00Z'),
      ], ['singing']);
      expect(out.map((v) => v.id), ['live', 'early', 'late']);
    });
  });

  group('rateLimitResetTime (HTTP 429)', () {
    final now = DateTime(2026, 12, 27, 12, 0, 0);

    test('uses Retry-After seconds first', () {
      expect(rateLimitResetTime({'retry-after': '90', 'x-ratelimit-reset': '1'}, now),
          now.add(const Duration(seconds: 90)));
    });

    test('uses x-ratelimit-reset (Unix seconds) when it is in the next hour', () {
      final reset = now.add(const Duration(seconds: 40));
      final h = {'x-ratelimit-reset': '${reset.millisecondsSinceEpoch ~/ 1000}'};
      expect(rateLimitResetTime(h, now), reset);
    });

    test('falls back to 5 minutes for missing, past or absurd values', () {
      final five = now.add(const Duration(minutes: 5));
      expect(rateLimitResetTime({}, now), five);
      expect(rateLimitResetTime({'x-ratelimit-reset': 'abc'}, now), five);
      final past = now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch ~/ 1000;
      expect(rateLimitResetTime({'x-ratelimit-reset': '$past'}, now), five);
      final farFuture = now.add(const Duration(days: 3)).millisecondsSinceEpoch ~/ 1000;
      expect(rateLimitResetTime({'x-ratelimit-reset': '$farFuture'}, now), five);
    });
  });

  group('nextLiveCheckTime', () {
    final now = DateTime(2026, 12, 27, 18, 0);

    test('every minute when not rate-limited', () {
      expect(nextLiveCheckTime(now, null), now.add(const Duration(minutes: 1)));
      expect(nextLiveCheckTime(now, now.subtract(const Duration(seconds: 1))),
          now.add(const Duration(minutes: 1)));
    });

    test('while rate-limited: at least 5 minutes, and not before the limit lifts', () {
      expect(nextLiveCheckTime(now, now.add(const Duration(seconds: 30))),
          now.add(const Duration(minutes: 5)));
      expect(nextLiveCheckTime(now, now.add(const Duration(minutes: 12))),
          now.add(const Duration(minutes: 12)));
    });

    test('after failed requests: 15 s, 15 s, 30 s, then every minute', () {
      Duration after(int failures) => nextLiveCheckTime(now, null, failures: failures).difference(now);
      expect(after(1), const Duration(seconds: 15));
      expect(after(2), const Duration(seconds: 15));
      expect(after(3), const Duration(seconds: 30));
      expect(after(4), const Duration(minutes: 1));
      expect(after(9), const Duration(minutes: 1));
    });

    test('rate limit wins over a quick retry', () {
      expect(nextLiveCheckTime(now, now.add(const Duration(seconds: 30)), failures: 1),
          now.add(const Duration(minutes: 5)));
    });
  });

  group('SettingsStore API key and rate limit', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('own key overrides; blank removes it (falls back to the built-in key)', () async {
      final store = await SettingsStore.open();
      // Tests run without --dart-define, so there is no built-in key here.
      expect(store.hasBuiltInKey, isFalse);
      expect(store.apiKey, '');

      await store.setUserApiKey('  my-own-key  ');
      expect(store.userApiKey, 'my-own-key');
      expect(store.apiKey, 'my-own-key');

      await store.setUserApiKey('   ');
      expect(store.userApiKey, '');
      expect(store.apiKey, '');
    });

    test('rate limit is remembered until it passes', () async {
      final store = await SettingsStore.open();
      final now = DateTime.now();
      expect(store.isRateLimited(now), isFalse);
      await store.setRateLimitedUntil(now.add(const Duration(minutes: 3)));
      expect(store.isRateLimited(now), isTrue);
      expect(store.isRateLimited(now.add(const Duration(minutes: 4))), isFalse);
      await store.setRateLimitedUntil(null);
      expect(store.rateLimitedUntil, isNull);
    });

    test('live check failure count is per alarm and clears', () async {
      final store = await SettingsStore.open();
      expect(store.liveCheckFailures(123), 0);
      await store.setLiveCheckFailures(123, 2);
      expect(store.liveCheckFailures(123), 2);
      expect(store.liveCheckFailures(456), 0);
      await store.setLiveCheckFailures(123, 0);
      expect(store.liveCheckFailures(123), 0);
    });

    test('auto-alarm topics are shown too; the switched-off list round-trips', () async {
      final store = await SettingsStore.open();
      await store.setTopics(['talk']);
      await store.setAutoTopics(['singing', 'talk']);
      expect(store.shownTopics, ['talk', 'singing']);
      await store.setAutoDismissed({'v1', 'v2'});
      expect(store.autoDismissed, {'v1', 'v2'});
    });
  });
}
