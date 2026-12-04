import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';

const _callDirections = ['Inbound', 'Outbound', 'Missed'];

DateTime? _localActivityTime(String raw) {
  final zoned = RegExp(r'[Zz]$|[+-]\d\d:\d\d$').hasMatch(raw);
  return DateTime.tryParse(zoned ? raw : '${raw}Z')?.toLocal();
}

String _displayActivityTime(BuildContext context, String raw) {
  final date = _localActivityTime(raw);
  if (date == null) return raw;
  return _formatActivityTime(context, date);
}

String _formatActivityTime(BuildContext context, DateTime date) =>
    '${MaterialLocalizations.of(context).formatMediumDate(date)} · '
    '${TimeOfDay.fromDateTime(date).format(context)}';

const _relatedEntities = {
  'lead': 'leads',
  'contact': 'contacts',
  'company': 'companies',
  'deal': 'deals',
};

Future<DateTime?> _pickEngagementTime(
  BuildContext context,
  DateTime current,
) async {
  final day = await showDatePicker(
    context: context,
    initialDate: current,
    firstDate: DateTime(2000),
    lastDate: DateTime(2100, 12, 31),
  );
  if (!context.mounted || day == null) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(current),
  );
  if (time == null) return null;
  return DateTime(day.year, day.month, day.day, time.hour, time.minute);
}

enum CrmEngagementKind {
  calls('Calls', 'call_time'),
  meetings('Meetings', 'start_time');

  const CrmEngagementKind(this.title, this.dateField);
  final String title;
  final String dateField;
  String get endpoint => '/crm/$name';
}

class CrmEngagementsPage extends StatefulWidget {
  const CrmEngagementsPage({
    super.key,
    required this.api,
    required this.kind,
    this.cacheScope,
    this.headers = const {},
    this.offline = false,
    this.canCreateFollowUp = false,
    this.userId,
  });

  final ApiClient api;
  final CrmEngagementKind kind;
  final String? cacheScope;
  final Map<String, String> headers;
  final bool offline;
  final bool canCreateFollowUp;
  final int? userId;

  @override
  State<CrmEngagementsPage> createState() => _CrmEngagementsPageState();
}

class _CrmEngagementsPageState extends State<CrmEngagementsPage> {
  final _search = TextEditingController();
  late final _session = widget.api.sessionRevision;
  late bool _offline = widget.offline;
  late var _records = _load();
  int _page = 1;
  String _query = '';
  String _view = 'all';
  String _statusFilter = 'all';
  String? _groupBy;
  bool _mine = false;
  bool _canManage = false;
  String? _notice;
  int _loadGeneration = 0;
  Json? _savedWhileRefreshing;

  Future<({Json? record, bool live})> _load() async {
    final revision = _session;
    final generation = ++_loadGeneration;
    final kind = widget.kind;
    final page = _page;
    final search = _query;
    final now = DateTime.now();
    final query = <String, dynamic>{
      'page': page,
      'per_page': 25,
      'search': search,
      'sort_by': kind.dateField,
      'sort_order': _view == 'upcoming' ? 'asc' : 'desc',
      'activity_view': _view,
      if (_statusFilter != 'all')
        (kind == CrmEngagementKind.meetings ? 'status' : 'direction'):
            _statusFilter,
      if (_mine) 'owner_id': widget.userId,
      if (_view == 'today') ...{
        'local_day_start': DateTime(
          now.year,
          now.month,
          now.day,
        ).toUtc().toIso8601String(),
        'local_day_end': DateTime(
          now.year,
          now.month,
          now.day + 1,
        ).toUtc().toIso8601String(),
      },
    };
    final scope = widget.cacheScope;
    final branch = widget.headers['X-Suite-Branch'] ?? '';
    final cachePrefix = scope == null
        ? null
        : '$scope:${kind.endpoint}:$branch:';
    final result = await loadCrmDetail(
      api: widget.api,
      path: kind.endpoint,
      scope: scope,
      cacheKey: cachePrefix == null
          ? null
          : '$cachePrefix${Uri.encodeComponent(jsonEncode(query))}',
      clearDeniedSnapshots: cachePrefix == null
          ? null
          : () => clearCrmDetailSnapshots(cachePrefix),
      headers: widget.headers,
      offline: _offline,
      query: query,
      project: (record) => record,
      shouldCache: () => generation == _loadGeneration,
      onCached: (record) {
        if (mounted &&
            generation == _loadGeneration &&
            revision == widget.api.sessionRevision) {
          setState(() => _savedWhileRefreshing = record);
        }
      },
    );
    if (result.live) {
      try {
        final permissions =
            await widget.api.request(
                  'GET',
                  '/crm/engagements/permissions',
                  scopeHeaders: widget.headers,
                )
                as Json;
        if (mounted &&
            generation == _loadGeneration &&
            revision == widget.api.sessionRevision) {
          _canManage = (permissions[kind.name] as Json?)?['manage'] == true;
        }
      } catch (_) {}
    }
    return result;
  }

  void _showPage(int page, {bool reconnect = false, String? search}) {
    setState(() {
      _page = page;
      _query = search ?? _query;
      _canManage = false;
      _savedWhileRefreshing = null;
      if (reconnect) _offline = false;
      _records = _load();
    });
  }

  Future<void> _edit([Json? record]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _EngagementForm(
          api: widget.api,
          kind: widget.kind,
          headers: widget.headers,
          record: record,
        ),
      ),
    );
    if (saved == true && mounted && _session == widget.api.sessionRevision) {
      _notice = 'Saved to CRM.';
      _showPage(record == null ? 1 : _page);
    }
  }

  Future<void> _open(
    Json record, {
    required bool editable,
    required bool live,
  }) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(_title(record), style: Theme.of(context).textTheme.titleLarge),
            for (final (key, label) in const [
              ('start_time', 'Start'),
              ('end_time', 'End'),
              ('call_time', 'Call time'),
              ('location', 'Location'),
              ('status', 'Status'),
              ('direction', 'Direction'),
              ('phone_number', 'Phone number'),
              ('duration_seconds', 'Duration (seconds)'),
              ('outcome', 'Outcome'),
              ('description', 'Description'),
              ('notes', 'Notes'),
            ])
              if (record[key] != null && '${record[key]}'.isNotEmpty)
                ListTile(
                  title: Text(label),
                  subtitle: SelectableText(
                    key.endsWith('_time')
                        ? _displayActivityTime(context, '${record[key]}')
                        : '${record[key]}',
                  ),
                ),
            for (final entity in _relatedEntities.keys)
              if (record['${entity}_id'] is int)
                ListTile(
                  title: Text(_relatedLabel(entity)),
                  subtitle: Text('#${record['${entity}_id']}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(context, entity),
                ),
            if (editable)
              FilledButton(
                onPressed: () => Navigator.pop(context, 'edit'),
                child: const Text('Edit'),
              ),
            if (live && widget.canCreateFollowUp)
              OutlinedButton(
                onPressed: () => Navigator.pop(context, 'follow-up'),
                child: const Text('Create follow-up task'),
              ),
          ],
        ),
      ),
    );
    if (!mounted || _session != widget.api.sessionRevision) return;
    if (action == 'edit') {
      await _edit(record);
    } else if (action == 'follow-up') {
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _EngagementFollowUpDialog(
          api: widget.api,
          path:
              '/crm/engagements/${widget.kind.name}/${record['id']}/follow-up',
          headers: widget.headers,
          title: _title(record),
        ),
      );
      if (saved == true && mounted && _session == widget.api.sessionRevision) {
        setState(() => _notice = 'Follow-up task saved.');
      }
    } else if (action != null && _relatedEntities.containsKey(action)) {
      final id = record['${action}_id'];
      final path = '/crm/${_relatedEntities[action]}/$id';
      final detail = loadCrmDetail(
        api: widget.api,
        path: path,
        scope: widget.cacheScope,
        headers: widget.headers,
        offline: !live,
        project: (record) => record,
      );
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _RelatedActivityRecord(
            title: '${_relatedLabel(action)} #$id',
            detail: detail,
          ),
        ),
      );
    }
  }

  String _title(Json row) =>
      '${row['title'] ?? row['phone_number'] ?? row['outcome'] ?? 'Call #${row['id']}'}';

  String _relatedLabel(String entity) =>
      '${entity[0].toUpperCase()}${entity.substring(1)}';

  Widget _activityList(
    List<Json> rows, {
    required bool editable,
    required bool live,
  }) {
    final groupBy = _groupBy;
    final groups = <String, List<Json>>{};
    if (groupBy == null) {
      groups[''] = rows;
    } else {
      for (final row in rows) {
        final value = '${row[groupBy] ?? ''}'.trim();
        (groups[value.isEmpty ? 'Unspecified' : value] ??= []).add(row);
      }
    }
    return ListView(
      children: [
        for (final group in groups.entries) ...[
          if (groupBy != null)
            ListTile(
              title: Text(
                group.key,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              trailing: Text('${group.value.length}'),
            ),
          for (final row in group.value)
            ListTile(
              title: Text(_title(row)),
              subtitle: Text(
                [
                  if (row[widget.kind.dateField] case final String date)
                    _displayActivityTime(context, date),
                  row['status'] ?? row['direction'],
                  row['outcome'],
                ].nonNulls.join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(row, editable: editable, live: live),
            ),
        ],
      ],
    );
  }

  Widget _filters() {
    final meeting = widget.kind == CrmEngagementKind.meetings;
    return ExpansionTile(
      title: const Text('Activity filters'),
      childrenPadding: const EdgeInsets.symmetric(horizontal: 16),
      children: [
        DropdownButtonFormField<String>(
          initialValue: _view,
          decoration: const InputDecoration(labelText: 'When'),
          items: [
            for (final (value, label) in const [
              ('all', 'Any time'),
              ('today', 'Today'),
              ('upcoming', 'Upcoming'),
              ('past', 'Past'),
            ])
              DropdownMenuItem(value: value, child: Text(label)),
          ],
          onChanged: (value) {
            _view = value!;
            _showPage(1);
          },
        ),
        DropdownButtonFormField<String>(
          initialValue: _statusFilter,
          decoration: InputDecoration(
            labelText: meeting ? 'Meeting status' : 'Call direction',
          ),
          items: [
            const DropdownMenuItem(value: 'all', child: Text('All')),
            for (final value
                in meeting
                    ? const ['Scheduled', 'Completed', 'Cancelled']
                    : _callDirections)
              DropdownMenuItem(value: value, child: Text(value)),
          ],
          onChanged: (value) {
            _statusFilter = value!;
            _showPage(1);
          },
        ),
        if (widget.userId != null)
          SwitchListTile(
            title: const Text('Assigned to me'),
            value: _mine,
            onChanged: (value) {
              _mine = value;
              _showPage(1);
            },
          ),
      ],
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.kind.title),
      actions: [
        PopupMenuButton<String>(
          tooltip: 'Group activities',
          icon: const Icon(Icons.view_agenda_outlined),
          initialValue: _groupBy ?? '',
          onSelected: (value) =>
              setState(() => _groupBy = value.isEmpty ? null : value),
          itemBuilder: (_) => [
            const PopupMenuItem(value: '', child: Text('No grouping')),
            if (widget.kind == CrmEngagementKind.meetings)
              const PopupMenuItem(
                value: 'status',
                child: Text('Group by status'),
              )
            else
              const PopupMenuItem(
                value: 'direction',
                child: Text('Group by direction'),
              ),
            const PopupMenuItem(
              value: 'outcome',
              child: Text('Group by outcome'),
            ),
          ],
        ),
        IconButton(
          tooltip: 'Refresh activities',
          onPressed: () => _showPage(_page, reconnect: true),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onSubmitted: (text) => _showPage(1, search: text.trim()),
            decoration: InputDecoration(
              labelText: 'Search ${widget.kind.name}',
              suffixIcon: IconButton(
                tooltip: 'Search',
                onPressed: () => _showPage(1, search: _search.text.trim()),
                icon: const Icon(Icons.search),
              ),
            ),
          ),
        ),
        _filters(),
        Expanded(
          child: FutureBuilder(
            future: _records,
            builder: (context, snapshot) {
              if (_session != widget.api.sessionRevision) {
                return const SizedBox.shrink();
              }
              final refreshing =
                  snapshot.connectionState != ConnectionState.done;
              if (refreshing && _savedWhileRefreshing == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (!refreshing && snapshot.hasError) {
                return Center(child: Text('${snapshot.error}'));
              }
              final result = refreshing
                  ? (record: _savedWhileRefreshing, live: false)
                  : snapshot.requireData;
              final record = result.record;
              final rows = (record?['items'] as List? ?? []).cast<Json>();
              final pages = record?['pages'] as int? ?? 0;
              final canEdit = result.live && _canManage;
              return Column(
                children: [
                  if (_notice != null) Text(_notice!),
                  if (refreshing)
                    const Text('Saved activities · refreshing')
                  else if (record != null && !result.live)
                    const Text('Saved activities · offline'),
                  if (canEdit)
                    FilledButton(
                      onPressed: _edit,
                      child: Text(
                        widget.kind == CrmEngagementKind.meetings
                            ? 'Schedule meeting'
                            : 'Log call',
                      ),
                    ),
                  Expanded(
                    child: rows.isEmpty
                        ? Center(
                            child: Text(
                              record == null
                                  ? 'Connect to load activities.'
                                  : 'No matching activities.',
                            ),
                          )
                        : _activityList(
                            rows,
                            editable: canEdit,
                            live: result.live,
                          ),
                  ),
                  if (_page > 1 || pages > 1)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'Previous activities page',
                          onPressed: _page > 1
                              ? () => _showPage(_page - 1)
                              : null,
                          icon: const Icon(Icons.chevron_left),
                        ),
                        Text('Page $_page'),
                        IconButton(
                          tooltip: 'Next activities page',
                          onPressed: _page < pages
                              ? () => _showPage(_page + 1)
                              : null,
                          icon: const Icon(Icons.chevron_right),
                        ),
                      ],
                    ),
                ],
              );
            },
          ),
        ),
      ],
    ),
  );
}

class _RelatedActivityRecord extends StatelessWidget {
  const _RelatedActivityRecord({required this.title, required this.detail});

  final String title;
  final Future<({Json? record, bool live})> detail;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: FutureBuilder(
      future: detail,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(child: Text('${snapshot.error}'));
        }
        final result = snapshot.requireData;
        final record = result.record;
        if (record == null) {
          return const Center(child: Text('Connect to load this record.'));
        }
        return ListView(
          children: [
            ListTile(
              title: Text(
                '${record['full_name'] ?? record['name'] ?? title}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              subtitle: result.live ? null : const Text('Saved record'),
            ),
            for (final (key, label) in const [
              ('status', 'Status'),
              ('company_name', 'Company'),
              ('job_title', 'Job title'),
              ('email', 'Email'),
              ('phone', 'Phone'),
              ('industry', 'Industry'),
              ('website', 'Website'),
              ('amount', 'Amount'),
              ('currency', 'Currency'),
              ('description', 'Description'),
            ])
              if (record[key] != null && '${record[key]}'.isNotEmpty)
                ListTile(
                  title: Text(label),
                  subtitle: SelectableText('${record[key]}'),
                ),
          ],
        );
      },
    ),
  );
}

class _EngagementForm extends StatefulWidget {
  const _EngagementForm({
    required this.api,
    required this.kind,
    required this.headers,
    this.record,
  });

  final ApiClient api;
  final CrmEngagementKind kind;
  final Map<String, String> headers;
  final Json? record;

  @override
  State<_EngagementForm> createState() => _EngagementFormState();
}

class _EngagementFormState extends State<_EngagementForm> {
  final _form = GlobalKey<FormState>();
  late final _session = widget.api.sessionRevision;
  final _values = <String, String>{};
  late DateTime _start = _date(widget.kind.dateField) ?? DateTime.now();
  late DateTime _end =
      _date('end_time') ?? _start.add(const Duration(hours: 1));
  late String _direction = '${widget.record?['direction'] ?? 'Outbound'}';
  late String _status = '${widget.record?['status'] ?? 'Scheduled'}';
  late final _links = <String, Object?>{
    for (final type in _relatedEntities.keys)
      '${type}_id': widget.record?['${type}Id'] ?? widget.record?['${type}_id'],
  };
  String? _linkedName;
  bool _saving = false;
  String? _error;

  bool get _meeting => widget.kind == CrmEngagementKind.meetings;

  DateTime? _date(String key) {
    final raw = widget.record?[key] as String?;
    if (raw == null) return null;
    return _localActivityTime(raw);
  }

  Future<void> _pickTime(bool end) async {
    final current = end ? _end : _start;
    final value = await _pickEngagementTime(context, current);
    if (!mounted || value == null) return;
    setState(() {
      if (end) {
        _end = value;
      } else {
        _start = value;
      }
    });
  }

  Future<void> _linkRecord() async {
    final selection = await showDialog<Json>(
      context: context,
      builder: (_) =>
          _EngagementLinkDialog(api: widget.api, headers: widget.headers),
    );
    if (!mounted ||
        _session != widget.api.sessionRevision ||
        selection == null) {
      return;
    }
    setState(() {
      for (final key in _links.keys) {
        _links[key] = selection['key'] == key ? selection['id'] : null;
      }
      _linkedName = selection['name'] as String?;
    });
  }

  Future<void> _save() async {
    if (_saving ||
        _session != widget.api.sessionRevision ||
        !_form.currentState!.validate()) {
      return;
    }
    if (_meeting && !_end.isAfter(_start)) {
      setState(() => _error = 'Meeting end must be after its start.');
      return;
    }
    _form.currentState!.save();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final id = widget.record?['id'];
      if (_meeting) {
        final conflicts =
            await widget.api.request(
                  'GET',
                  '/crm/engagements/availability',
                  scopeHeaders: widget.headers,
                  query: {
                    'start': _start.toUtc().toIso8601String(),
                    'end': _end.toUtc().toIso8601String(),
                    'exclude_id': ?id,
                  },
                )
                as Json;
        if (!mounted || _session != widget.api.sessionRevision) return;
        if ((conflicts['total'] as int? ?? 0) > 0) {
          final proceed = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Overlapping meetings'),
              content: Text(
                '${conflicts['total']} existing meetings overlap this time.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Change time'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Save anyway'),
                ),
              ],
            ),
          );
          if (proceed != true ||
              !mounted ||
              _session != widget.api.sessionRevision) {
            return;
          }
        }
      }
      await widget.api.request(
        id == null ? 'POST' : 'PATCH',
        '${widget.kind.endpoint}${id == null ? '' : '/$id'}',
        scopeHeaders: widget.headers,
        data: {
          ..._values,
          ..._links,
          widget.kind.dateField: _start.toUtc().toIso8601String(),
          if (_meeting) ...{
            'end_time': _end.toUtc().toIso8601String(),
            'status': _status,
          } else ...{
            'direction': _direction,
            'duration_seconds': int.parse(_values['duration_seconds']!),
          },
        },
      );
      if (mounted && _session == widget.api.sessionRevision) {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(
    String key,
    String label, {
    String defaultValue = '',
    bool required = false,
  }) => TextFormField(
    initialValue: '${widget.record?[key] ?? defaultValue}',
    decoration: InputDecoration(labelText: label),
    enabled: !_saving,
    keyboardType: key == 'duration_seconds'
        ? TextInputType.number
        : key == 'phone_number'
        ? TextInputType.phone
        : null,
    validator: (value) {
      final text = value?.trim() ?? '';
      if (required && text.isEmpty) return 'Enter $label';
      if (key == 'duration_seconds' && (int.tryParse(text) ?? -1) < 0) {
        return 'Enter a nonnegative duration';
      }
      return null;
    },
    onSaved: (value) => _values[key] = value?.trim() ?? '',
  );

  Widget _time(String label, DateTime date, bool end) => ListTile(
    title: Text(label),
    subtitle: Text(_formatActivityTime(context, date)),
    trailing: const Icon(Icons.edit_calendar_outlined),
    onTap: _saving ? null : () => _pickTime(end),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Scaffold(
      appBar: AppBar(
        title: Text(_meeting ? 'Meeting details' : 'Call details'),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_meeting) ...[
              _field('title', 'Title', required: true),
              _field('location', 'Location'),
              DropdownButtonFormField<String>(
                initialValue: _status,
                decoration: const InputDecoration(labelText: 'Status'),
                items: [
                  for (final status in {
                    'Scheduled',
                    'Completed',
                    'Cancelled',
                    'No-show',
                    _status,
                  })
                    DropdownMenuItem(value: status, child: Text(status)),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _status = value!),
              ),
            ] else ...[
              _field(
                'phone_number_country_code',
                'Country code',
                defaultValue: '+91',
              ),
              _field('phone_number', 'Phone number', required: true),
              _field(
                'duration_seconds',
                'Duration (seconds)',
                defaultValue: '0',
              ),
              DropdownButtonFormField<String>(
                initialValue: _direction,
                decoration: const InputDecoration(labelText: 'Direction'),
                items: [
                  for (final direction in {..._callDirections, _direction})
                    DropdownMenuItem(value: direction, child: Text(direction)),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _direction = value!),
              ),
            ],
            _time(_meeting ? 'Starts' : 'Call time', _start, false),
            if (_meeting) _time('Ends', _end, true),
            ListTile(
              title: const Text('Related record'),
              subtitle: Text(
                _linkedName ??
                    _links.entries
                        .where((entry) => entry.value != null)
                        .map(
                          (entry) =>
                              '${entry.key.split('_').first} #${entry.value}',
                        )
                        .join(', '),
              ),
              onTap: _saving ? null : _linkRecord,
              trailing: const Icon(Icons.link),
            ),
            _field('outcome', 'Outcome'),
            _field(
              _meeting ? 'description' : 'notes',
              _meeting ? 'Description' : 'Notes',
            ),
            if (_error != null) Text(_error!),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save to CRM'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _EngagementLinkDialog extends StatefulWidget {
  const _EngagementLinkDialog({required this.api, required this.headers});

  final ApiClient api;
  final Map<String, String> headers;

  @override
  State<_EngagementLinkDialog> createState() => _EngagementLinkDialogState();
}

class _EngagementLinkDialogState extends State<_EngagementLinkDialog> {
  final _search = TextEditingController();
  late final _session = widget.api.sessionRevision;
  String _type = 'lead';
  late var _choices = _load();

  Future<List<Json>> _load() async {
    final revision = _session;
    final result =
        await widget.api.request(
              'GET',
              '/crm/${_relatedEntities[_type]}',
              query: {'search': _search.text.trim(), 'per_page': 50},
              scopeHeaders: widget.headers,
            )
            as Json;
    if (revision != widget.api.sessionRevision) {
      throw ApiFailure('Your session ended. Sign in again.', 401);
    }
    return (result['items'] as List).cast<Json>();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Link a CRM record'),
    content: SizedBox(
      width: 400,
      height: 360,
      child: Column(
        children: [
          DropdownButtonFormField<String>(
            initialValue: _type,
            decoration: const InputDecoration(labelText: 'Record type'),
            items: [
              for (final type in _relatedEntities.keys)
                DropdownMenuItem(value: type, child: Text(type)),
            ],
            onChanged: (value) => setState(() {
              _type = value!;
              _search.clear();
              _choices = _load();
            }),
          ),
          TextField(
            controller: _search,
            onSubmitted: (_) => setState(() => _choices = _load()),
            decoration: InputDecoration(
              labelText: 'Find related record',
              suffixIcon: IconButton(
                tooltip: 'Search related records',
                onPressed: () => setState(() => _choices = _load()),
                icon: const Icon(Icons.search),
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder(
              future: _choices,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) return Text('${snapshot.error}');
                final rows = snapshot.requireData;
                if (rows.isEmpty) {
                  return const Center(child: Text('No matching records.'));
                }
                return ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final name =
                        '${row['fullName'] ?? row['full_name'] ?? row['name'] ?? row['title'] ?? '#${row['id']}'}';
                    return ListTile(
                      title: Text(name),
                      onTap: () => Navigator.pop(context, {
                        'key': '${_type}_id',
                        'id': row['id'],
                        'name': name,
                      }),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, <String, dynamic>{}),
        child: const Text('Remove link'),
      ),
    ],
  );
}

class _EngagementFollowUpDialog extends StatefulWidget {
  const _EngagementFollowUpDialog({
    required this.api,
    required this.path,
    required this.headers,
    required this.title,
  });

  final ApiClient api;
  final String path;
  final Map<String, String> headers;
  final String title;

  @override
  State<_EngagementFollowUpDialog> createState() =>
      _EngagementFollowUpDialogState();
}

class _EngagementFollowUpDialogState extends State<_EngagementFollowUpDialog> {
  late final _session = widget.api.sessionRevision;
  late String _title = 'Follow up: ${widget.title}'.characters
      .take(220)
      .toString();
  DateTime? _due;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    if (_saving ||
        _due == null ||
        _title.trim().isEmpty ||
        _session != widget.api.sessionRevision) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.request(
        'POST',
        widget.path,
        scopeHeaders: widget.headers,
        data: {'title': _title.trim(), 'due': _due!.toUtc().toIso8601String()},
      );
      if (mounted && _session == widget.api.sessionRevision) {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: const Text('Create a follow-up task'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              initialValue: _title,
              maxLength: 220,
              enabled: !_saving,
              decoration: const InputDecoration(labelText: 'Follow-up title'),
              onChanged: (value) => setState(() => _title = value),
            ),
            TextButton(
              onPressed: _saving
                  ? null
                  : () async {
                      final due = await _pickEngagementTime(
                        context,
                        _due ?? DateTime.now(),
                      );
                      if (mounted && due != null) setState(() => _due = due);
                    },
              child: Text(
                _due == null
                    ? 'Choose due date and time'
                    : '${MaterialLocalizations.of(context).formatMediumDate(_due!)} · ${TimeOfDay.fromDateTime(_due!).format(context)}',
              ),
            ),
            if (_error != null) Text(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving || _due == null || _title.trim().isEmpty
              ? null
              : _save,
          child: Text(_saving ? 'Saving…' : 'Save follow-up'),
        ),
      ],
    ),
  );
}
