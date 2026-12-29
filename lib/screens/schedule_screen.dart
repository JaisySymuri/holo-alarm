import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/stream_video.dart';
import '../services/alarm_service.dart';
import '../services/auto_alarm.dart';
import '../services/holodex_api.dart';
import '../services/launch_handler.dart';
import '../services/settings_store.dart';
import 'settings_screen.dart';

class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key});

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> with WidgetsBindingObserver {
  SettingsStore? _store;
  List<StreamVideo> _streams = [];
  List<TopicInfo> _scheduleTopics = []; // every topic with streams now, for the picker
  Map<String, WatchedStream> _watched = {};
  String? _error;
  bool _loading = false;
  List<String> _missingPermissions = [];
  Timer? _ticker;
  DateTime? _lastRefresh; // last successful fetch

  /// Reopening the app within this time doesn't hit Holodex again.
  static const _minAutoRefreshGap = Duration(minutes: 2);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ticker = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    await handleAlarmLaunch(); // opened by tapping the alarm -> YouTube opens on top
    await _init();
  }

  Future<void> _init() async {
    _store = await SettingsStore.open();
    await _checkPermissions();
    await _refresh(force: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      handleAlarmLaunch();
      _checkPermissions();
      _refresh();
    }
  }

  Future<void> _checkPermissions() async {
    final missing = <String>[];
    if (!await Permission.notification.isGranted) missing.add('Notifications');
    if (!await Permission.scheduleExactAlarm.isGranted) missing.add('Alarms & reminders');
    if (!await Permission.ignoreBatteryOptimizations.isGranted) {
      missing.add('Battery: unrestricted');
    }
    if (mounted) setState(() => _missingPermissions = missing);
  }

  Future<void> _requestPermissions() async {
    await Permission.notification.request();
    await Permission.scheduleExactAlarm.request();
    await Permission.ignoreBatteryOptimizations.request();
    await _checkPermissions();
  }

  /// Fetches the schedule. Automatic refreshes (app resumed) are skipped if the
  /// last one was under [_minAutoRefreshGap] ago or Holodex rate-limited us;
  /// [force] (first load, pull-to-refresh, back from Settings) always tries.
  Future<void> _refresh({bool force = false}) async {
    final store = _store;
    if (store == null || _loading) return;
    await store.reload();
    final now = DateTime.now();
    if (!force) {
      final recent = _lastRefresh != null && now.difference(_lastRefresh!) < _minAutoRefreshGap;
      if (recent || store.isRateLimited(now)) return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    var autoCount = 0;
    try {
      final all = await HolodexApi(store.apiKey).fetchAllStreams();
      final streams = filterAndSort(all, store.shownTopics);
      await AlarmService.sync(store, streams);
      autoCount = await autoArm(store, all);
      _streams = streams;
      _scheduleTopics = scheduleTopics(all);
      _lastRefresh = DateTime.now();
      await store.setRateLimitedUntil(null);
    } on HolodexRateLimited catch (e) {
      await store.setRateLimitedUntil(e.until);
      final at = e.until == null ? 'in a few minutes' : 'after ${DateFormat('HH:mm').format(e.until!)}';
      _error = 'Holodex is busy right now (too many requests). Pull to refresh $at, '
          'or add your own API key in Settings.';
    } catch (e) {
      _error = e.toString();
    }
    await store.reload();
    if (!mounted) return;
    setState(() {
      _watched = store.watched;
      _loading = false;
    });
    if (autoCount > 0) {
      _snack('Auto alarm switched on for $autoCount stream${autoCount == 1 ? '' : 's'}');
    }
  }

  Future<void> _toggle(StreamVideo v, bool on) async {
    final store = _store!;
    if (on) {
      if (!await AlarmService.arm(store, v)) {
        _snack('This stream has no future start time.');
      }
    } else {
      await AlarmService.disarm(store, v.id);
    }
    await store.reload();
    setState(() => _watched = store.watched);
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  /// Alarms that rang in the last 30 minutes. The alarm's "ended" notification
  /// opens the app normally (it carries no alarm id), so these get a big button here.
  List<WatchedStream> get _justStarted {
    final now = DateTime.now();
    return _watched.values
        .where((w) =>
            !w.startScheduled.isAfter(now) &&
            now.difference(w.startScheduled) < const Duration(minutes: 30))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    // "Live now" = really started. Holodex also marks waiting rooms "live";
    // those stay under Upcoming until YouTube reports an actual start.
    final live = _streams.where((s) => s.hasStarted).toList();
    final upcoming = _streams.where((s) => !s.hasStarted).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Holo Alarm'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) => SettingsScreen(store: _store!, scheduleTopics: _scheduleTopics)),
              );
              _refresh(force: true); // topics or key may have changed
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _refresh(force: true),
        child: ListView(
          padding: EdgeInsets.only(bottom: 24 + MediaQuery.viewPaddingOf(context).bottom),
          children: [
            if (_loading) const LinearProgressIndicator(),
            if (_missingPermissions.isNotEmpty) _permissionCard(),
            if (_error != null) _errorCard(_error!),
            for (final w in _justStarted) _justStartedCard(w),
            if (live.isNotEmpty) _header('Live now'),
            for (final v in live) _StreamTile(video: v, watched: false, onToggle: null),
            if (upcoming.isNotEmpty) _header('Upcoming'),
            for (final v in upcoming)
              _StreamTile(
                video: v,
                watched: _watched.containsKey(v.id),
                onToggle: (on) => _toggle(v, on),
              ),
            if (!_loading && _streams.isEmpty && _error == null)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text('No scheduled streams for your topics.')),
              ),
            _holodexCredit(),
          ],
        ),
      ),
    );
  }

  /// Attribution asked for by Holodex: visible, with a link.
  Widget _holodexCredit() => Padding(
        padding: const EdgeInsets.only(top: 24),
        child: Center(
          child: TextButton.icon(
            icon: const Icon(Icons.info_outline, size: 16),
            label: const Text('Schedule data from Holodex · holodex.net'),
            onPressed: () => openExternal('https://holodex.net'),
          ),
        ),
      );

  Widget _header(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      );

  Widget _permissionCard() => Card(
        color: Theme.of(context).colorScheme.errorContainer,
        margin: const EdgeInsets.all(12),
        child: ListTile(
          leading: const Icon(Icons.warning_amber),
          title: const Text('Alarms may not ring'),
          subtitle: Text('Missing: ${_missingPermissions.join(', ')}'),
          trailing: FilledButton(onPressed: _requestPermissions, child: const Text('Fix')),
        ),
      );

  Widget _errorCard(String msg) => Card(
        margin: const EdgeInsets.all(12),
        child: ListTile(leading: const Icon(Icons.error_outline), title: Text(msg)),
      );

  Widget _justStartedCard(WatchedStream w) => Card(
        color: Colors.red.shade900,
        margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        child: ListTile(
          leading: const Icon(Icons.notifications_active, color: Colors.white),
          title: Text('${w.channel} just started', style: const TextStyle(color: Colors.white)),
          subtitle: Text(w.title,
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70)),
          trailing: FilledButton.tonal(
            onPressed: () => openExternal(w.watchUrl),
            child: const Text('Watch'),
          ),
        ),
      );
}

class _StreamTile extends StatelessWidget {
  final StreamVideo video;
  final bool watched;
  final ValueChanged<bool>? onToggle;

  const _StreamTile({required this.video, required this.watched, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    final v = video;
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => openExternal(v.watchUrl),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 128,
                height: 72,
                child: v.thumbnailUrl.isEmpty
                    ? const ColoredBox(color: Colors.black26)
                    : Image.network(v.thumbnailUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black26)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(v.displayChannel,
                      style: theme.textTheme.labelLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(v.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall),
                  const SizedBox(height: 2),
                  Text(_when(v),
                      style: theme.textTheme.labelSmall?.copyWith(
                          color: v.hasStarted ? Colors.redAccent : theme.colorScheme.primary)),
                ],
              ),
            ),
            if (onToggle != null)
              Column(
                children: [
                  Icon(watched ? Icons.alarm_on : Icons.alarm_off,
                      size: 18, color: watched ? theme.colorScheme.primary : theme.disabledColor),
                  Switch(value: watched, onChanged: onToggle),
                ],
              )
            else
              const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Icon(Icons.play_circle_fill, color: Colors.redAccent, size: 32),
              ),
          ],
        ),
      ),
    );
  }

  static String _when(StreamVideo v) {
    final topic = v.topicId != null ? ' · ${v.topicId}' : '';
    if (v.hasStarted) return '● LIVE$topic';
    if (v.isWaitingRoom) return 'Waiting room · not started yet$topic';
    final t = v.startScheduled;
    if (t == null) return 'Time TBD$topic';
    final now = DateTime.now();
    final sameDay = t.year == now.year && t.month == now.month && t.day == now.day;
    final clock = DateFormat(sameDay ? "'Today' HH:mm" : 'EEE d MMM HH:mm').format(t);
    final diff = t.difference(now);
    String rel;
    if (diff.isNegative) {
      rel = 'starting soon';
    } else if (diff.inHours >= 1) {
      rel = 'in ${diff.inHours}h ${diff.inMinutes % 60}m';
    } else {
      rel = 'in ${diff.inMinutes}m';
    }
    return '$clock · $rel$topic';
  }
}
