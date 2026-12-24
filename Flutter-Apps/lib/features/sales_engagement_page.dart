import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';
import 'crm_customer_page.dart';
import 'pms_project_overview_page.dart';
import 'sales_billing_plan_page.dart';
import 'sales_order_page.dart';

class SalesEngagementPage extends StatefulWidget {
  const SalesEngagementPage({
    super.key,
    required this.api,
    required this.summary,
    required this.scopeHeaders,
    required this.cacheScope,
    required this.offline,
    this.canEdit = false,
    this.canApproveInvoices = false,
    this.canCreateInvoices = false,
    this.canExportInvoices = false,
    this.onChanged,
  });

  static const endpoint = '/srm/engagements';
  final ApiClient api;
  final Json summary;
  final Map<String, String> scopeHeaders;
  final String? cacheScope;
  final bool offline;
  final bool canEdit;
  final bool canApproveInvoices;
  final bool canCreateInvoices;
  final bool canExportInvoices;
  final VoidCallback? onChanged;

  @override
  State<SalesEngagementPage> createState() => _SalesEngagementPageState();
}

class _SalesEngagementPageState extends State<SalesEngagementPage> {
  static const _fields = {
    'engagement_number': 'Engagement number',
    'status': 'Status',
    'billing_type': 'Billing type',
    'planned_start_date': 'Planned start',
    'planned_end_date': 'Planned end',
    'budget_amount': 'Budget',
    'pms_project_id': 'Project ID',
  };
  String get _path => '${SalesEngagementPage.endpoint}/${widget.summary['id']}';
  Json? _cached;
  String? _error;
  bool _saving = false;
  late var _detail = _load(offline: widget.offline);

  Future<({Json? record, bool live})> _load({bool offline = false}) =>
      loadCrmDetail(
        api: widget.api,
        path: _path,
        scope: widget.cacheScope,
        headers: widget.scopeHeaders,
        offline: offline,
        onCached: (record) {
          if (mounted) setState(() => _cached = record);
        },
        project: (record) => {
          for (final key in [
            'name',
            'currency',
            'sales_order_id',
            'customer_id',
            ..._fields.keys,
          ])
            key: record[key],
          if (record['billing_plan'] case final Json plan)
            'billing_plan': {
              for (final key in ['id', 'name', ...SalesBillingPlanPage.fields])
                key: plan[key],
            },
        },
      );

  void _refresh() => setState(() {
    _cached = null;
    _error = null;
    _detail = _load();
  });

  void _openProject(int id, {required bool offline}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PmsProjectOverviewPage(
          api: widget.api,
          projectId: id,
          scopeHeaders: widget.scopeHeaders,
          cacheScope: widget.cacheScope,
          offline: offline,
        ),
      ),
    );
  }

  Future<void> _createProject() async {
    if (_saving) return;
    final api = widget.api;
    final revision = api.sessionRevision;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final response =
          await api.request(
                'POST',
                '$_path/create-pms-project',
                scopeHeaders: widget.scopeHeaders,
              )
              as Json;
      if (!mounted || api.sessionRevision != revision) return;
      final project = response['project'] as Json?;
      if (project?['id'] case final int id) {
        _refresh();
        widget.onChanged?.call();
        _openProject(id, offline: false);
      } else {
        setState(() {
          _error =
              response['message'] as String? ??
              'Project handoff is unavailable.';
        });
      }
    } on ApiFailure catch (error) {
      if (mounted && api.sessionRevision == revision) {
        setState(() => _error = error.message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _change(String action) async {
    if (_saving) return;
    final revision = widget.api.sessionRevision;
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _LifecycleReason(action: action),
    );
    if (reason == null ||
        !mounted ||
        widget.api.sessionRevision != revision ||
        _saving) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.request(
        'POST',
        '$_path/lifecycle/$action',
        scopeHeaders: widget.scopeHeaders,
        data: {'reason': reason},
      );
      if (!mounted || widget.api.sessionRevision != revision) return;
      _refresh();
      widget.onChanged?.call();
    } on ApiFailure catch (error) {
      if (mounted && widget.api.sessionRevision == revision) {
        setState(() => _error = error.message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(
      SuiteArea.sales,
      title: const Text('Engagement details'),
      actions: [
        IconButton(
          tooltip: 'Refresh engagement',
          onPressed: _saving ? null : _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder(
      future: _detail,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return Center(
            child: SuiteNotice('${snapshot.error}', icon: Icons.info_outline),
          );
        final loading = snapshot.connectionState != ConnectionState.done;
        final result = loading ? null : snapshot.data;
        final record = result?.record ?? _cached ?? widget.summary;
        final live = result?.live == true;
        final status = record['status'];
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            RecordHeading(
              '${record['name'] ?? 'Engagement'}',
              Icons.forum_outlined,
            ),
            if (loading) const LinearProgressIndicator(),
            if (!loading && !live) const Text('Saved engagement'),
            if (_error case final message?) ListTile(title: Text(message)),
            for (final field in _fields.entries)
              if (record[field.key] != null)
                RecordField(
                  field.value,
                  field.key == 'budget_amount'
                      ? '${record['currency'] ?? ''} ${record[field.key]}'
                            .trim()
                      : '${record[field.key]}',
                ),
            if (record['customer_id'] case final int id)
              ListTile(
                title: const Text('Open customer'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => CrmCustomerPage(
                      api: widget.api,
                      summary: {'id': id, 'name': 'Customer #$id'},
                      scopeHeaders: widget.scopeHeaders,
                      cacheScope: widget.cacheScope,
                      offline: !live,
                      salesContext: true,
                    ),
                  ),
                ),
              ),
            if (record['sales_order_id'] case final int id)
              ListTile(
                title: const Text('Open sales order'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SalesOrderPage(
                      api: widget.api,
                      summary: {'id': id, 'order_number': 'Sales order #$id'},
                      offline: !live,
                      cacheScope: widget.cacheScope,
                      scopeHeaders: widget.scopeHeaders,
                    ),
                  ),
                ),
              ),
            if (record['billing_plan'] case final Json plan)
              if (plan['id'] is int)
                ListTile(
                  title: const Text('Open billing plan'),
                  subtitle: Text('${plan['name'] ?? ''}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SalesBillingPlanPage(
                        api: widget.api,
                        summary: plan,
                        scopeHeaders: widget.scopeHeaders,
                        cacheScope: widget.cacheScope,
                        offline: !live,
                        canEdit: widget.canEdit,
                        canApprove: widget.canApproveInvoices,
                        canCreateInvoice: widget.canCreateInvoices,
                        canExportInvoice: widget.canExportInvoices,
                        onChanged: _refresh,
                      ),
                    ),
                  ),
                ),
            if (record['pms_project_id'] case final int id)
              ListTile(
                title: const Text('Open delivery project'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openProject(id, offline: !live),
              )
            else if (live &&
                widget.canEdit &&
                status is String &&
                !const {'closed', 'cancelled'}.contains(status))
              OutlinedButton(
                onPressed: _saving ? null : _createProject,
                child: const Text('Create delivery project'),
              ),
            ListTile(
              title: const Text('Lifecycle history'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => _EngagementHistory(
                    api: widget.api,
                    path: '$_path/timeline',
                    scope: widget.cacheScope,
                    headers: widget.scopeHeaders,
                    offline: !live,
                  ),
                ),
              ),
            ),
            if (live &&
                widget.canEdit &&
                status is String &&
                status != 'cancelled')
              for (final action
                  in status == 'closed' ? ['reopen'] : ['close', 'cancel'])
                OutlinedButton(
                  onPressed: _saving ? null : () => _change(action),
                  child: Text(_lifecycleLabel(action)),
                ),
          ],
        );
      },
    ),
  );
}

class _EngagementHistory extends StatefulWidget {
  const _EngagementHistory({
    required this.api,
    required this.path,
    required this.scope,
    required this.headers,
    required this.offline,
  });

  final ApiClient api;
  final String path;
  final String? scope;
  final Map<String, String> headers;
  final bool offline;

  @override
  State<_EngagementHistory> createState() => _EngagementHistoryState();
}

class _EngagementHistoryState extends State<_EngagementHistory> {
  Json? _saved;
  int _request = 0;
  late var _history = _load(offline: widget.offline);

  Future<({Json? record, bool live})> _load({bool offline = false}) {
    final request = ++_request;
    return loadCrmDetail(
      api: widget.api,
      path: widget.path,
      scope: widget.scope,
      headers: widget.headers,
      offline: offline,
      onCached: (record) {
        if (mounted && request == _request) {
          setState(() => _saved = record);
        }
      },
      project: (record) => {'events': _events(record)},
    );
  }

  List<Json> _events(Json record) {
    final entries = (record['audit'] as List? ?? []).whereType<Json>();
    return [
      for (final entry in entries)
        if (entry['entity_type'] == 'engagement' &&
            const {'close', 'cancel', 'reopen'}.contains(entry['action']))
          {
            'action': entry['action'],
            'date': entry['created_at'],
            'actor': entry['user_id'] ?? entry['actor_user_id'],
            'reason':
                ((entry['after_json'] ?? entry['after_data'])
                    as Json?)?['reason'],
          },
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(
      SuiteArea.sales,
      title: const Text('Lifecycle history'),
      actions: [
        IconButton(
          tooltip: 'Refresh lifecycle history',
          onPressed: () => setState(() {
            _saved = null;
            _history = _load();
          }),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder(
      future: _history,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final record = loading ? _saved : snapshot.data?.record;
        if (loading && record == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError)
          return Center(
            child: SuiteNotice('${snapshot.error}', icon: Icons.info_outline),
          );
        if (record == null) {
          return const Center(
            child: Text('No lifecycle history saved on this device'),
          );
        }
        final events =
            (record['events'] as List?)?.whereType<Json>().toList() ??
            _events(record);
        return ListView(
          children: [
            if (loading) const LinearProgressIndicator(),
            if (loading || snapshot.data?.live != true)
              const ListTile(title: Text('Saved lifecycle history')),
            if (events.isEmpty)
              const SuiteNotice(
                'No lifecycle changes',
                icon: Icons.inbox_outlined,
              ),
            for (final event in events.reversed)
              ListTile(
                title: Text(switch (event['action']) {
                  'close' => 'Engagement closed',
                  'cancel' => 'Engagement cancelled',
                  _ => 'Engagement reopened',
                }),
                subtitle: Text(
                  [
                    if (event['date'] case final String date) date,
                    if (event['actor'] case final int actor) 'Actor $actor',
                    if (event['reason'] case final String reason) reason,
                  ].join('\n'),
                ),
              ),
          ],
        );
      },
    ),
  );
}

String _lifecycleLabel(String action) => switch (action) {
  'close' => 'Close engagement',
  'cancel' => 'Cancel engagement',
  _ => 'Reopen engagement',
};

class _LifecycleReason extends StatefulWidget {
  const _LifecycleReason({required this.action});
  final String action;

  @override
  State<_LifecycleReason> createState() => _LifecycleReasonState();
}

class _LifecycleReasonState extends State<_LifecycleReason> {
  String _reason = '';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_lifecycleLabel(widget.action)),
    content: TextField(
      autofocus: true,
      maxLength: 1000,
      decoration: const InputDecoration(labelText: 'Lifecycle reason'),
      onChanged: (value) => setState(() => _reason = value.trim()),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Back'),
      ),
      FilledButton(
        onPressed: _reason.isEmpty
            ? null
            : () => Navigator.pop(context, _reason),
        child: const Text('Confirm'),
      ),
    ],
  );
}
