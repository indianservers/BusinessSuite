import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';
import '../core/suite_read_cache.dart';
import 'finance_voucher_form.dart';

class FinanceVouchersPage extends StatefulWidget {
  const FinanceVouchersPage({
    super.key,
    required this.api,
    this.cacheScope,
    this.scopeHeaders = const {},
    this.offline = false,
    this.canPost = false,
    this.canCancel = false,
    this.canReverse = false,
    this.canCreate = false,
    this.canEdit = false,
  });

  final ApiClient api;
  final String? cacheScope;
  final Map<String, String> scopeHeaders;
  final bool offline;
  final bool canPost, canCancel, canReverse, canCreate, canEdit;

  @override
  State<FinanceVouchersPage> createState() => _FinanceVouchersPageState();
}

class _FinanceVouchersPageState extends State<FinanceVouchersPage> {
  static const _path = '/fam/vouchers';
  late var _register = _load(offline: widget.offline);
  Json? _savedRegister;
  int _loadGeneration = 0;
  String _search = '';

  Future<void> _create() async {
    final revision = widget.api.sessionRevision;
    final draft = await Navigator.of(context).push<Json>(
      MaterialPageRoute(
        builder: (_) =>
            FinanceVoucherForm(api: widget.api, headers: widget.scopeHeaders),
      ),
    );
    if (!mounted || draft == null || revision != widget.api.sessionRevision) {
      return;
    }
    setState(() {
      _register = _load(offline: false);
    });
    _open(draft, false);
  }

  Json _summary(Json row) => {
    for (final key in [
      'id',
      'voucher_number',
      'voucher_date',
      'status',
      'total_debit',
      'total_credit',
      'source_module',
    ])
      key: row[key],
  };

  Future<({Json? record, bool live})> _load({required bool offline}) {
    final generation = ++_loadGeneration;
    _savedRegister = null;
    return loadCrmDetail(
        api: widget.api,
        path: _path,
        scope: widget.cacheScope,
        headers: widget.scopeHeaders,
        offline: offline,
        onCached: (record) {
          if (mounted && generation == _loadGeneration) {
            setState(() => _savedRegister = record);
          }
        },
        project: (data) => {
          'items': [
            for (final row in (data['items'] as List).cast<Json>())
              _summary(row),
          ],
        },
      );
  }

  void _open(Json row, bool offline) {
    final id = row['id'];
    if (id is! int) return;
    final revision = widget.api.sessionRevision;
    Future<({Json? record, bool live})> loadDetail({
      required bool offline,
    }) => loadCrmDetail(
      api: widget.api,
      path: '$_path/$id',
      scope: widget.cacheScope,
      headers: widget.scopeHeaders,
      offline: offline,
      project: (data) => {
        ..._summary(data),
        'voucher_type_name': data['voucher_type_name'],
        'reference_number': data['reference_number'],
        'narration_text': _narration(data),
        'reversed_voucher_id': data['reversed_voucher_id'],
        'cancellation_reason': data['cancellation_reason'],
        'lines': [
          for (final line in (data['lines'] as List? ?? const []).cast<Json>())
            {
              for (final key in [
                'ledger_id',
                'ledger_name',
                'debit_amount',
                'credit_amount',
                'cost_center_id',
                'narration',
              ])
                key: line[key],
            },
        ],
      },
    );
    var detail = loadDetail(offline: offline);
    var busy = false;
    var cloneUnconfirmed = false;
    String? error;
    Future<void> refresh(BuildContext context, StateSetter update) async {
      if (widget.api.sessionRevision != revision) return;
      if (widget.cacheScope case final String scope) {
        final branch = widget.scopeHeaders['X-Suite-Branch'] ?? '';
        for (final path in [_path, '$_path/$id']) {
          final key = '$scope:$path:$branch';
          try {
            await flushCrmDetailWrite(key);
            await SuiteReadCache.clear(key);
          } catch (_) {}
        }
      }
      if (!mounted || widget.api.sessionRevision != revision) return;
      setState(() {
        _register = _load(offline: false);
      });
      if (context.mounted) {
        update(() {
          detail = loadDetail(offline: false);
        });
      }
    }

    Future<void> edit(
      BuildContext context,
      StateSetter update,
      Json draft,
    ) async {
      if (busy || widget.api.sessionRevision != revision) return;
      update(() {
        busy = true;
        error = null;
      });
      try {
        await Navigator.of(context).push<Json>(
          MaterialPageRoute(
            builder: (_) => FinanceVoucherForm(
              api: widget.api,
              headers: widget.scopeHeaders,
              draft: draft,
            ),
          ),
        );
        if (context.mounted) await refresh(context, update);
      } finally {
        if (context.mounted) update(() => busy = false);
      }
    }

    Future<void> change(
      BuildContext context,
      StateSetter update,
      Json voucher,
      String action,
    ) async {
      if (busy || widget.api.sessionRevision != revision) return;
      update(() {
        busy = true;
        error = null;
      });
      try {
        var reason = '';
        final cancelling = action == 'cancel';
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(switch (action) {
              'cancel' => 'Cancel this voucher?',
              'reverse' => 'Reverse this posted voucher?',
              'clone' => 'Clone this voucher?',
              _ => 'Post this voucher?',
            }),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${voucher['voucher_number']} · Debit ${voucher['total_debit']} · Credit ${voucher['total_credit']}',
                ),
                Text(switch (action) {
                  'cancel' => 'The voucher will be marked as cancelled.',
                  'reverse' => 'This creates a linked reversal draft.',
                  'clone' => 'This creates a separate voucher draft.',
                  _ => 'Posting records the entries in the ledger.',
                }),
                if (cancelling)
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Reason',
                      helperText: 'Required to cancel the voucher',
                    ),
                    onChanged: (value) => reason = value.trim(),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (cancelling && reason.isEmpty) return;
                  Navigator.pop(dialog, true);
                },
                child: Text(switch (action) {
                  'cancel' => 'Confirm cancellation',
                  'reverse' => 'Confirm reversal',
                  'clone' => 'Create draft copy',
                  _ => 'Confirm posting',
                }),
              ),
            ],
          ),
        );
        if (confirmed != true ||
            !context.mounted ||
            widget.api.sessionRevision != revision) {
          return;
        }
        final result = await widget.api.request(
          'POST',
          '$_path/$id/$action',
          data: cancelling ? {'reason': reason} : null,
          scopeHeaders: widget.scopeHeaders,
        );
        if (action == 'clone') {
          if (result is! Json ||
              result['id'] is! int ||
              result['id'] == id ||
              result['status'] != 'draft') {
            throw ApiFailure('Draft copy could not be confirmed.', 503);
          }
          if (!context.mounted) return;
          await refresh(context, update);
          if (context.mounted && widget.api.sessionRevision == revision) {
            _open(result, false);
          }
          return;
        }
        if (context.mounted) await refresh(context, update);
      } on ApiFailure catch (failure) {
        if (!context.mounted || widget.api.sessionRevision != revision) return;
        update(() {
          error = failure.message;
          if (action == 'clone' &&
              (failure.connectionFailure || (failure.status ?? 0) >= 500)) {
            cloneUnconfirmed = true;
            error = 'Draft copy could not be confirmed. Check the voucher register before trying again.';
          }
          if (failure.connectionFailure ||
              (failure.status ?? 0) >= 500 ||
              failure.status == 409) {
            detail = loadDetail(offline: false);
          }
        });
      } finally {
        if (context.mounted) update(() => busy = false);
      }
    }

    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => StatefulBuilder(
          builder: (context, update) => Scaffold(
            appBar: workspaceBar(SuiteArea.finance, title: Text('${row['voucher_number']}')),
            body: FutureBuilder(
              future: detail,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(child: SuiteNotice('${snapshot.error}',icon:Icons.info_outline));
                }
                final result = snapshot.requireData;
                final data = result.record ?? row;
                final lines = (data['lines'] as List? ?? const []).cast<Json>();
                final debit = num.tryParse('${data['total_debit']}');
                final credit = num.tryParse('${data['total_credit']}');
                return ListView(
                  children: [
                    if (!result.live)
                      ListTile(
                        title: Text(
                          result.record == null
                              ? 'Saved voucher summary'
                              : 'Saved voucher details',
                        ),
                      ),
                    ListTile(
                      title: Text(
                        '${data['voucher_date']} · ${data['status']}',
                      ),
                      subtitle: Text('${data['source_module'] ?? ''}'),
                    ),
                    if (data['voucher_type_name'] case final String type)
                      ListTile(
                        title: const Text('Voucher type'),
                        subtitle: Text(type),
                      ),
                    if (data['reference_number'] case final String reference)
                      ListTile(
                        title: const Text('Reference'),
                        trailing: Text(reference),
                      ),
                    if (_narration(data) case final String narration
                        when narration.isNotEmpty)
                      ListTile(
                        title: const Text('Narration'),
                        subtitle: Text(narration),
                      ),
                    ListTile(
                      title: const Text('Total debit'),
                      trailing: Text('${data['total_debit'] ?? '—'}'),
                    ),
                    ListTile(
                      title: const Text('Total credit'),
                      trailing: Text('${data['total_credit'] ?? '—'}'),
                    ),
                    if (error != null) ListTile(title: Text(error!)),
                    if (data['cancellation_reason'] case final String reason)
                      ListTile(
                        title: const Text('Cancellation reason'),
                        subtitle: Text(reason),
                      ),
                    if (data['reversed_voucher_id'] case final int linked)
                      ListTile(
                        title: const Text('Linked voucher'),
                        onTap: busy
                            ? null
                            : () => _open({
                                'id': linked,
                                'voucher_number': 'Voucher #$linked',
                              }, !result.live),
                        trailing: const Icon(LucideIcons.chevronRight),
                      ),
                    if (widget.canEdit &&
                        result.live &&
                        data['status'] == 'draft' &&
                        data['voucher_type_id'] is int &&
                        data['lines'] is List)
                      ListTile(
                        title: OutlinedButton(
                          onPressed: busy
                              ? null
                              : () => edit(context, update, data),
                          child: const Text('Edit draft'),
                        ),
                      ),
                    if (widget.canPost &&
                        result.live &&
                        data['status'] == 'draft')
                      ListTile(
                        title: FilledButton(
                          onPressed:
                              busy ||
                                  debit == null ||
                                  debit <= 0 ||
                                  debit != credit ||
                                  lines.isEmpty
                              ? null
                              : () => change(context, update, data, 'post'),
                          child: const Text('Post voucher'),
                        ),
                      ),
                    if (widget.canCancel &&
                        result.live &&
                        const {'draft', 'posted'}.contains(data['status']))
                      ListTile(
                        title: OutlinedButton(
                          onPressed: busy
                              ? null
                              : () => change(context, update, data, 'cancel'),
                          child: const Text('Cancel voucher'),
                        ),
                      ),
                    if (widget.canReverse &&
                        result.live &&
                        data['status'] == 'posted')
                      ListTile(
                        title: OutlinedButton(
                          onPressed: busy
                              ? null
                              : () => change(context, update, data, 'reverse'),
                          child: const Text('Reverse voucher'),
                        ),
                      ),
                    if (widget.canCreate && result.live)
                      ListTile(
                        title: OutlinedButton.icon(
                          onPressed: busy || cloneUnconfirmed
                              ? null
                              : () => change(context, update, data, 'clone'),
                          icon: const Icon(LucideIcons.copy),
                          label: const Text('Clone voucher'),
                        ),
                      ),
                    ListTile(
                      title: const Text('Entry lines'),
                      subtitle: result.record == null
                          ? const Text(
                              'Open this voucher online to save its lines.',
                            )
                          : lines.isEmpty
                          ? const Text('No entry lines')
                          : null,
                    ),
                    for (final line in lines)
                      ListTile(
                        title: Text(
                          line['ledger_name'] as String? ?? 'Ledger #${line['ledger_id']}',
                        ),
                        subtitle: _lineDescription(line),
                        trailing: Text(
                          'Debit ${line['debit_amount'] ?? '—'}\nCredit ${line['credit_amount'] ?? '—'}',
                          textAlign: TextAlign.end,
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget? _lineDescription(Json line) {
    final description = [
      if (line['cost_center_id'] case final int id) 'Cost center #$id',
      if (line['narration'] case final String narration when narration.isNotEmpty)
        narration,
    ];
    return description.isEmpty ? null : Text(description.join('\n'));
  }

  String? _narration(Json data) {
    if (data['narration_text'] case final String text) return text;
    if (data['narration'] case final String text
        when !text.startsWith('<!--suite-richtext:v1-->')) return text;
    return null;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.finance,
      title: const Text('Voucher register'),
      actions: [
        IconButton(
          tooltip: 'Refresh vouchers',
          icon: const Icon(LucideIcons.refreshCw),
          onPressed: () => setState(() {
            _register = _load(offline: false);
          }),
        ),
      ],
    ),
    body: FutureBuilder(
      future: _register,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        if (loading && _savedRegister == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (!loading && snapshot.hasError) {
          return Center(child: SuiteNotice('${snapshot.error}',icon:Icons.info_outline));
        }
        final live = !loading && snapshot.requireData.live;
        final data = loading ? _savedRegister : snapshot.requireData.record;
        if (data == null) {
          return const Center(
            child: SuiteNotice('Open the voucher register online to save it on this device.',icon:Icons.cloud_download_outlined),
          );
        }
        final rows = (data['items'] as List)
            .cast<Json>()
            .where(
              (row) =>
                  [
                    row['voucher_number'],
                    row['voucher_date'],
                    row['status'],
                    row['source_module'],
                  ].whereType<String>().any(
                    (value) => value.toLowerCase().contains(_search),
                  ),
            )
            .toList();
        return Column(
          children: [
            if (loading) const LinearProgressIndicator(),
            if (!live) const ListTile(title: Text('Saved vouchers')),
            if (live && widget.canCreate)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: FilledButton.icon(
                  onPressed: _create,
                  icon: const Icon(LucideIcons.plus),
                  label: const Text('New voucher'),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                decoration: const InputDecoration(
                  labelText: 'Search vouchers',
                  prefixIcon: Icon(LucideIcons.search),
                ),
                onChanged: (value) =>
                    setState(() => _search = value.trim().toLowerCase()),
              ),
            ),
            Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('No matching vouchers'))
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        return ListTile(
                          title: Text('${row['voucher_number']}'),
                          subtitle: Text(
                            '${row['voucher_date']} · ${row['status']}',
                          ),
                          trailing: Text('${row['source_module'] ?? ''}'),
                          onTap: loading ? null : () => _open(row, !live),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    ),
  );
}
