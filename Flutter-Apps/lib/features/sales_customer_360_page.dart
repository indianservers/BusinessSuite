import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/customer_follow_up_drafts.dart';
import '../core/models.dart';
import 'crm_contact_page.dart';
import 'crm_customer_page.dart';
import 'crm_deal_page.dart';
import 'crm_follow_ups_page.dart';
import 'pms_project_overview_page.dart';

class SalesCustomer360Page extends StatefulWidget {
  const SalesCustomer360Page({
    super.key,
    required this.api,
    required this.customerId,
    required this.scopeHeaders,
    required this.offline,
    this.cacheScope,
    this.source = 'srm',
  });

  final ApiClient api;
  final int customerId;
  final Map<String, String> scopeHeaders;
  final bool offline;
  final String? cacheScope;
  final String source;

  @override
  State<SalesCustomer360Page> createState() => _SalesCustomer360PageState();
}

typedef _Snapshot = ({Json? record, bool live});

class _SalesCustomer360PageState extends State<SalesCustomer360Page> {
  late bool _offline = widget.offline;
  late Future<_Snapshot> _summary = _loadSummary();
  late final _drafts = widget.cacheScope == null
      ? null
      : CustomerFollowUpDrafts(widget.cacheScope!);
  late Future<List<Json>> _queued = _readDrafts();
  int _refreshCount = 0;
  int _initialTab = 0;

  String get _path => '/record-360/company/${widget.customerId}';
  String? get _branch => widget.scopeHeaders['X-Suite-Branch'];

  Future<List<Json>> _readDrafts() async =>
      await _drafts?.entriesFor(widget.customerId, _branch) ?? [];

  Future<_Snapshot> _loadSummary() => loadCrmDetail(
    api: widget.api,
    scope: widget.cacheScope,
    path: _path,
    headers: widget.scopeHeaders,
    offline: _offline,
    query: {'source': widget.source},
    cacheKey: widget.source == 'srm' || widget.cacheScope == null
        ? null
        : '${widget.cacheScope}:$_path:${_branch ?? ''}:${widget.source}',
    project: (record) => {
      for (final key in [
        'name',
        'status',
        'fields',
        'projects',
        'relations',
        'can_schedule_follow_up',
      ])
        key: record[key],
    },
  );

  Future<_Snapshot> _syncAndLoad() async {
    final revision = widget.api.sessionRevision;
    try {
      await _drafts?.sync(
        widget.api,
        customer: widget.customerId,
        branch: _branch,
      );
    } catch (_) {
      // A local draft storage failure must not hide the customer record.
    }
    if (!mounted || revision != widget.api.sessionRevision) {
      return (record: null, live: false);
    }
    setState(() {
      _queued = _readDrafts();
    });
    return _loadSummary();
  }

  void _refresh({int tab = 0}) => setState(() {
    _offline = false;
    _summary = _syncAndLoad();
    _initialTab = tab;
    _refreshCount++;
  });

  Future<void> _schedule(Json record, {required bool offline}) async {
    final revision = widget.api.sessionRevision;
    final saved = await showCreateFollowUp(
      context,
      api: widget.api,
      headers: widget.scopeHeaders,
      customer: {'id': widget.customerId, 'name': record['name']},
      saveDraft: offline
          ? (payload) => _drafts!.enqueue(payload, branch: _branch)
          : null,
    );
    if (!mounted || saved != true || revision != widget.api.sessionRevision) {
      return;
    }
    if (offline) {
      setState(() {
        _queued = _readDrafts();
      });
    } else {
      _refresh(tab: 1);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          offline ? 'Follow-up saved for sync.' : 'Follow-up scheduled.',
        ),
      ),
    );
  }

  Future<void> _showDrafts(List<Json> drafts) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Saved follow-ups')),
            for (final draft in drafts)
              ListTile(
                title: Text('${(draft['payload'] as Json)['title']}'),
                subtitle: Text('${draft['error'] ?? 'Awaiting sync'}'),
                trailing: draft['error'] == null
                    ? null
                    : TextButton(
                        onPressed: () async {
                          await _drafts!.discardRejected(
                            draft['operation'] as String,
                          );
                          if (sheet.mounted) Navigator.pop(sheet);
                          if (mounted) {
                            setState(() {
                              _queued = _readDrafts();
                            });
                          }
                        },
                        child: const Text('Discard'),
                      ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.sales,
      title: const Text('Customer 360'),
      actions: [
        IconButton(
          tooltip: 'Refresh customer',
          onPressed: _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<_Snapshot>(
      future: _summary,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) return Center(child: SuiteNotice('${snapshot.error}',icon:Icons.info_outline));
        final result = snapshot.requireData;
        final record = result.record;
        if (record == null) {
          return const Center(
            child: SuiteNotice('Open Customer 360 online to save it on this device.', icon: Icons.cloud_download_outlined),
          );
        }
        return DefaultTabController(
          key: ValueKey(_refreshCount),
          length: 3,
          initialIndex: _initialTab,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                title: Text('${record['name'] ?? 'Customer'}'),
                subtitle: Text(
                  [
                    if (!result.live) 'Saved customer',
                    if (record['status'] case final String status) status,
                  ].join(' · '),
                ),
              ),
              FutureBuilder<List<Json>>(
                future: _queued,
                builder: (context, snapshot) {
                  final drafts = snapshot.data ?? [];
                  if (drafts.isEmpty) return const SizedBox.shrink();
                  return ListTile(
                    title: Text('Saved follow-ups (${drafts.length})'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _showDrafts(drafts),
                  );
                },
              ),
              if ((result.live || _drafts != null) &&
                  record['can_schedule_follow_up'] == true)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: OutlinedButton(
                    onPressed: () => _schedule(record, offline: !result.live),
                    child: Text(
                      result.live
                          ? 'Schedule follow-up'
                          : 'Draft follow-up offline',
                    ),
                  ),
                ),
              const TabBar(
                tabs: [
                  Tab(text: 'Summary'),
                  Tab(text: 'Focus'),
                  Tab(text: 'History'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _overview(record, offline: !result.live),
                    _CustomerFeed(
                      customer: widget,
                      path: '$_path/work',
                      offline: !result.live,
                    ),
                    _CustomerFeed(
                      customer: widget,
                      path: '$_path/events',
                      offline: !result.live,
                      history: true,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );

  Widget _overview(Json record, {required bool offline}) => ListView(
    children: [
      for (final field in (record['fields'] as Json? ?? {}).entries)
        if (field.value != null && '${field.value}'.isNotEmpty)
          ListTile(
            title: Text(field.key.replaceAll('_', ' ')),
            subtitle: Text('${field.value}'),
          ),
      ListTile(
        title: const Text('Customer details'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => CrmCustomerPage(
              api: widget.api,
              summary: {'id': widget.customerId, 'name': record['name']},
              offline: offline,
              cacheScope: widget.cacheScope,
              scopeHeaders: widget.scopeHeaders,
              salesContext: true,
            ),
          ),
        ),
      ),
      for (final project
          in (record['projects'] as List? ?? []).whereType<Json>())
        if (project['id'] case final int id)
          ListTile(
            title: Text('${project['name'] ?? 'Project'}'),
            subtitle: Text('Project · ${project['status'] ?? ''}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => PmsProjectOverviewPage(
                  api: widget.api,
                  projectId: id,
                  cacheScope: widget.cacheScope,
                  scopeHeaders: widget.scopeHeaders,
                  offline: offline,
                ),
              ),
            ),
          ),
      for (final relation
          in (record['relations'] as List? ?? []).whereType<Json>())
        _relationTile(relation, offline: offline),
    ],
  );

  Widget _relationTile(Json relation, {required bool offline}) {
    final name = '${relation['name'] ?? 'Related record'}';
    final summary = {'id': relation['id'], 'name': name, 'full_name': name};
    final page = relation['id'] is! int
        ? null
        : switch (relation['kind']) {
            'contact' => CrmContactPage(
              api: widget.api,
              summary: summary,
              offline: offline,
              scopeHeaders: widget.scopeHeaders,
              cacheScope: widget.cacheScope,
            ),
            'deal' => CrmDealPage(
              api: widget.api,
              summary: summary,
              offline: offline,
              scopeHeaders: widget.scopeHeaders,
              cacheScope: widget.cacheScope,
            ),
            _ => null,
          };
    return ListTile(
      title: Text(name),
      subtitle: Text('${relation['kind'] ?? ''}'),
      trailing: page == null ? null : const Icon(Icons.chevron_right),
      onTap: page == null
          ? null
          : () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => page)),
    );
  }
}

class _CustomerFeed extends StatefulWidget {
  const _CustomerFeed({
    required this.customer,
    required this.path,
    required this.offline,
    this.history = false,
  });

  final SalesCustomer360Page customer;
  final String path;
  final bool offline, history;

  @override
  State<_CustomerFeed> createState() => _CustomerFeedState();
}

class _CustomerFeedState extends State<_CustomerFeed> {
  final _cursors = <String?>[null];
  String _filter = 'all';
  late Future<_Snapshot> _page = _load();

  Future<_Snapshot> _load() {
    final customer = widget.customer;
    final branch = customer.scopeHeaders['X-Suite-Branch'] ?? '';
    final cursor = _cursors.last;
    return loadCrmDetail(
      api: customer.api,
      scope: customer.cacheScope,
      path: widget.path,
      headers: customer.scopeHeaders,
      offline: widget.offline,
      cacheKey: customer.cacheScope == null
          ? null
          : '${customer.cacheScope}:${widget.path}:$branch:${customer.source}:$_filter:${Uri.encodeComponent(cursor ?? '')}',
      query: {
        'source': customer.source,
        'cursor_mode': true,
        if (cursor != null) 'cursor': cursor,
        if (widget.history) 'event_type': _filter,
      },
      project: (data) => {
        'next_cursor': data['next_cursor'],
        'sections': data['sections'],
        'items': [
          for (final item in (data['items'] as List? ?? []).whereType<Json>())
            {
              for (final key in [
                'title',
                'source',
                'source_id',
                'status',
                'due_at',
                'occurred_at',
                'actor_name',
                'body',
              ])
                key: item[key],
            },
        ],
      },
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_Snapshot>(
    future: _page,
    builder: (context, snapshot) {
      final loading = snapshot.connectionState != ConnectionState.done;
      final record = loading || snapshot.hasError
          ? null
          : snapshot.requireData.record;
      final items = (record?['items'] as List? ?? []).whereType<Json>();
      final next = record?['next_cursor'] as String?;
      return ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (widget.history)
            DropdownButtonFormField<String>(
              borderRadius: menuCorners,
              menuMaxHeight: 360,
              icon: const MenuChevron(),
              isExpanded: true,
              initialValue: _filter,
              decoration: const InputDecoration(
                labelText: 'History event type',
              ),
              items: [
                for (final type in [
                  'all',
                  'activity',
                  'note',
                  'file',
                  'history',
                  'followup',
                  'commercial',
                  'email',
                  'whatsapp',
                  'call',
                  'meeting',
                ])
                  DropdownMenuItem(
                    value: type,
                    child: Text(type == 'all' ? 'All events' : type),
                  ),
              ],
              onChanged: loading
                  ? null
                  : (value) => setState(() {
                      _filter = value!;
                      _cursors
                        ..clear()
                        ..add(null);
                      _page = _load();
                    }),
            ),
          if (loading)
            const LinearProgressIndicator()
          else if (snapshot.hasError)
            ListTile(
              title: Text('${snapshot.error}'),
              trailing: TextButton(
                onPressed: () => setState(() => _page = _load()),
                child: const Text('Retry'),
              ),
            )
          else if (record == null)
            const SuiteNotice('No saved page. Reconnect to load it.', icon: Icons.cloud_off_outlined, hint: 'Connect and refresh to load the latest data.')
          else ...[
            if (!snapshot.requireData.live)
              const ListTile(title: Text('Saved page')),
            if (items.isEmpty)
              ListTile(
                title: Text(
                  widget.history ? 'No recorded history' : 'No linked work',
                ),
              ),
            for (final item in items)
              _entry(item, offline: !snapshot.requireData.live),
            if ((record['sections'] as Json? ?? {}).values.contains(
              'restricted',
            ))
              const ListTile(
                title: Text('Some sources are restricted by your permissions.'),
              ),
          ],
          if (_cursors.length > 1 || next != null)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: loading || _cursors.length == 1
                      ? null
                      : () => setState(() {
                          _cursors.removeLast();
                          _page = _load();
                        }),
                  child: const Text('Previous'),
                ),
                Text('Page ${_cursors.length}'),
                TextButton(
                  onPressed: loading || next == null
                      ? null
                      : () => setState(() {
                          _cursors.add(next);
                          _page = _load();
                        }),
                  child: const Text('Next'),
                ),
              ],
            ),
        ],
      );
    },
  );

  Widget _entry(Json item, {required bool offline}) {
    final title = Text('${item['title'] ?? ''}');
    final summary = Text(
      [
        if (item['source'] case final String source)
          source.replaceAll('_', ' '),
        for (final key in ['status', 'due_at', 'occurred_at', 'actor_name'])
          if (item[key] case final String value when value.isNotEmpty) value,
      ].join(' · '),
    );
    final body = item['body'];
    if (widget.history &&
        body is String &&
        body.isNotEmpty &&
        !body.startsWith('<!--suite-richtext:v1-->')) {
      return ExpansionTile(
        title: title,
        subtitle: summary,
        children: [ListTile(title: SelectableText(body))],
      );
    }
    if (item['source_id'] case final int id
        when item['source'] == 'service_followup') {
      return ListTile(
        title: title,
        subtitle: summary,
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showFollowUpDetail(
          context,
          api: widget.customer.api,
          headers: widget.customer.scopeHeaders,
          summary: {...item, 'id': id},
          cacheScope: widget.customer.cacheScope,
          offline: offline,
        ),
      );
    }
    return ListTile(title: title, subtitle: summary);
  }
}
