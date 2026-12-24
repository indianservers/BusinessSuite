import 'dart:convert';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/crm_ticket_drafts.dart';
import '../core/models.dart';
import '../core/suite_read_cache.dart';
import 'crm_record_picker.dart';

const _endpoint = CrmTicketDrafts.endpoint;
const _statuses = ['Open', 'In Progress', 'Resolved', 'Closed'];
const _priorities = ['Low', 'Normal', 'Medium', 'High', 'Urgent'];

String? _formatDueDate(BuildContext context, Object? value) {
  final date = DateTime.tryParse('${value ?? ''}');
  if (date == null) return null;
  return MaterialLocalizations.of(context).formatMediumDate(date);
}

class CrmTicketsPage extends StatefulWidget {
  const CrmTicketsPage({
    super.key,
    required this.api,
    required this.headers,
    required this.cacheScope,
    required this.offline,
    this.canCreate = false,
    this.canEdit = false,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final String? cacheScope;
  final bool offline;
  final bool canCreate;
  final bool canEdit;

  @override
  State<CrmTicketsPage> createState() => _CrmTicketsPageState();
}

class _CrmTicketsPageState extends State<CrmTicketsPage> {
  late final _session = widget.api.sessionRevision;
  late bool _offline = widget.offline;
  late var _tickets = _load();
  late final _drafts = widget.cacheScope == null
      ? null
      : CrmTicketDrafts(widget.cacheScope!);
  String? get _branch => widget.headers['X-Suite-Branch'];
  late var _pending = _drafts?.entries(_branch);
  bool _syncing = false;
  int _page = 1;
  final _searchInput = TextEditingController();
  String _search = '';
  String _status = '';
  int _loadGeneration = 0;
  Json? _savedWhileRefreshing;

  Future<({Json? record, bool live})> _load() async {
    final generation = ++_loadGeneration;
    final session = _session;
    final query = <String, dynamic>{
      'page': _page,
      'per_page': 25,
      'search': _search,
      if (_status.isNotEmpty) 'status': _status,
    };
    final scope = widget.cacheScope;
    final branch = widget.headers['X-Suite-Branch'] ?? '';
    final prefix = scope == null ? null : '$scope:$_endpoint:$branch:';
    final result = await loadCrmDetail(
      api: widget.api,
      path: _endpoint,
      scope: scope,
      headers: widget.headers,
      offline: _offline,
      query: query,
      project: (row) => row,
      shouldCache: () => _loadGeneration == generation,
      onCached: (record) {
        if (mounted &&
            _loadGeneration == generation &&
            widget.api.sessionRevision == session) {
          setState(() => _savedWhileRefreshing = record);
        }
      },
      cacheKey: prefix == null
          ? null
          : '$prefix${Uri.encodeComponent(jsonEncode(query))}',
      clearDeniedSnapshots: prefix == null
          ? null
          : () => clearCrmDetailSnapshots(prefix),
    );
    final searching = query['search'] != '' || query.containsKey('status');
    if (result.live ||
        prefix == null ||
        (result.record != null && !searching)) {
      return result;
    }
    try {
      final record = await SuiteReadCache.searchSavedTickets(
        prefix,
        search: query['search'] as String,
        status: query['status'] as String?,
        page: query['page'] as int,
        pageSize: query['per_page'] as int,
      );
      if (record != null && widget.api.sessionRevision == session) {
        return (record: record, live: false);
      }
    } catch (_) {
      // The exact ticket list remains usable if the wider cache cannot be read.
    }
    return result;
  }

  void _reload(int page) => setState(() {
    _page = page;
    _savedWhileRefreshing = null;
    _tickets = _load();
    _pending = _drafts?.entries(_branch);
  });

  void _submitSearch(String value) {
    _search = value.trim();
    _reload(1);
  }

  @override
  void dispose() {
    _searchInput.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      if (widget.canCreate || widget.canEdit) {
        await _drafts?.sync(
          widget.api,
          branch: _branch,
          allowCreates: widget.canCreate,
          allowEdits: widget.canEdit,
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted && _session == widget.api.sessionRevision) {
        _syncing = false;
        _offline = false;
        _reload(_page);
      }
    }
  }

  Future<void> _open({Json? ticket, required bool live}) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _TicketDetails(
          api: widget.api,
          headers: widget.headers,
          cacheScope: widget.cacheScope,
          ticket: ticket,
          offline: !live,
          canEdit: ticket == null ? widget.canCreate : widget.canEdit,
          drafts: _drafts,
        ),
      ),
    );
    if (saved == true && mounted && _session == widget.api.sessionRevision) {
      _reload(ticket == null ? 1 : _page);
    }
  }

  Future<void> _reviewPending(List<Json> entries) async {
    final entry = await showModalBottomSheet<Json>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          children: [
            for (final entry in entries)
              ListTile(
                title: Text('${entry['ticket']['subject']}'),
                subtitle: Text('${entry['error'] ?? 'Waiting to sync'}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pop(context, entry),
              ),
          ],
        ),
      ),
    );
    if (!mounted || entry == null || _session != widget.api.sessionRevision) {
      return;
    }
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _TicketDetails(
          api: widget.api,
          headers: widget.headers,
          cacheScope: widget.cacheScope,
          ticket: null,
          pending: entry,
          offline: _offline,
          canEdit: widget.canCreate && CrmTicketDrafts.canCorrect(entry),
          drafts: _drafts,
        ),
      ),
    );
    if (saved == true && mounted && _session == widget.api.sessionRevision) {
      _reload(_page);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(
      SuiteArea.crm,
      title: const Text('Support Tickets'),
      actions: [
        IconButton(
          tooltip: 'Refresh tickets',
          icon: const Icon(Icons.refresh),
          onPressed: _syncing ? null : _refresh,
        ),
      ],
    ),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            spacing: 12,
            children: [
              TextField(
                controller: _searchInput,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: 'Search tickets',
                  suffixIcon: IconButton(
                    tooltip: 'Submit ticket search',
                    onPressed: () {
                      FocusScope.of(context).unfocus();
                      _submitSearch(_searchInput.text);
                    },
                    icon: const Icon(Icons.search),
                  ),
                ),
                onSubmitted: _submitSearch,
              ),
              DropdownButtonFormField<String>(
                borderRadius: menuCorners,
                menuMaxHeight: 360,
                icon: const MenuChevron(),
                isExpanded: true,
                initialValue: _status,
                decoration: const InputDecoration(labelText: 'Status filter'),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('All statuses'),
                  ),
                  for (final status in _statuses)
                    DropdownMenuItem(value: status, child: Text(status)),
                ],
                onChanged: (status) {
                  _status = status!;
                  _reload(1);
                },
              ),
            ],
          ),
        ),
        FutureBuilder(
          future: _pending,
          builder: (context, snapshot) {
            final entries = snapshot.data ?? const <Json>[];
            if (entries.isEmpty || _session != widget.api.sessionRevision) {
              return const SizedBox.shrink();
            }
            final failed = entries
                .where((entry) => entry['error'] != null)
                .length;
            return ListTile(
              title: Text(
                entries.length == 1
                    ? '1 pending ticket'
                    : '${entries.length} pending tickets',
              ),
              onTap: () => _reviewPending(entries),
              subtitle: failed == 0
                  ? null
                  : Text(
                      '${entries.firstWhere((entry) => entry['error'] != null)['error']}',
                    ),
              trailing: SizedBox(
                width: 120,
                child: TextButton(
                  onPressed: _syncing || !(widget.canCreate || widget.canEdit)
                      ? null
                      : _refresh,
                  child: Text(_syncing ? 'Syncing…' : 'Sync tickets'),
                ),
              ),
            );
          },
        ),
        Expanded(
          child: FutureBuilder(
            future: _tickets,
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
                return Center(
                  child: SuiteNotice(
                    '${snapshot.error}',
                    icon: Icons.info_outline,
                  ),
                );
              }
              final result = refreshing
                  ? (record: _savedWhileRefreshing, live: false)
                  : snapshot.requireData;
              final rows = (result.record?['items'] as List? ?? [])
                  .cast<Json>();
              final pages = result.record?['pages'] as int? ?? 1;
              return Column(
                children: [
                  if (!refreshing &&
                      widget.canCreate &&
                      (result.live || _drafts != null))
                    FilledButton(
                      onPressed: () => _open(live: result.live),
                      child: Text(
                        result.live ? 'Create ticket' : 'Create ticket offline',
                      ),
                    ),
                  if (refreshing)
                    const Text('Saved tickets · refreshing')
                  else if (!result.live && result.record != null)
                    const Text('Saved tickets · offline'),
                  Expanded(
                    child: rows.isEmpty
                        ? Center(
                            child: SuiteNotice(
                              result.record == null
                                  ? 'Connect to load tickets.'
                                  : 'No matching tickets.',
                              icon: Icons.filter_alt_outlined,
                            ),
                          )
                        : ListView.builder(
                            itemCount: rows.length,
                            itemBuilder: (context, index) {
                              final row = rows[index];
                              return ListTile(
                                title: Text('${row['subject']}'),
                                subtitle: Text(
                                  [
                                    row['ticket_number'],
                                    row['priority'],
                                    row['status'],
                                    if (_formatDueDate(context, row['due_date'])
                                        case final String due)
                                      'Due $due',
                                  ].nonNulls.join(' · '),
                                ),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () =>
                                    _open(ticket: row, live: result.live),
                              );
                            },
                          ),
                  ),
                  if (_page > 1 || pages > 1)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'Previous tickets',
                          onPressed: _page > 1
                              ? () => _reload(_page - 1)
                              : null,
                          icon: const Icon(Icons.chevron_left),
                        ),
                        Text('Page $_page'),
                        IconButton(
                          tooltip: 'Next tickets',
                          onPressed: _page < pages
                              ? () => _reload(_page + 1)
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

class _TicketDetails extends StatefulWidget {
  const _TicketDetails({
    required this.api,
    required this.headers,
    required this.cacheScope,
    required this.ticket,
    required this.offline,
    required this.canEdit,
    required this.drafts,
    this.pending,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final String? cacheScope;
  final Json? ticket;
  final bool offline;
  final bool canEdit;
  final CrmTicketDrafts? drafts;
  final Json? pending;

  @override
  State<_TicketDetails> createState() => _TicketDetailsState();
}

class _TicketDetailsState extends State<_TicketDetails> {
  late final _session = widget.api.sessionRevision;
  late final _number =
      widget.pending?['ticket']['ticket_number'] as String? ??
      'TCK-${const Uuid().v4()}';
  late final _detail = _load();
  final _form = GlobalKey<FormState>();
  final _values = <String, dynamic>{};
  final _relatedNames = <String, String>{};
  bool _saving = false;
  String? _error;
  Object? get _id => widget.ticket?['id'];
  String get _path => _id == null ? _endpoint : '$_endpoint/$_id';

  Future<void> _pickRelated(
    String entity,
    String endpoint,
    bool offline,
  ) async {
    final selection = await showDialog<Json>(
      context: context,
      builder: (_) => CrmRecordPicker(
        api: widget.api,
        headers: widget.headers,
        entities: {entity: endpoint},
        cacheScope: widget.cacheScope,
        offline: offline,
      ),
    );
    if (!mounted ||
        selection == null ||
        _session != widget.api.sessionRevision) {
      return;
    }
    setState(() {
      _values['${entity}_id'] = selection['id'];
      final name = selection['name'] as String?;
      if (name == null) {
        _relatedNames.remove(entity);
      } else {
        _relatedNames[entity] = name;
      }
    });
  }

  Widget _relatedTile(
    Json row,
    String entity,
    String label,
    String endpoint,
    bool editable,
    bool offline,
  ) {
    final field = '${entity}_id';
    final edited = _values.containsKey(field);
    final id = edited ? _values[field] : row[field];
    final name = edited ? _relatedNames[entity] : row['${entity}_name'];
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text(id == null ? 'None linked' : '${name ?? '#$id'}'),
      trailing: editable && (widget.pending != null || offline) && id != null
          ? IconButton(
              tooltip: 'Clear $label',
              onPressed: () => setState(() => _values[field] = null),
              icon: const Icon(Icons.clear),
            )
          : editable
          ? const Icon(Icons.link)
          : null,
      onTap: editable ? () => _pickRelated(entity, endpoint, offline) : null,
    );
  }

  Future<void> _pickDueDate(Object? current) async {
    final date = DateTime.tryParse('${current ?? ''}') ?? DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: DateTime(date.year, date.month, date.day),
      firstDate: DateTime(date.year < 1900 ? date.year : 1900),
      lastDate: DateTime(date.year > 2200 ? date.year : 2200, 12, 31),
    );
    if (!mounted ||
        selected == null ||
        _session != widget.api.sessionRevision) {
      return;
    }
    setState(() {
      _values['due_date'] = DateTime.utc(
        selected.year,
        selected.month,
        selected.day,
      ).toIso8601String();
    });
  }

  Future<({Json? record, bool live})> _load() async {
    if (widget.pending case final Json pending) {
      return (record: pending['ticket'] as Json, live: true);
    }
    if (_id == null) return (record: const <String, dynamic>{}, live: true);
    return loadCrmDetail(
      api: widget.api,
      path: _path,
      scope: widget.cacheScope,
      headers: widget.headers,
      offline: widget.offline,
      project: (row) => row,
    );
  }

  Future<void> _save({Json? offlineRow}) async {
    if (_saving ||
        _session != widget.api.sessionRevision ||
        !_form.currentState!.validate()) {
      return;
    }
    _form.currentState!.save();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final data = {
        ...?widget.pending?['ticket'] as Json?,
        if (_id == null) 'ticket_number': _number,
        ..._values,
      };
      if (offlineRow != null) {
        final changes = <String, dynamic>{
          for (final entry in _values.entries)
            if (offlineRow[entry.key] != entry.value) entry.key: entry.value,
        };
        if (changes.isNotEmpty) {
          await widget.drafts!.saveEdit(
            widget.api,
            offlineRow,
            changes,
            widget.headers,
          );
        }
      } else if (widget.pending != null) {
        await widget.drafts!.correct(
          widget.api,
          data,
          widget.headers['X-Suite-Branch'],
        );
      } else if (_id == null && widget.offline && widget.drafts != null) {
        await widget.drafts!.save(data, widget.headers);
      } else {
        try {
          await widget.api.request(
            _id == null ? 'POST' : 'PATCH',
            _path,
            scopeHeaders: widget.headers,
            data: data,
          );
        } on ApiFailure catch (error) {
          if (_id != null ||
              widget.drafts == null ||
              !error.connectionFailure ||
              _session != widget.api.sessionRevision) {
            rethrow;
          }
          await widget.drafts!.save(data, widget.headers);
        }
      }
      if (mounted && _session == widget.api.sessionRevision) {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _discardConflictedEdit(int id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard the pending ticket changes?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        _session != widget.api.sessionRevision) {
      return;
    }
    try {
      await widget.drafts!.discardConflictedEdit(
        widget.api,
        id,
        widget.headers['X-Suite-Branch'],
      );
      if (mounted && _session == widget.api.sessionRevision) {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Scaffold(
      appBar: workspaceBar(
        SuiteArea.crm,
        title: Text(
          widget.pending != null
              ? 'Pending ticket'
              : _id == null
              ? 'Create ticket'
              : 'Ticket details',
        ),
      ),
      body: FutureBuilder(
        future: _detail,
        builder: (context, snapshot) {
          if (_session != widget.api.sessionRevision) {
            return const SizedBox.shrink();
          }
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: SuiteNotice('${snapshot.error}', icon: Icons.info_outline),
            );
          }
          final result = snapshot.requireData;
          final row = result.record ?? widget.ticket ?? const {};
          final canQueueEdit =
              !result.live &&
              widget.canEdit &&
              widget.drafts != null &&
              row['id'] is int &&
              (row['updated_at'] ?? row['created_at']) is String;
          final canEdit = widget.canEdit && (result.live || canQueueEdit);
          final offlineLookup = widget.offline || !result.live;
          final due = _values.containsKey('due_date')
              ? _values['due_date']
              : row['due_date'];
          return Form(
            key: _form,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_id != null || widget.pending != null)
                    Text('${row['ticket_number'] ?? ''}'),
                  if (widget.pending?['error'] case final String error)
                    Text(error),
                  for (final (key, label, limit) in const [
                    ('subject', 'Subject', 220),
                    ('description', 'Description', null),
                    ('category', 'Category', 100),
                    ('source', 'Source', 40),
                  ])
                    TextFormField(
                      initialValue:
                          '${row[key] ?? (key == 'source' && _id == null ? 'Manual' : '')}',
                      decoration: InputDecoration(labelText: label),
                      maxLength: canEdit ? limit : null,
                      maxLines: key == 'description' ? 4 : 1,
                      readOnly: !canEdit || _saving,
                      validator: (value) =>
                          key == 'subject' && value!.trim().isEmpty
                          ? 'Enter a subject'
                          : null,
                      onSaved: (value) {
                        final text = value!.trim();
                        if (!canQueueEdit ||
                            '${row[key] ?? ''}'.trim() != text) {
                          _values[key] = text;
                        }
                      },
                    ),
                  for (final (key, label, choices, fallback) in const [
                    ('priority', 'Priority', _priorities, 'Medium'),
                    ('status', 'Status', _statuses, 'Open'),
                  ])
                    DropdownButtonFormField<String>(
                      borderRadius: menuCorners,
                      menuMaxHeight: 360,
                      icon: const MenuChevron(),
                      isExpanded: true,
                      initialValue: '${row[key] ?? fallback}',
                      decoration: InputDecoration(labelText: label),
                      items: [
                        for (final choice in {
                          ...choices,
                          '${row[key] ?? fallback}',
                        })
                          DropdownMenuItem(value: choice, child: Text(choice)),
                      ],
                      onChanged: canEdit && !_saving ? (_) {} : null,
                      onSaved: (value) {
                        if (!canQueueEdit || (row[key] ?? fallback) != value) {
                          _values[key] = value;
                        }
                      },
                    ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Next follow-up'),
                    subtitle: Text(
                      _formatDueDate(context, due) ?? 'No date set',
                    ),
                    onTap: canEdit && !_saving ? () => _pickDueDate(due) : null,
                    trailing: canEdit && due != null
                        ? IconButton(
                            tooltip: 'Clear follow-up date',
                            onPressed: _saving
                                ? null
                                : () => setState(
                                    () => _values['due_date'] = null,
                                  ),
                            icon: const Icon(Icons.clear),
                          )
                        : const Icon(Icons.event_outlined),
                  ),
                  _relatedTile(
                    row,
                    'contact',
                    'Contact',
                    'contacts',
                    canEdit && !_saving,
                    offlineLookup,
                  ),
                  _relatedTile(
                    row,
                    'company',
                    'Company',
                    'companies',
                    canEdit && !_saving,
                    offlineLookup,
                  ),
                  if (_error != null) Text(_error!),
                  if (canEdit)
                    FilledButton(
                      onPressed: _saving
                          ? null
                          : () => _save(offlineRow: canQueueEdit ? row : null),
                      child: Text(
                        _saving
                            ? 'Saving…'
                            : canQueueEdit
                            ? 'Save changes offline'
                            : 'Save ticket',
                      ),
                    ),
                  if (widget.pending?['error_status'] == 409 &&
                      widget.pending?['record_id'] is int)
                    OutlinedButton(
                      onPressed: () => _discardConflictedEdit(
                        widget.pending!['record_id'] as int,
                      ),
                      child: const Text('Discard pending changes'),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}
