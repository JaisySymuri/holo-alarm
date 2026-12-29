import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Default Holodex topics to watch.
const defaultTopics = ['singing', 'Marshmallow', 'announce', 'talk', 'News_Show', 'Anniversary'];

/// The app's own Holodex key, built in at build time (never committed):
///   flutter build apk --dart-define=HOLODEX_API_KEY=xxxx
/// Holodex asked apps to use one key for all users rather than one per user.
const _builtInApiKey = String.fromEnvironment('HOLODEX_API_KEY');

/// A stream the user switched the alarm on for.
class WatchedStream {
  final String videoId;
  final int alarmId;
  final String title;
  final String channel;
  final DateTime startScheduled;
  final String? link; // placeholder link, if any
  /// True once the "is LIVE now" ring went off: stop checking, never ring it again.
  final bool liveRung;

  const WatchedStream({
    required this.videoId,
    required this.alarmId,
    required this.title,
    required this.channel,
    required this.startScheduled,
    this.link,
    this.liveRung = false,
  });

  /// Placeholders are external events (no YouTube status), so they only get the scheduled ring.
  bool get isPlaceholder => link != null && link!.isNotEmpty;

  String get watchUrl =>
      (link != null && link!.isNotEmpty) ? link! : 'https://www.youtube.com/watch?v=$videoId';

  WatchedStream copyWith({DateTime? startScheduled, String? title, bool? liveRung}) =>
      WatchedStream(
        videoId: videoId,
        alarmId: alarmId,
        title: title ?? this.title,
        channel: channel,
        startScheduled: startScheduled ?? this.startScheduled,
        link: link,
        liveRung: liveRung ?? this.liveRung,
      );

  Map<String, dynamic> toJson() => {
        'videoId': videoId,
        'alarmId': alarmId,
        'title': title,
        'channel': channel,
        'start': startScheduled.toUtc().toIso8601String(),
        'link': link,
        'liveRung': liveRung,
      };

  factory WatchedStream.fromJson(Map<String, dynamic> j) => WatchedStream(
        videoId: j['videoId'] as String,
        alarmId: j['alarmId'] as int,
        title: j['title'] as String? ?? '',
        channel: j['channel'] as String? ?? '',
        startScheduled: DateTime.parse(j['start'] as String).toLocal(),
        link: j['link'] as String?,
        liveRung: j['liveRung'] as bool? ?? false,
      );
}

/// Persistent settings + the set of watched streams.
/// Used from both the UI isolate and the background (WorkManager) isolate,
/// so every read starts with reload().
class SettingsStore {
  static const _kApiKey = 'apiKey';
  static const _kTopics = 'topics';
  static const _kWatched = 'watched';

  final SharedPreferences _prefs;
  SettingsStore._(this._prefs);

  static Future<SettingsStore> open() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return SettingsStore._(prefs);
  }

  Future<void> reload() => _prefs.reload();

  /// The key every request uses: the user's own key if they entered one,
  /// otherwise the app's built-in key.
  String get apiKey => userApiKey.isNotEmpty ? userApiKey : _builtInApiKey;

  /// Optional: the user's own key (for builds without a built-in key, or to get
  /// away from a rate-limited shared key). Empty = use the built-in key.
  String get userApiKey => _prefs.getString(_kApiKey)?.trim() ?? '';
  Future<void> setUserApiKey(String v) =>
      v.trim().isEmpty ? _prefs.remove(_kApiKey) : _prefs.setString(_kApiKey, v.trim());

  bool get hasBuiltInKey => _builtInApiKey.isNotEmpty;

  // --- Topic catalog cache (for the picker) ------------------------------
  static const _kTopicCatalog = 'topicCatalog';
  static const _kTopicCatalogAt = 'topicCatalogFetchedAt';

  String? get topicCatalogJson => _prefs.getString(_kTopicCatalog);
  DateTime? get topicCatalogFetchedAt {
    final ms = _prefs.getInt(_kTopicCatalogAt);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setTopicCatalog(String json, DateTime fetchedAt) async {
    await _prefs.setString(_kTopicCatalog, json);
    await _prefs.setInt(_kTopicCatalogAt, fetchedAt.millisecondsSinceEpoch);
  }

  // --- Rate limiting (HTTP 429) -----------------------------------------
  static const _kRateLimitedUntil = 'rateLimitedUntil';

  /// Holodex said "too many requests" until this time: background work waits.
  DateTime? get rateLimitedUntil {
    final ms = _prefs.getInt(_kRateLimitedUntil);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  bool isRateLimited(DateTime now) => rateLimitedUntil?.isAfter(now) ?? false;

  Future<void> setRateLimitedUntil(DateTime? t) => t == null
      ? _prefs.remove(_kRateLimitedUntil)
      : _prefs.setInt(_kRateLimitedUntil, t.millisecondsSinceEpoch);

  List<String> get topics => _prefs.getStringList(_kTopics) ?? defaultTopics;
  Future<void> setTopics(List<String> v) => _prefs.setStringList(_kTopics, v);

  // --- Auto-alarm topics -------------------------------------------------
  static const _kAutoTopics = 'autoTopics';
  static const _kAutoDismissed = 'autoDismissed';

  /// Streams in these topics get their alarm switched on automatically. Empty by default.
  List<String> get autoTopics => _prefs.getStringList(_kAutoTopics) ?? const [];
  Future<void> setAutoTopics(List<String> v) => _prefs.setStringList(_kAutoTopics, v);

  /// The schedule shows both lists, so an auto alarm is never on a hidden stream.
  List<String> get shownTopics => {...topics, ...autoTopics}.toList();

  /// Video ids whose alarm the user switched off: never switched on again automatically.
  Set<String> get autoDismissed => (_prefs.getStringList(_kAutoDismissed) ?? const []).toSet();
  Future<void> setAutoDismissed(Set<String> v) =>
      _prefs.setStringList(_kAutoDismissed, v.toList());

  // --- Live check retries ----------------------------------------------
  /// How many live checks in a row failed for this alarm (no network). Sets the
  /// retry delay, and retries run as a short foreground service.
  int liveCheckFailures(int alarmId) => _prefs.getInt('liveCheckFailures_$alarmId') ?? 0;
  Future<void> setLiveCheckFailures(int alarmId, int n) => n > 0
      ? _prefs.setInt('liveCheckFailures_$alarmId', n)
      : _prefs.remove('liveCheckFailures_$alarmId');

  // --- Alarm sound -------------------------------------------------------
  static const _kRingSeconds = 'ringSeconds';
  static const _kSourcePath = 'soundSourcePath';
  static const _kSourceName = 'soundSourceName';
  static const _kRingPath = 'ringSoundPath';
  static const _kRingMs = 'ringSoundMs';

  /// How long the alarm rings: the sound is trimmed to this length.
  double get ringSeconds => _prefs.getDouble(_kRingSeconds) ?? 2.0;
  Future<void> setRingSeconds(double v) => _prefs.setDouble(_kRingSeconds, v);

  /// The user's picked file (copied into app storage), or null for the built-in chime.
  String? get customSourcePath => _prefs.getString(_kSourcePath);
  String? get customSourceName => _prefs.getString(_kSourceName);
  Future<void> setCustomSource(String? path, String? name) async {
    if (path == null) {
      await _prefs.remove(_kSourcePath);
      await _prefs.remove(_kSourceName);
    } else {
      await _prefs.setString(_kSourcePath, path);
      await _prefs.setString(_kSourceName, name ?? 'Custom sound');
    }
  }

  /// The trimmed WAV the alarm actually plays, and its real length.
  String? get ringSoundPath => _prefs.getString(_kRingPath);
  int? get ringSoundMs => _prefs.getInt(_kRingMs);
  Future<void> setRingSound(String path, int ms) async {
    await _prefs.setString(_kRingPath, path);
    await _prefs.setInt(_kRingMs, ms);
  }

  // --- Watched streams ---------------------------------------------------
  Map<String, WatchedStream> get watched {
    final raw = _prefs.getString(_kWatched);
    if (raw == null) return {};
    final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    return {for (final j in list) j['videoId'] as String: WatchedStream.fromJson(j)};
  }

  Future<void> saveWatched(Map<String, WatchedStream> w) =>
      _prefs.setString(_kWatched, jsonEncode(w.values.map((e) => e.toJson()).toList()));

  WatchedStream? watchedByAlarmId(int alarmId) {
    for (final w in watched.values) {
      if (w.alarmId == alarmId) return w;
    }
    return null;
  }
}

/// Stable positive 31-bit alarm id from a video id (FNV-1a).
int alarmIdFor(String videoId) {
  var h = 0x811c9dc5;
  for (final c in videoId.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xffffffff;
  }
  final id = h & 0x7fffffff;
  return id < 100 ? id + 100 : id; // ids < 100 reserved (test alarm = 1)
}
