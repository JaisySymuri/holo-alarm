import 'package:flutter/material.dart';

import '../services/holodex_api.dart';

/// Bottom sheet for choosing topics. Returns the new selection, or null if
/// dismissed. Sections:
///  - "In the schedule now": topics with streams right now (no extra request)
///  - "Popular": the full Holodex list (cached weekly), searchable
///  - "Add '...'": free text for a topic id not in either list
Future<List<String>?> showTopicPicker(
  BuildContext context, {
  required List<String> selected,
  required List<TopicInfo> schedule,
  required Future<List<TopicInfo>> catalog,
  String title = 'Topics',
  bool requireOne = true,
}) =>
    showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _TopicPicker(
          selected: selected, schedule: schedule, catalog: catalog,
          title: title, requireOne: requireOne),
    );

class _TopicPicker extends StatefulWidget {
  final List<String> selected;
  final List<TopicInfo> schedule;
  final Future<List<TopicInfo>> catalog;
  final String title;
  final bool requireOne; // the schedule needs at least one topic; auto alarms don't
  const _TopicPicker({
    required this.selected,
    required this.schedule,
    required this.catalog,
    required this.title,
    required this.requireOne,
  });

  @override
  State<_TopicPicker> createState() => _TopicPickerState();
}

class _TopicPickerState extends State<_TopicPicker> {
  late final List<String> _selected = [...widget.selected];
  final _search = TextEditingController();
  List<TopicInfo>? _catalog; // null while loading

  @override
  void initState() {
    super.initState();
    widget.catalog.then((c) {
      if (mounted) setState(() => _catalog = c);
    });
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggle(String id) => setState(() {
        if (_selected.contains(id)) {
          if (!widget.requireOne || _selected.length > 1) _selected.remove(id);
        } else {
          _selected.add(id);
        }
      });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = _search.text.trim();
    final catalog = _catalog ?? const <TopicInfo>[];
    final scheduleCount = {for (final t in widget.schedule) t.id: t.count};
    final catalogCount = {for (final t in catalog) t.id: t.count};

    Widget tile(String id) {
      final streams = scheduleCount[id];
      final videos = catalogCount[id];
      return CheckboxListTile(
        dense: true,
        value: _selected.contains(id),
        onChanged: (_) => _toggle(id),
        title: Text(id),
        subtitle: Text([
          if (streams != null) '$streams stream${streams == 1 ? '' : 's'} now',
          if (videos != null) '$videos videos on Holodex',
        ].join(' · ')),
      );
    }

    Widget header(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(text, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
        );

    final List<Widget> body;
    if (query.isEmpty) {
      final inSchedule = {for (final t in widget.schedule) t.id};
      final popular = searchTopics('', const [], catalog, limit: 40)
          .where((id) => !inSchedule.contains(id))
          .toList();
      body = [
        header('In the schedule now'),
        if (widget.schedule.isEmpty)
          const ListTile(dense: true, title: Text('Refresh the schedule to see topics with streams now.')),
        for (final t in widget.schedule) tile(t.id),
        header('Popular on Holodex (all orgs)'),
        if (_catalog == null) const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator()),
        if (_catalog != null && catalog.isEmpty)
          const ListTile(dense: true, title: Text("Couldn't load the full topic list. Search or type a topic id above.")),
        for (final id in popular) tile(id),
      ];
    } else {
      final matches = searchTopics(query, widget.schedule, catalog);
      final exact = matches.contains(query) || _selected.contains(query);
      body = [
        if (!exact)
          ListTile(
            leading: const Icon(Icons.add),
            title: Text("Add '$query'"),
            subtitle: const Text('Topic ids are case-sensitive: use the exact spelling from Holodex'),
            onTap: () => setState(() {
              _selected.add(query);
              _search.clear();
            }),
          ),
        for (final id in matches) tile(id),
        if (matches.isEmpty && _catalog == null)
          const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator()),
      ];
    }

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (context, scroll) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
            child: Row(
              children: [
                Expanded(child: Text('${widget.title} (${_selected.length})', style: theme.textTheme.titleMedium)),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(_selected),
                  child: const Text('Done'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: TextField(
              controller: _search,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Search or type a topic id',
                isDense: true,
                border: const OutlineInputBorder(),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(icon: const Icon(Icons.clear), onPressed: _search.clear),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              controller: scroll,
              padding: EdgeInsets.only(bottom: 16 + MediaQuery.viewInsetsOf(context).bottom),
              children: body,
            ),
          ),
        ],
      ),
    );
  }
}
