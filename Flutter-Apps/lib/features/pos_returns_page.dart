import 'dart:convert';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';
import '../core/suite_read_cache.dart';

const _returnsPath = '/srm/pos/returns';

class PosReturnsPage extends StatefulWidget {
  const PosReturnsPage({
    super.key,
    required this.api,
    required this.canCreate,
    this.scope,
    this.headers = const {},
    this.offline = false,
  });

  final ApiClient api;
  final bool canCreate;
  final String? scope;
  final Map<String, String> headers;
  final bool offline;

  @override
  State<PosReturnsPage> createState() => _PosReturnsPageState();
}

class _PosReturnsPageState extends State<PosReturnsPage> {
  late final _session = widget.api.sessionRevision;
  late var _records = _load(offline: widget.offline);
  Json? _confirmed;

  String? get _key => widget.scope == null
      ? null
      : '${widget.scope}:$_returnsPath:${widget.headers['X-Suite-Branch'] ?? ''}';

  Future<({Json? record, bool live})> _load({bool offline = false}) =>
      loadCrmDetail(
        api: widget.api,
        path: _returnsPath,
        scope: widget.scope,
        cacheKey: _key,
        headers: widget.headers,
        offline: offline,
        project: (row) => row,
      );

  Future<void> _create() async {
    final revision = widget.api.sessionRevision;
    final created = await Navigator.of(context).push<Json>(
      MaterialPageRoute(
        builder: (_) => _PosReturnForm(
          api: widget.api,
          headers: widget.headers,
          scope: _key,
        ),
      ),
    );
    if (!mounted || created == null || revision != widget.api.sessionRevision) {
      return;
    }
    final key = _key;
    if (key != null) {
      try {
        await flushCrmDetailWrite(key);
        final cached = (await SuiteReadCache.read(key))?.firstOrNull;
        final rows = (cached?['items'] as List? ?? []).cast<Json>();
        await SuiteReadCache.write(key, [
          {
            ...?cached,
            'items': [
              created,
              ...rows.where((row) => row['id'] != created['id']),
            ],
          },
        ]);
      } catch (_) {}
    }
    if (!mounted || revision != widget.api.sessionRevision) return;
    setState(() {
      _confirmed = created;
      _records = _load();
    });
  }

  void _open(Json row) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: FractionallySizedBox(
        heightFactor: .7,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            RecordHeading(
              '${row['return_number']}',
              Icons.assignment_return_outlined,
            ),
            for (final field in const {
              'status': 'Status',
              'refund_method': 'Refund method',
              'refund_status': 'Refund status',
              'refund_amount': 'Refund amount',
              'reason': 'Reason',
              'created_at': 'Created',
            }.entries)
              if (row[field.key] != null)
                RecordField(field.value, '${row[field.key]}'),
            for (final line in (row['lines'] as List? ?? []).whereType<Json>())
              ListTile(
                title: Text(
                  '${line['description'] ?? line['item_code'] ?? 'Sale item'}',
                ),
                subtitle: Text(
                  '${line['quantity']} · ${line['condition'] ?? '—'}',
                ),
                trailing: Text('${line['line_total'] ?? '—'}'),
              ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.sales,
      title: const Text('POS Returns'),
      actions: [
        IconButton(
          tooltip: 'Refresh returns',
          onPressed: () => setState(() => _records = _load()),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder(
      future: _records,
      builder: (context, snapshot) {
        if (_session != widget.api.sessionRevision) {
          return const SizedBox.shrink();
        }
        final result = snapshot.data;
        final error = snapshot.error;
        final denied =
            error is ApiFailure && const {401, 403, 404}.contains(error.status);
        final row = denied ? null : _confirmed;
        final rows = (result?.record?['items'] as List? ?? []).cast<Json>();
        final entries = [
          if (row != null && !rows.any((entry) => entry['id'] == row['id']))
            row,
          ...rows,
        ];
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (snapshot.connectionState != ConnectionState.done)
              const LinearProgressIndicator(),
            if (snapshot.hasError) Text('${snapshot.error}'),
            if (widget.canCreate && result?.live == true)
              FilledButton(
                onPressed: _create,
                child: const Text('Create return'),
              ),
            const ListTile(title: Text('Return register')),
            if (result?.live == false && result?.record != null)
              const Text('Saved POS returns · offline'),
            if (snapshot.connectionState == ConnectionState.done &&
                !snapshot.hasError &&
                entries.isEmpty)
              Text(
                result?.record == null
                    ? 'Connect to load POS returns.'
                    : 'No POS returns found.',
              ),
            for (final entry in entries)
              Card(
                child: ListTile(
                  title: Text('${entry['return_number']}'),
                  subtitle: Text(
                    [
                      entry['status'],
                      entry['refund_method'],
                      entry['refund_status'],
                      if (entry['created_at'] != null)
                        entry['created_at'].toString().split('T').first,
                    ].where((value) => value != null).join(' · '),
                  ),
                  trailing: Text('${entry['refund_amount'] ?? '—'}'),
                  onTap: () => _open(entry),
                ),
              ),
          ],
        );
      },
    ),
  );
}

class _PosReturnForm extends StatefulWidget {
  const _PosReturnForm({
    required this.api,
    required this.headers,
    required this.scope,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final String? scope;

  @override
  State<_PosReturnForm> createState() => _PosReturnFormState();
}

class _PosReturnFormState extends State<_PosReturnForm> {
  static const _storage = FlutterSecureStorage();
  final _search = TextEditingController();
  final _quantity = TextEditingController(text: '1');
  final _method = TextEditingController(text: 'cash');
  final _reason = TextEditingController();
  late final _revision = widget.api.sessionRevision;
  Json? _sale;
  Json? _line;
  Json? _attempt;
  String _condition = 'sellable';
  bool _restock = true;
  bool _busy = false;
  bool _ready = false;
  String? _error;
  var _page = 1;
  var _query = '';
  late var _sales = _loadSales();

  String? get _storageKey => widget.scope == null
      ? null
      : 'pos_return_attempt_${Uri.encodeComponent(widget.scope!)}';

  bool get _current => mounted && _revision == widget.api.sessionRevision;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    try {
      final key = _storageKey;
      final raw = key == null ? null : await _storage.read(key: key);
      if (!_current) return;
      setState(() {
        if (raw != null) _attempt = jsonDecode(raw) as Json;
        _ready = true;
      });
    } catch (error) {
      if (_current) {
        setState(() => _error = 'Could not open saved return attempts: $error');
      }
    }
  }

  Future<Json> _loadSales() async =>
      await widget.api.request(
            'GET',
            '/srm/pos/return-sales',
            query: {'page': _page, 'search': _query, 'per_page': 30},
            scopeHeaders: widget.headers,
          )
          as Json;

  void _load(int page, {String? search}) => setState(() {
    _page = page;
    _query = search ?? _query;
    _sales = _loadSales();
  });

  List<Json> get _returnable => (_sale?['lines'] as List? ?? [])
      .whereType<Json>()
      .where(
        (line) => (num.tryParse('${line['returnable_quantity']}') ?? 0) > 0,
      )
      .toList();

  Future<void> _save() async {
    if (!_current || !_ready || _busy) return;
    var attempt = _attempt;
    if (attempt == null) {
      final qty = _quantity.text.trim();
      final parsed = num.tryParse(qty);
      final limit = num.tryParse('${_line?['returnable_quantity']}') ?? 0;
      if (_sale == null ||
          _line == null ||
          parsed == null ||
          !parsed.isFinite ||
          parsed <= 0 ||
          parsed > limit ||
          !RegExp(r'^(?:\d+\.?\d*|\.\d+)$').hasMatch(qty) ||
          _method.text.trim().isEmpty) {
        setState(
          () => _error =
              'Choose a sale line, enter a refund method and a quantity within the returnable balance.',
        );
        return;
      }
      attempt = {
        'operation': const Uuid().v4(),
        'sale': _sale!['order_number'],
        'payload': {
          'sales_order_id': _sale!['id'],
          'refund_method': _method.text.trim(),
          if (_reason.text.trim().isNotEmpty) 'reason': _reason.text.trim(),
          'lines': [
            {
              'sales_order_line_id': _line!['id'],
              if (_line!['product_id'] != null)
                'product_id': _line!['product_id'],
              'quantity': qty,
              'condition': _condition,
              'restock': _condition == 'sellable' && _restock,
            },
          ],
        },
      };
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final key = _storageKey;
    try {
      if (key != null && _attempt == null) {
        await _storage.write(key: key, value: jsonEncode(attempt));
      }
      if (!_current) return;
      _attempt = attempt;
      final result =
          await widget.api.request(
                'POST',
                _returnsPath,
                data: attempt['payload'],
                scopeHeaders: {
                  ...widget.headers,
                  'X-Offline-Operation': attempt['operation'] as String,
                },
              )
              as Json;
      if (!_current) return;
      if (key != null) {
        try {
          await _storage.delete(key: key);
        } catch (_) {
          // A retained receipt can be retried without creating another return.
        }
      }
      if (!mounted || _revision != widget.api.sessionRevision) return;
      Navigator.of(context).pop(result);
    } catch (error) {
      if (_current) {
        setState(() => _error = '$error');
        if (error is ApiFailure &&
            const {400, 404, 422}.contains(error.status)) {
          if (key == null) {
            _attempt = null;
          } else {
            try {
              await _storage.delete(key: key);
              _attempt = null;
            } catch (_) {}
          }
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _quantity.dispose();
    _method.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ready = _ready && !_busy;
    final attempt = _attempt;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: workspaceBar(SuiteArea.sales, title: const Text('Create POS return')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_busy || !_ready && _error == null)
              const LinearProgressIndicator(),
            if (_error != null) Text(_error!),
            if (attempt != null) ...[
              Text('Return for ${attempt['sale']} awaiting confirmation.'),
              FilledButton(
                onPressed: ready ? _save : null,
                child: const Text('Retry same return'),
              ),
            ] else if (_ready) ...[
              if (_sale != null)
                ListTile(
                  title: Text('${_sale!['order_number']}'),
                  subtitle: Text('${_sale!['title'] ?? ''}'),
                  trailing: TextButton(
                    onPressed: ready
                        ? () => setState(() {
                            _sale = null;
                            _line = null;
                          })
                        : null,
                    child: const Text('Change sale'),
                  ),
                ),
              if (_sale == null)
                TextField(
                  controller: _search,
                  enabled: ready,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (value) => _load(1, search: value.trim()),
                  decoration: InputDecoration(
                    labelText: 'Original POS sale',
                    hintText: 'Search sale by number or title',
                    suffixIcon: IconButton(
                      tooltip: 'Search sales',
                      onPressed: ready
                          ? () => _load(1, search: _search.text.trim())
                          : null,
                      icon: const Icon(Icons.search),
                    ),
                  ),
                ),
              if (_sale == null)
                FutureBuilder<Json>(
                  future: _sales,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const LinearProgressIndicator();
                    }
                    if (snapshot.hasError) {
                      return ListTile(
                        title: Text('${snapshot.error}'),
                        trailing: TextButton(
                          onPressed: () => _load(_page),
                          child: const Text('Retry sales'),
                        ),
                      );
                    }
                    final data = snapshot.requireData;
                    final rows = (data['items'] as List).cast<Json>();
                    return Column(
                      children: [
                        if (rows.isEmpty)
                          const SuiteNotice('No POS sales found.', icon: Icons.search_off_rounded, hint: 'Try a different search or filter.'),
                        for (final row in rows)
                          ListTile(
                            selected: _sale?['id'] == row['id'],
                            trailing: _sale?['id'] == row['id']
                                ? const Icon(Icons.check)
                                : null,
                            onTap: !ready
                                ? null
                                : () => setState(() {
                                    _sale = row;
                                    _line = null;
                                    _quantity.text = '1';
                                  }),
                            title: Text('${row['order_number']}'),
                            subtitle: Text('${row['title'] ?? ''}'),
                          ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              tooltip: 'Previous sales page',
                              onPressed: ready && _page > 1
                                  ? () => _load(_page - 1)
                                  : null,
                              icon: const Icon(Icons.chevron_left),
                            ),
                            Text('Page $_page'),
                            IconButton(
                              tooltip: 'Next sales page',
                              onPressed: ready && data['has_more'] == true
                                  ? () => _load(_page + 1)
                                  : null,
                              icon: const Icon(Icons.chevron_right),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              if (_sale != null) ...[
                if (_returnable.isEmpty)
                  const Text('This sale has no remaining returnable lines.'),
                DropdownButtonFormField<int>(
                  borderRadius: menuCorners,
                  menuMaxHeight: 360,
                  icon: const MenuChevron(),
                  key: ValueKey(_sale!['id']),
                  initialValue: _line?['id'] as int?,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Sale line'),
                  items: [
                    for (final line in _returnable)
                      DropdownMenuItem(
                        value: line['id'] as int,
                        child: Text(
                          '${line['description'] ?? line['item_code'] ?? 'Sale item'} · ${line['returnable_quantity']} returnable',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: ready
                      ? (id) => setState(() {
                          _line = _returnable
                              .where((line) => line['id'] == id)
                              .firstOrNull;
                          _quantity.text = '1';
                        })
                      : null,
                ),
                TextField(
                  controller: _quantity,
                  enabled: ready,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Return quantity',
                  ),
                ),
                TextField(
                  controller: _method,
                  enabled: ready,
                  decoration: const InputDecoration(labelText: 'Refund method'),
                ),
                TextField(
                  controller: _reason,
                  enabled: ready,
                  decoration: const InputDecoration(
                    labelText: 'Reason (optional)',
                  ),
                ),
                DropdownButtonFormField<String>(
                  borderRadius: menuCorners,
                  menuMaxHeight: 360,
                  icon: const MenuChevron(),
                  initialValue: _condition,
                  decoration: const InputDecoration(
                    labelText: 'Return condition',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'sellable',
                      child: Text('Sellable'),
                    ),
                    DropdownMenuItem(value: 'damaged', child: Text('Damaged')),
                    DropdownMenuItem(
                      value: 'not_returned',
                      child: Text('Goods not returned / service refund'),
                    ),
                  ],
                  isExpanded: true,
                  onChanged: ready
                      ? (value) => setState(() {
                          _condition = value!;
                          _restock = false;
                        })
                      : null,
                ),
                CheckboxListTile(
                  title: const Text('Add returned goods to sellable stock'),
                  value: _condition == 'sellable' && _restock,
                  onChanged: ready && _condition == 'sellable'
                      ? (value) => setState(() => _restock = value == true)
                      : null,
                ),
                const Text('Refund value and tax come from the original sale.'),
                FilledButton(
                  onPressed: ready ? _save : null,
                  child: const Text('Create return'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
