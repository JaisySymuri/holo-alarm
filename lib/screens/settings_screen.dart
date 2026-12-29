import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/alarm_service.dart';
import '../services/auto_alarm.dart';
import '../services/holodex_api.dart';
import '../services/topic_catalog.dart';
import 'topic_picker.dart';
import '../services/launch_handler.dart';
import '../services/settings_store.dart';
import '../services/sound_service.dart';

/// Published with GitHub Pages from docs/PRIVACY.md.
const privacyPolicyUrl = 'https://jaisysymuri.github.io/holo-alarm/privacy/';

class SettingsScreen extends StatefulWidget {
  final SettingsStore store;
  /// Topics in the schedule the user is looking at (for the topic picker).
  final List<TopicInfo> scheduleTopics;
  const SettingsScreen({super.key, required this.store, this.scheduleTopics = const []});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _key = TextEditingController(text: widget.store.userApiKey);
  late List<String> _topics = [...widget.store.topics];
  late List<String> _autoTopics = [...widget.store.autoTopics];
  bool _obscure = true;
  late double _ringSeconds = widget.store.ringSeconds;
  bool _soundBusy = false;

  String _soundSubtitle() {
    final ms = widget.store.ringSoundMs;
    if (ms == null) return 'Not prepared yet';
    final actual = ms / 1000;
    if (actual + 0.05 < widget.store.ringSeconds) {
      return 'Rings ${actual.toStringAsFixed(1)} s (the sound is shorter than the ring length)';
    }
    return 'Rings ${actual.toStringAsFixed(1)} s';
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _soundJob(Future<void> Function() job) async {
    setState(() => _soundBusy = true);
    try {
      await job();
    } catch (e) {
      _snack(e is PlatformException ? 'Could not use this sound: ${e.message}' : 'Could not use this sound: $e');
    }
    if (mounted) setState(() => _soundBusy = false);
  }

  Future<void> _testLiveDetection() async {
    try {
      final streams =
          await HolodexApi(widget.store.apiKey).fetchStreams(widget.store.shownTopics);
      final live = streams.where((v) => v.hasStarted && !v.isPlaceholder).toList();
      if (live.isEmpty) {
        _snack('No stream is live right now for your topics. Try again later.');
        return;
      }
      await AlarmService.testLiveDetection(widget.store, live.first);
      _snack('Checking ${live.first.displayChannel} within ~30 s. Close the app and lock the phone.');
    } catch (e) {
      _snack('Live detection test failed: $e');
    }
  }

  Future<void> _pickSound() => _soundJob(() async {
        final name = await SoundService.pickCustom(widget.store);
        if (name != null) _snack('Alarm sound set to $name');
      });

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await widget.store.setUserApiKey(_key.text);
    await widget.store.setTopics(_topics);
  }

  Future<void> _setAutoTopics(List<String> v) async {
    setState(() => _autoTopics = v);
    await widget.store.setAutoTopics(v);
    await updateAutoScan(widget.store);
  }

  Future<void> _pickAutoTopics() async {
    final picked = await showTopicPicker(
      context,
      selected: _autoTopics,
      schedule: widget.scheduleTopics,
      catalog: TopicCatalog.load(widget.store),
      title: 'Auto-alarm topics',
      requireOne: false,
    );
    if (picked == null || !mounted) return;
    await _setAutoTopics(picked);
  }

  Future<void> _pickTopics() async {
    final picked = await showTopicPicker(
      context,
      selected: _topics,
      schedule: widget.scheduleTopics,
      catalog: TopicCatalog.load(widget.store),
    );
    if (picked == null || !mounted) return;
    setState(() => _topics = picked);
    _save();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        // Edge-to-edge: keep the last item clear of the system navigation bar.
        padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.viewPaddingOf(context).bottom),
        children: [
          Text(widget.store.hasBuiltInKey ? 'Your own API key (optional)' : 'Holodex API key',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(widget.store.hasBuiltInKey
              ? 'The app has its own Holodex key built in, so you can leave this empty. '
                  'Add your own only if Holodex says it is busy. Get one at holodex.net: log in, '
                  'open the account icon (top right) → Account Settings → API Key.'
              : 'Get one at holodex.net: log in, open the account icon (top right) → Account Settings → API Key.'),
          const SizedBox(height: 8),
          TextField(
            controller: _key,
            obscureText: _obscure,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              hintText: widget.store.hasBuiltInKey ? "Empty = use the app's key" : null,
              suffixIcon: IconButton(
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            onChanged: (_) => _save(),
          ),
          const SizedBox(height: 24),
          Text('Topics', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          const Text('Alarms can only be set for streams in these topics.'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final t in _topics)
                InputChip(
                  label: Text(t),
                  onDeleted: _topics.length <= 1
                      ? null
                      : () {
                          setState(() => _topics.remove(t));
                          _save();
                        },
                ),
            ],
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('Add topics…'),
            onPressed: _pickTopics,
          ),
          TextButton(
            onPressed: () {
              setState(() => _topics = [...defaultTopics]);
              _save();
            },
            child: const Text('Reset to default topics'),
          ),
          const Divider(height: 32),
          Text('Auto-alarm topics', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          const Text('Every stream in these topics gets its alarm switched on by itself. '
              'The app checks Holodex every hour at xx:10, so a stream that started without '
              'a schedule rings then. Switch an alarm off and it stays off.'),
          const SizedBox(height: 8),
          if (_autoTopics.isEmpty)
            const Text('None', style: TextStyle(fontStyle: FontStyle.italic))
          else
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final t in _autoTopics)
                  InputChip(
                    avatar: const Icon(Icons.alarm_add, size: 18),
                    label: Text(t),
                    onDeleted: () => _setAutoTopics([..._autoTopics]..remove(t)),
                  ),
              ],
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.alarm_add),
            label: const Text('Choose auto-alarm topics…'),
            onPressed: _pickAutoTopics,
          ),
          const Divider(height: 32),
          Text('Alarm sound', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          const Text('Silence at the start of the file is skipped, and the sound is cut to the ring length. Vibration lasts as long as the sound.'),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.music_note),
            title: Text(widget.store.customSourceName ?? 'Built-in chime'),
            subtitle: Text(_soundSubtitle()),
            trailing: _soundBusy
                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                : null,
          ),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.folder_open),
                label: const Text('Choose file…'),
                onPressed: _soundBusy ? null : _pickSound,
              ),
              if (widget.store.customSourcePath != null)
                TextButton(
                  onPressed: _soundBusy ? null : () => _soundJob(() => SoundService.useBuiltin(widget.store)),
                  child: const Text('Use built-in chime'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text('Ring length: ${_ringSeconds.toStringAsFixed(1)} s'),
          Slider(
            value: _ringSeconds,
            min: 1,
            max: 15,
            divisions: 28,
            label: '${_ringSeconds.toStringAsFixed(1)} s',
            onChanged: _soundBusy ? null : (v) => setState(() => _ringSeconds = v),
            onChangeEnd: (v) => _soundJob(() async {
              await widget.store.setRingSeconds(v);
              await SoundService.rebuild(widget.store);
            }),
          ),
          const Divider(height: 32),
          Text('Test', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          const Text(
              'Rings in 10 seconds. Lock the phone or leave the app to check it rings, then tap the notification while it rings: it should open YouTube.'),
          const SizedBox(height: 8),
          FilledButton.icon(
            icon: const Icon(Icons.alarm),
            label: const Text('Test alarm in 10 s'),
            onPressed: _soundBusy
                ? null
                : () async {
                    await AlarmService.testAlarm(widget.store);
                    _snack('Test alarm set for 10 s from now');
                  },
          ),
          const SizedBox(height: 16),
          const Text(
              'Live detection: picks a stream that is live right now and runs the background check on it within about 30 seconds. Close the app and lock the phone: it should ring "… is LIVE now".'),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.sensors),
            label: const Text('Test live detection'),
            onPressed: _soundBusy ? null : _testLiveDetection,
          ),
          const Divider(height: 32),
          Text('About', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          const Text('Schedule data from Holodex. Holo Alarm is a free fan project, '
              'not affiliated with Holodex, Hololive or COVER Corp.'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => openExternal('https://holodex.net'),
                child: const Text('holodex.net'),
              ),
              TextButton(
                onPressed: () => openExternal('https://docs.holodex.net/#section/LICENSE'),
                child: const Text('Holodex API license'),
              ),
              TextButton(
                onPressed: () => openExternal(privacyPolicyUrl),
                child: const Text('Privacy policy'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
