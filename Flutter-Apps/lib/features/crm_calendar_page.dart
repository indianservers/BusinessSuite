import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';

class CrmCalendarPage extends StatefulWidget {
  const CrmCalendarPage({
    super.key,
    required this.api,
    required this.headers,
    this.cacheScope,
    this.offline = false,
    this.userId,
    this.initialDate,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final String? cacheScope;
  final bool offline;
  final int? userId;
  final DateTime? initialDate;

  @override
  State<CrmCalendarPage> createState() => _CrmCalendarPageState();
}

class _CrmCalendarPageState extends State<CrmCalendarPage> {
  static const _path = '/crm/calendar';
  static const _types = {
    'task': 'Tasks',
    'meeting': 'Meetings',
    'call': 'Calls',
    'activity': 'Activities',
    'quotation': 'Quotation expiries',
    'deal': 'Expected deal closes',
  };

  late final _session = widget.api.sessionRevision;
  late bool _offline = widget.offline;
  late DateTime _day = DateUtils.dateOnly(widget.initialDate ?? DateTime.now());
  late var _events = _load();
  Json? _cached;
  int _generation = 0;
  String _type = '';
  String _status = '';
  bool _mine = false;

  Future<({Json? record, bool live})> _load() {
    final generation = ++_generation;
    final start = _day.toUtc();
    final end = DateTime(
      _day.year,
      _day.month,
      _day.day + 1,
    ).toUtc().subtract(const Duration(milliseconds: 1));
    final scope = widget.cacheScope;
    final branch = widget.headers['X-Suite-Branch'] ?? '';
    final prefix = scope == null ? null : '$scope:$_path:$branch:';
    return loadCrmDetail(
      api: widget.api,
      path: _path,
      scope: scope,
      cacheKey: prefix == null ? null : '$prefix${start.toIso8601String()}',
      clearDeniedSnapshots: prefix == null
          ? null
          : () => clearCrmDetailSnapshots(prefix),
      headers: widget.headers,
      offline: _offline,
      query: {
        'startDate': start.toIso8601String(),
        'endDate': end.toIso8601String(),
      },
      project: (record) => record,
      shouldCache: () => generation == _generation,
      onCached: (record) {
        if (mounted &&
            generation == _generation &&
            _session == widget.api.sessionRevision) {
          setState(() => _cached = record);
        }
      },
    );
  }

  void _openDay(DateTime day, {bool reconnect = false}) => setState(() {
    _day = DateUtils.dateOnly(day);
    if (reconnect) _offline = false;
    _status = '';
    _cached = null;
    _events = _load();
  });

  Future<void> _chooseDay() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
    );
    if (mounted && selected != null) _openDay(selected);
  }

  String? _time(Object? value) {
    final date = DateTime.tryParse('${value ?? ''}')?.toLocal();
    return date == null ? null : TimeOfDay.fromDateTime(date).format(context);
  }

  IconData _icon(Object? type) => switch (type) {
    'meeting' => Icons.groups_outlined,
    'call' => Icons.call_outlined,
    'task' => Icons.task_alt,
    'deal' => Icons.handshake_outlined,
    'quotation' => Icons.request_quote_outlined,
    _ => Icons.event_note,
  };

  Future<void> _showEvent(Json event) => showModalBottomSheet(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            '${event['title']}',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (_time(event['start']) case final String start)
            ListTile(
              leading: const Icon(Icons.schedule),
              title: Text(start),
              subtitle: event['end'] == event['start']
                  ? null
                  : Text('Ends ${_time(event['end']) ?? ''}'),
            ),
          for (final (key, label) in const [
            ('category', 'Type'),
            ('status', 'Status'),
            ('externalProvider', 'Calendar provider'),
            ('syncStatus', 'Sync status'),
          ])
            if (event[key] != null && '${event[key]}'.isNotEmpty)
              ListTile(title: Text(label), subtitle: Text('${event[key]}')),
        ],
      ),
    ),
  );

  Widget _list(Json? record, {required bool live, required bool refreshing}) {
    final events = (record?['items'] as List? ?? []).cast<Json>();
    final statuses = {
      for (final event in events)
        if (event['status'] case final String value when value.isNotEmpty)
          value,
    };
    final rows = events
        .where(
          (event) =>
              (_type.isEmpty || event['type'] == _type) &&
              (_status.isEmpty || event['status'] == _status) &&
              (!_mine || event['ownerId'] == widget.userId),
        )
        .toList();
    return Column(
      children: [
        if (!live && record != null)
          Text(
            refreshing ? 'Saved agenda · refreshing' : 'Saved agenda · offline',
          ),
        ExpansionTile(
          title: const Text('Calendar filters'),
          childrenPadding: const EdgeInsets.symmetric(horizontal: 16),
          children: [
            DropdownButtonFormField<String>(
              initialValue: _type,
              decoration: const InputDecoration(labelText: 'Event type'),
              items: [
                const DropdownMenuItem(
                  value: '',
                  child: Text('All event types'),
                ),
                for (final type in _types.entries)
                  DropdownMenuItem(value: type.key, child: Text(type.value)),
              ],
              onChanged: (value) => setState(() => _type = value!),
            ),
            DropdownButtonFormField<String>(
              key: ValueKey((_day, _status)),
              initialValue: statuses.contains(_status) ? _status : '',
              decoration: const InputDecoration(labelText: 'Status'),
              items: [
                const DropdownMenuItem(value: '', child: Text('All statuses')),
                for (final value in statuses)
                  DropdownMenuItem(value: value, child: Text(value)),
              ],
              onChanged: (value) => setState(() => _status = value!),
            ),
            if (widget.userId != null)
              SwitchListTile(
                title: const Text('Assigned to me'),
                value: _mine,
                onChanged: (value) => setState(() => _mine = value),
              ),
          ],
        ),
        Expanded(
          child: rows.isEmpty
              ? Center(
                  child: Text(
                    record == null
                        ? 'Connect to load this day.'
                        : 'No calendar events match this day.',
                  ),
                )
              : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    return ListTile(
                      leading: Icon(_icon(row['type'])),
                      title: Text('${row['title']}'),
                      subtitle: Text(
                        [
                          _time(row['start']),
                          row['category'],
                          row['status'],
                        ].nonNulls.join(' · '),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _showEvent(row),
                    );
                  },
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('CRM Calendar'),
      actions: [
        TextButton(
          onPressed: () => _openDay(DateTime.now()),
          child: const Text('Today'),
        ),
        IconButton(
          tooltip: 'Refresh calendar',
          onPressed: () => _openDay(_day, reconnect: true),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Previous day',
              onPressed: () =>
                  _openDay(DateTime(_day.year, _day.month, _day.day - 1)),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: TextButton.icon(
                onPressed: _chooseDay,
                icon: const Icon(Icons.today_outlined),
                label: Text(
                  MaterialLocalizations.of(context).formatFullDate(_day),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Next day',
              onPressed: () =>
                  _openDay(DateTime(_day.year, _day.month, _day.day + 1)),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        Expanded(
          child: FutureBuilder(
            future: _events,
            builder: (context, snapshot) {
              if (_session != widget.api.sessionRevision) {
                return const SizedBox.shrink();
              }
              if (snapshot.connectionState != ConnectionState.done) {
                return _cached == null
                    ? const Center(child: CircularProgressIndicator())
                    : _list(_cached, live: false, refreshing: true);
              }
              if (snapshot.hasError) {
                return Center(child: Text('${snapshot.error}'));
              }
              final result = snapshot.requireData;
              return _list(result.record, live: result.live, refreshing: false);
            },
          ),
        ),
      ],
    ),
  );
}
