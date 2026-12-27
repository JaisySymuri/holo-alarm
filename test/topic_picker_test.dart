import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo_alarm/models/stream_video.dart';
import 'package:holo_alarm/services/holodex_api.dart';
import 'package:holo_alarm/services/settings_store.dart';
import 'package:holo_alarm/services/topic_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

StreamVideo video(String id, String? topic) => StreamVideo.fromJson({
      'id': id,
      'title': id,
      'type': 'stream',
      'status': 'upcoming',
      'topic_id': topic,
      'channel': {'name': 'c', 'org': 'Hololive'},
    });

void main() {
  group('scheduleTopics', () {
    test('counts streams per topic, most first, ties alphabetical, skips no-topic', () {
      final out = scheduleTopics([
        video('1', 'talk'),
        video('2', 'singing'),
        video('3', 'talk'),
        video('4', null),
        video('5', 'Apex'),
        video('6', ''),
      ]);
      expect(out, [const TopicInfo('talk', 2), const TopicInfo('Apex', 1), const TopicInfo('singing', 1)]);
    });
  });

  group('searchTopics', () {
    const schedule = [TopicInfo('Minecraft', 3), TopicInfo('singing', 1)];
    const catalog = [
      TopicInfo('asmr', 90000),
      TopicInfo('singing', 174750),
      TopicInfo('Music_Cover', 50000),
      TopicInfo('totsu', 2224),
      TopicInfo('Minecraft', 80000),
    ];

    test('empty query: schedule first, then catalog by popularity, no duplicates', () {
      expect(searchTopics('', schedule, catalog),
          ['Minecraft', 'singing', 'asmr', 'Music_Cover', 'totsu']);
    });

    test('case-insensitive; "_" matches a space; prefix matches before contains', () {
      expect(searchTopics('MUSIC c', schedule, catalog), ['Music_Cover']);
      expect(searchTopics('s', schedule, catalog), ['singing', 'asmr', 'Music_Cover', 'totsu']);
    });

    test('no match gives an empty list (the picker then offers "Add")', () {
      expect(searchTopics('zzz', schedule, catalog), isEmpty);
    });

    test('limit caps the result', () {
      expect(searchTopics('', schedule, catalog, limit: 2), ['Minecraft', 'singing']);
    });
  });

  group('TopicCatalog cache', () {
    final now = DateTime(2026, 12, 27, 12);
    String json(List<TopicInfo> t) => jsonEncode(t.map((e) => e.toJson()).toList());

    test('fresh cache (< 7 days) is used without a request', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await SettingsStore.open();
      await store.setTopicCatalog(json([const TopicInfo('singing', 5)]), now.subtract(const Duration(days: 6)));
      // No API key in tests: a network attempt would fail, so getting the list back proves it was cached.
      expect(await TopicCatalog.load(store, now: now), [const TopicInfo('singing', 5)]);
    });

    test('stale cache is kept when refreshing fails', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await SettingsStore.open();
      await store.setTopicCatalog(json([const TopicInfo('talk', 9)]), now.subtract(const Duration(days: 8)));
      expect(await TopicCatalog.load(store, now: now), [const TopicInfo('talk', 9)]);
    });

    test('no cache and no network: empty list, no crash', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await SettingsStore.open();
      expect(await TopicCatalog.load(store, now: now), isEmpty);
    });

    test('corrupt cache is ignored', () async {
      SharedPreferences.setMockInitialValues({'topicCatalog': 'not json', 'topicCatalogFetchedAt': now.millisecondsSinceEpoch});
      final store = await SettingsStore.open();
      expect(await TopicCatalog.load(store, now: now), isEmpty);
    });
  });
}
