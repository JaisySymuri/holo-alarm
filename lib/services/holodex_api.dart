import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/stream_video.dart';

class HolodexException implements Exception {
  final String message;
  HolodexException(this.message);
  @override
  String toString() => message;
}

/// One request per (topic, type),
/// org=Hololive, status=new,upcoming,live.
class HolodexApi {
  static const _base = 'https://holodex.net/api/v2/live';
  static const _types = ['stream', 'placeholder'];

  final String apiKey;
  final http.Client _client;

  HolodexApi(this.apiKey, {http.Client? client}) : _client = client ?? http.Client();

  Future<List<StreamVideo>> fetchStreams(List<String> topics) async {
    if (apiKey.isEmpty) {
      throw HolodexException('No Holodex API key set. Add it in Settings.');
    }
    final requests = <Future<List<StreamVideo>>>[
      for (final topic in topics)
        for (final type in _types) _fetch(topic, type),
    ];
    final results = await Future.wait(requests);

    // Same stream can show up under several queries: dedupe by id.
    final byId = <String, StreamVideo>{};
    for (final v in results.expand((r) => r)) {
      if (v.org == 'Hololive') byId[v.id] = v; // = IsHololive in the Go code
    }
    final list = byId.values.toList()
      ..sort((a, b) {
        if (a.isLive != b.isLive) return a.isLive ? -1 : 1;
        final ta = a.startScheduled ?? DateTime(2100);
        final tb = b.startScheduled ?? DateTime(2100);
        return ta.compareTo(tb);
      });
    return list;
  }

  /// Current status of one video ("upcoming", "live", "past", "missing", ...),
  /// via GET /api/v2/videos/{id}. A 404 means the video is gone: "missing".
  Future<String> fetchStatus(String videoId) async {
    final resp = await _client
        .get(Uri.parse('https://holodex.net/api/v2/videos/$videoId'),
            headers: {'X-APIKEY': apiKey})
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode == 404) return 'missing';
    if (resp.statusCode != 200) {
      throw HolodexException('Holodex error HTTP ${resp.statusCode} for video $videoId.');
    }
    final data = jsonDecode(resp.body);
    return (data is Map ? data['status'] as String? : null) ?? 'missing';
  }

  Future<List<StreamVideo>> _fetch(String topic, String type) async {
    final uri = Uri.parse(_base).replace(queryParameters: {
      'org': 'Hololive',
      'topic': topic,
      'status': 'new,upcoming,live',
      'type': type,
      'limit': '50',
    });
    final resp = await _client
        .get(uri, headers: {'X-APIKEY': apiKey})
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw HolodexException('Holodex rejected the API key (HTTP ${resp.statusCode}).');
    }
    if (resp.statusCode != 200) {
      throw HolodexException('Holodex error HTTP ${resp.statusCode} for topic "$topic".');
    }
    final data = jsonDecode(resp.body);
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((m) => StreamVideo.fromJson(m.cast<String, dynamic>()))
        .toList();
  }
}
