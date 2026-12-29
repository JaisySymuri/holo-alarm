// Data from the Holodex API (https://holodex.net), used under the Holodex API
// license: https://docs.holodex.net/#section/LICENSE
// The API is provided by Holodex "as is", without warranties of any kind.

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/stream_video.dart';

class HolodexException implements Exception {
  final String message;
  HolodexException(this.message);
  @override
  String toString() => message;
}

/// HTTP 429: too many requests on this key. [until] is when Holodex says the
/// limit resets (from the response headers), if it said.
class HolodexRateLimited extends HolodexException {
  final DateTime? until;
  HolodexRateLimited(this.until) : super('Holodex is busy right now (too many requests).');
}

/// When a 429 lifts, from `Retry-After` (seconds) or `x-ratelimit-reset`
/// (Unix seconds). Falls back to [fallback] from [now] when neither is usable.
DateTime rateLimitResetTime(Map<String, String> headers, DateTime now,
    {Duration fallback = const Duration(minutes: 5)}) {
  final retryAfter = int.tryParse(headers['retry-after'] ?? '');
  if (retryAfter != null && retryAfter > 0) return now.add(Duration(seconds: retryAfter));
  final reset = int.tryParse(headers['x-ratelimit-reset'] ?? '');
  if (reset != null) {
    final t = DateTime.fromMillisecondsSinceEpoch(reset * 1000);
    if (t.isAfter(now) && t.isBefore(now.add(const Duration(hours: 1)))) return t;
  }
  return now.add(fallback);
}

/// A Holodex topic id and how many videos (from /topics) or streams (schedule) it has.
class TopicInfo {
  final String id;
  final int count;
  const TopicInfo(this.id, this.count);

  Map<String, dynamic> toJson() => {'id': id, 'count': count};
  factory TopicInfo.fromJson(Map<String, dynamic> j) =>
      TopicInfo(j['id'] as String, (j['count'] as num?)?.toInt() ?? 0);

  @override
  bool operator ==(Object other) => other is TopicInfo && other.id == id && other.count == count;
  @override
  int get hashCode => Object.hash(id, count);
  @override
  String toString() => '$id($count)';
}

/// Topics in the current schedule, most streams first (ties: alphabetical).
List<TopicInfo> scheduleTopics(Iterable<StreamVideo> videos) {
  final counts = <String, int>{};
  for (final v in videos) {
    final t = v.topicId;
    if (t != null && t.isNotEmpty) counts[t] = (counts[t] ?? 0) + 1;
  }
  return [for (final e in counts.entries) TopicInfo(e.key, e.value)]..sort(_byCountThenId);
}

int _byCountThenId(TopicInfo a, TopicInfo b) {
  final c = b.count.compareTo(a.count);
  return c != 0 ? c : a.id.toLowerCase().compareTo(b.id.toLowerCase());
}

/// Search for the topic picker: case-insensitive, ignores "_" vs space.
/// Prefix matches before other matches, then by count. [schedule] topics come
/// first in each group, then the [catalog]; each id appears once.
List<String> searchTopics(String query, List<TopicInfo> schedule, List<TopicInfo> catalog,
    {int limit = 50}) {
  String norm(String s) => s.toLowerCase().replaceAll('_', ' ').trim();
  final q = norm(query);
  final seen = <String>{};
  final prefix = <String>[], contains = <String>[];
  for (final list in [schedule, [...catalog]..sort(_byCountThenId)]) {
    for (final t in list) {
      if (!seen.add(t.id)) continue;
      final n = norm(t.id);
      if (q.isEmpty || n.startsWith(q)) {
        prefix.add(t.id);
      } else if (n.contains(q)) {
        contains.add(t.id);
      }
    }
  }
  return [...prefix, ...contains].take(limit).toList();
}

/// Keeps Hololive streams in [topics], started streams first, then by start time.
List<StreamVideo> filterAndSort(Iterable<StreamVideo> videos, List<String> topics) {
  final wanted = topics.toSet();
  final byId = <String, StreamVideo>{};
  for (final v in videos) {
    if (v.org == 'Hololive' && wanted.contains(v.topicId)) byId[v.id] = v;
  }
  return byId.values.toList()
    ..sort((a, b) {
      if (a.hasStarted != b.hasStarted) return a.hasStarted ? -1 : 1;
      final ta = a.startScheduled ?? DateTime(2100);
      final tb = b.startScheduled ?? DateTime(2100);
      return ta.compareTo(tb);
    });
}

/// One video's status from /videos/{id}. Holodex can say "live" for a waiting room
/// that never started; only a [startActual] means the stream really began.
class VideoStatus {
  final String status;
  final DateTime? startActual;
  const VideoStatus(this.status, [this.startActual]);

  bool get hasStarted => status == 'live' && startActual != null;
}

class HolodexApi {
  static const _live = 'https://holodex.net/api/v2/live';

  final String apiKey;
  final http.Client _client;

  HolodexApi(this.apiKey, {http.Client? client}) : _client = client ?? http.Client();

  /// ONE request for all live/upcoming Hololive streams and placeholders; topics
  /// are filtered here, not by Holodex (12 requests → 1 with the default topics).
  Future<List<StreamVideo>> fetchStreams(List<String> topics) async =>
      filterAndSort(await fetchAllStreams(), topics);

  /// Every live/upcoming Hololive stream, whatever its topic (one request).
  /// The schedule screen also uses it to show which topics have streams now.
  Future<List<StreamVideo>> fetchAllStreams() async {
    final uri = Uri.parse(_live).replace(queryParameters: {
      'org': 'Hololive',
      'status': 'new,upcoming,live',
      'type': 'stream,placeholder',
      'limit': '200', // a busy day is ~60-70; Holodex's own default is far higher
    });
    final data = jsonDecode(await _get(uri));
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((m) => StreamVideo.fromJson(m.cast<String, dynamic>()))
        .where((v) => v.org == 'Hololive')
        .toList();
  }

  /// Every topic Holodex knows (all orgs), with its video count: GET /topics.
  /// Not in Holodex's API docs, so callers must cope with it failing.
  Future<List<TopicInfo>> fetchTopics() async {
    final data = jsonDecode(await _get(Uri.parse('https://holodex.net/api/v2/topics')));
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .where((m) => m['id'] is String && (m['id'] as String).isNotEmpty)
        .map((m) => TopicInfo(m['id'] as String, (m['count'] as num?)?.toInt() ?? 0))
        .toList();
  }

  /// Current status of one video ("upcoming", "live", "past", "missing", ...) and
  /// its actual start time, via GET /api/v2/videos/{id}. A 404 means the video is
  /// gone: "missing".
  Future<VideoStatus> fetchStatus(String videoId) async {
    try {
      final data = jsonDecode(
          await _get(Uri.parse('https://holodex.net/api/v2/videos/$videoId'), timeoutSec: 10));
      if (data is! Map) return const VideoStatus('missing');
      final actual = data['start_actual'];
      return VideoStatus(
        (data['status'] as String?) ?? 'missing',
        actual is String && actual.isNotEmpty ? DateTime.tryParse(actual)?.toLocal() : null,
      );
    } on _NotFound {
      return const VideoStatus('missing');
    }
  }

  Future<String> _get(Uri uri, {int timeoutSec = 20}) async {
    if (apiKey.isEmpty) {
      throw HolodexException('No Holodex API key. Add your own in Settings.');
    }
    final resp = await _client
        .get(uri, headers: {'X-APIKEY': apiKey})
        .timeout(Duration(seconds: timeoutSec));
    switch (resp.statusCode) {
      case 200:
        return resp.body;
      case 404:
        throw _NotFound();
      case 429:
        throw HolodexRateLimited(rateLimitResetTime(resp.headers, DateTime.now()));
      case 401 || 403:
        throw HolodexException('Holodex rejected the API key (HTTP ${resp.statusCode}).');
      default:
        throw HolodexException('Holodex error HTTP ${resp.statusCode}.');
    }
  }
}

class _NotFound implements Exception {}
