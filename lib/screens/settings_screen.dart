import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/alarm_service.dart';
import '../services/holodex_api.dart';
import '../services/settings_store.dart';
import '../services/sound_service.dart';

class SettingsScreen extends StatefulWidget {
  final SettingsStore store;
  const SettingsScreen({super.key, required this.store});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _key = TextEditingController(text: widget.store.apiKey);
  final _newTopic = TextEditingController();
  late List<String> _topics = [...widget.store.topics];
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
          await HolodexApi(widget.store.apiKey).fetchStreams(widget.store.topics);
      final live = streams.where((v) => v.isLive && !v.isPlaceholder).toList();
      if (live.isEmpty) {
        _snack('No stream is live right now for your topics. Try again later.');
        return;
      }
      await AlarmService.testLiveDetection(widget.store, live.first);
      _snack('Checking ${live.first.displayChannel} in 5 s. Close the app and lock the phone.');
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
    _newTopic.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await widget.store.setApiKey(_key.text);
    await widget.store.setTopics(_topics);
  }

  void _addTopic() {
    final t = _newTopic.text.trim();
    if (t.isEmpty || _topics.contains(t)) return;
    setState(() => _topics.add(t));
    _newTopic.clear();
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
          Text('Holodex API key', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          const Text(
              'Get one at holodex.net: log in, open the account icon (top right) → Account Settings → API Key.'),
          const SizedBox(height: 8),
          TextField(
            controller: _key,
            obscureText: _obscure,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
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
          const Text('Holodex topic ids, case-sensitive (e.g. singing, Marshmallow).'),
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
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _newTopic,
                  decoration: const InputDecoration(hintText: 'Add topic', isDense: true),
                  onSubmitted: (_) => _addTopic(),
                ),
              ),
              IconButton(icon: const Icon(Icons.add), onPressed: _addTopic),
            ],
          ),
          TextButton(
            onPressed: () {
              setState(() => _topics = [...defaultTopics]);
              _save();
            },
            child: const Text('Reset to default topics'),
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
              'Live detection: picks a stream that is live right now and runs the background check on it in 5 seconds. Close the app and lock the phone: it should ring "… is LIVE now".'),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.sensors),
            label: const Text('Test live detection'),
            onPressed: _soundBusy ? null : _testLiveDetection,
          ),
        ],
      ),
    );
  }
}
