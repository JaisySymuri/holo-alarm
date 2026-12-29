/// One stream from the Holodex `/api/v2/live` endpoint.
class StreamVideo {
  final String id;
  final String title;
  final String type; // "stream" or "placeholder"
  final String? topicId;
  final String status; // "new", "upcoming", "live", ...
  final DateTime? startScheduled;
  final DateTime? startActual;
  final String channelName;
  final String? channelEnglishName;
  final String? channelPhoto;
  final String? org;
  final String? link; // placeholders point somewhere else (e.g. X/Twitter)
  final String? thumbnail; // placeholders carry their own thumbnail

  const StreamVideo({
    required this.id,
    required this.title,
    required this.type,
    required this.status,
    required this.channelName,
    this.topicId,
    this.startScheduled,
    this.startActual,
    this.channelEnglishName,
    this.channelPhoto,
    this.org,
    this.link,
    this.thumbnail,
  });

  factory StreamVideo.fromJson(Map<String, dynamic> j) {
    final ch = (j['channel'] as Map?)?.cast<String, dynamic>() ?? const {};
    DateTime? parse(Object? v) =>
        v is String && v.isNotEmpty ? DateTime.tryParse(v)?.toLocal() : null;
    return StreamVideo(
      id: j['id'] as String,
      title: (j['title'] as String?) ?? '',
      type: (j['type'] as String?) ?? 'stream',
      topicId: j['topic_id'] as String?,
      status: (j['status'] as String?) ?? 'upcoming',
      // Placeholders sometimes only have available_at.
      startScheduled: parse(j['start_scheduled']) ?? parse(j['available_at']),
      startActual: parse(j['start_actual']),
      channelName: (ch['name'] as String?) ?? '',
      channelEnglishName: ch['english_name'] as String?,
      channelPhoto: ch['photo'] as String?,
      org: ch['org'] as String?,
      link: j['link'] as String?,
      thumbnail: j['thumbnail'] as String?,
    );
  }

  /// Holodex says "live". This alone can be a waiting room that never started.
  bool get isLive => status == 'live';

  /// Really started: "live" AND YouTube reported an actual start time.
  bool get hasStarted => isLive && startActual != null;

  /// Marked "live" by Holodex, but YouTube has no actual start time yet.
  bool get isWaitingRoom => isLive && startActual == null;
  bool get isPlaceholder => type == 'placeholder';

  String get displayChannel =>
      (channelEnglishName?.isNotEmpty ?? false) ? channelEnglishName! : channelName;

  /// Where tapping should take you: the YouTube video, or the placeholder's own link.
  String get watchUrl => youtubeOrLinkUrl(id, isPlaceholder ? link : null);

  String get thumbnailUrl => isPlaceholder
      ? (thumbnail ?? channelPhoto ?? '')
      : 'https://i.ytimg.com/vi/$id/mqdefault.jpg';
}

String youtubeOrLinkUrl(String videoId, String? placeholderLink) {
  if (placeholderLink != null && placeholderLink.isNotEmpty) return placeholderLink;
  return 'https://www.youtube.com/watch?v=$videoId';
}
