import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';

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
  });

  final ApiClient api;
  final CrmEngagementKind kind;
  final String? cacheScope;
  final Map<String, String> headers;
  final bool offline;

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
  bool _canManage = false;
  String? _notice;

  Future<({Json? record, bool live})> _load() async {
    final revision = _session;
    final kind = widget.kind;
    final page = _page;
    final search = _query;
    final result = await loadCrmDetail(
      api: widget.api,
      path: kind.endpoint,
      scope: widget.cacheScope,
      cacheKey: widget.cacheScope == null
          ? null
          : '${widget.cacheScope}:${kind.endpoint}:${widget.headers['X-Suite-Branch'] ?? ''}:$page:${Uri.encodeComponent(search)}',
      headers: widget.headers,
      offline: _offline,
      query: {
        'page': page,
        'per_page': 25,
        'search': search,
        'sort_by': kind.dateField,
        'sort_order': 'desc',
      },
      project: (record) => record,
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
        if (mounted && revision == widget.api.sessionRevision) {
          _canManage = (permissions[kind.name] as Json?)?['manage'] == true;
        }
      } catch (_) {
        _canManage = false;
      }
    }
    return result;
  }

  void _showPage(int page, {bool reconnect = false, String? search}) {
    setState(() {
      _page = page;
      _query = search ?? _query;
      _canManage = false;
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

  Future<void> _open(Json record, {required bool editable}) async {
    final edit = await showModalBottomSheet<bool>(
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
                  subtitle: SelectableText('${record[key]}'),
                ),
            if (editable)
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Edit'),
              ),
          ],
        ),
      ),
    );
    if (edit == true && mounted && _session == widget.api.sessionRevision) {
      await _edit(record);
    }
  }

  String _title(Json row) =>
      '${row['title'] ?? row['phone_number'] ?? row['outcome'] ?? 'Call #${row['id']}'}';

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
        Expanded(
          child: FutureBuilder(
            future: _records,
            builder: (context, snapshot) {
              if (_session != widget.api.sessionRevision) {
                return const SizedBox.shrink();
              }
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('${snapshot.error}'));
              }
              final result = snapshot.requireData;
              final record = result.record;
              final rows = (record?['items'] as List? ?? []).cast<Json>();
              final pages = record?['pages'] as int? ?? 0;
              final canEdit = result.live && _canManage;
              return Column(
                children: [
                  if (_notice != null) Text(_notice!),
                  if (record != null && !result.live)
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
                        : ListView.builder(
                            itemCount: rows.length,
                            itemBuilder: (context, index) {
                              final row = rows[index];
                              return ListTile(
                                title: Text(_title(row)),
                                subtitle: Text(
                                  [
                                    row[widget.kind.dateField],
                                    row['status'] ?? row['direction'],
                                  ].nonNulls.join(' · '),
                                ),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => _open(row, editable: canEdit),
                              );
                            },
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
  bool _saving = false;
  String? _error;

  bool get _meeting => widget.kind == CrmEngagementKind.meetings;

  DateTime? _date(String key) {
    final raw = widget.record?[key] as String?;
    if (raw == null) return null;
    final zoned = RegExp(r'[Zz]$|[+-]\d\d:\d\d$').hasMatch(raw);
    return DateTime.tryParse(zoned ? raw : '${raw}Z')?.toLocal();
  }

  Future<void> _pickTime(bool end) async {
    final current = end ? _end : _start;
    final day = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
    );
    if (!mounted || day == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (!mounted || time == null) return;
    final value = DateTime(
      day.year,
      day.month,
      day.day,
      time.hour,
      time.minute,
    );
    setState(() {
      if (end) {
        _end = value;
      } else {
        _start = value;
      }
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
    subtitle: Text(
      '${MaterialLocalizations.of(context).formatMediumDate(date)} · ${TimeOfDay.fromDateTime(date).format(context)}',
    ),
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
                  for (final direction in {'Outbound', 'Inbound', _direction})
                    DropdownMenuItem(value: direction, child: Text(direction)),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _direction = value!),
              ),
            ],
            _time(_meeting ? 'Starts' : 'Call time', _start, false),
            if (_meeting) _time('Ends', _end, true),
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
