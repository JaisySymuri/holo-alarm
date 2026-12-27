import 'dart:convert';

import 'holodex_api.dart';
import 'settings_store.dart';

/// The full Holodex topic list for the picker's search, fetched at most once a
/// week and cached on the phone (~80 KB, one request per user per week).
class TopicCatalog {
  static const maxAge = Duration(days: 7);

  /// Cached list if fresh, else fetched. On failure (offline, rate-limited,
  /// /topics changed) returns the old cache, or an empty list: the picker then
  /// just shows schedule topics and free text.
  static Future<List<TopicInfo>> load(SettingsStore store, {DateTime? now}) async {
    now ??= DateTime.now();
    final cached = _decode(store.topicCatalogJson);
    final fetchedAt = store.topicCatalogFetchedAt;
    if (cached.isNotEmpty && fetchedAt != null && now.difference(fetchedAt) < maxAge) {
      return cached;
    }
    if (store.isRateLimited(now)) return cached;
    try {
      final fresh = await HolodexApi(store.apiKey).fetchTopics();
      if (fresh.isEmpty) return cached;
      await store.setTopicCatalog(jsonEncode(fresh.map((t) => t.toJson()).toList()), now);
      return fresh;
    } on HolodexRateLimited catch (e) {
      await store.setRateLimitedUntil(e.until);
      return cached;
    } catch (_) {
      return cached;
    }
  }

  static List<TopicInfo> _decode(String? json) {
    if (json == null) return const [];
    try {
      return (jsonDecode(json) as List)
          .map((m) => TopicInfo.fromJson((m as Map).cast<String, dynamic>()))
          .toList();
    } catch (_) {
      return const [];
    }
  }
}
