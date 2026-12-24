import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';
import '../core/suite_read_cache.dart';

class InventorySalesProductLinksPage extends StatefulWidget {
  const InventorySalesProductLinksPage({
    super.key,
    required this.api,
    required this.headers,
    required this.cacheScope,
    required this.item,
    required this.itemName,
    required this.offline,
    required this.canLink,
    required this.canRemove,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final String? cacheScope;
  final int item;
  final String itemName;
  final bool offline;
  final bool canLink, canRemove;

  @override
  State<InventorySalesProductLinksPage> createState() =>
      _InventorySalesProductLinksPageState();
}

typedef _LinksResult = ({Json? record, bool live});

class _InventorySalesProductLinksPageState
    extends State<InventorySalesProductLinksPage> {
  String get _item => '/fam/inventory/items/${widget.item}';
  String get _path => '$_item/sales-products';
  String? get _key => widget.cacheScope == null
      ? null
      : '${widget.cacheScope}:$_path:${widget.headers['X-Suite-Branch'] ?? ''}';
  late var _links = _load(widget.offline);
  bool _busy = false;
  String? _error;

  Future<_LinksResult> _load(bool offline) => loadCrmDetail(
    api: widget.api,
    path: _path,
    scope: widget.cacheScope,
    headers: widget.headers,
    offline: offline,
    project: (record) => record,
  );

  List<Json> _rows(Json? data) =>
      (data?['items'] as List? ?? const []).whereType<Json>().toList();

  Future<void> _choose(List<Json> rows) async {
    final revision = widget.api.sessionRevision;
    final selected = await Navigator.of(context).push<Json>(
      MaterialPageRoute(
        builder: (_) => _SalesProductOptions(
          api: widget.api,
          headers: widget.headers,
          alreadyLinked: {
            for (final row in rows)
              if (row['product_id'] case final int id) id,
          },
        ),
      ),
    );
    if (!mounted || selected == null || revision != widget.api.sessionRevision)
      return;
    await _change(rows, selected, remove: false, revision: revision);
  }

  Future<void> _change(
    List<Json> rows,
    Json entry, {
    required bool remove,
    required int revision,
  }) async {
    final label = remove ? 'Remove Sales product link' : 'Link Sales product';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(label),
        content: Text('${entry['label']} · ${widget.itemName}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(label),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        _busy ||
        revision != widget.api.sessionRevision)
      return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result =
          await widget.api.request(
                remove ? 'DELETE' : 'POST',
                remove ? '$_path/${entry['id']}' : '$_item/link',
                scopeHeaders: widget.headers,
                data: remove
                    ? null
                    : {
                        'stock_item_id': widget.item,
                        'target_module': 'srm',
                        'target_record_type': 'product',
                        'target_record_id': '${entry['id']}',
                      },
              )
              as Json;
      if (!mounted || revision != widget.api.sessionRevision) return;
      final id = remove ? entry['id'] : result['id'];
      final record = {
        'items': [
          ...rows.where((row) => row['id'] != id),
          if (!remove)
            {
              'id': id,
              'product_id': entry['id'],
              'label': entry['label'],
              'available': true,
            },
        ],
      };
      if (_key case final String key) {
        try {
          await flushCrmDetailWrite(key);
          await SuiteReadCache.write(key, [record]);
        } catch (_) {
          // The Sales product link has already been updated on the server.
        }
      }
      if (!mounted || revision != widget.api.sessionRevision) return;
      setState(() {
        _links = Future.value((record: record, live: true));
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            remove ? 'Sales product link removed.' : 'Sales product linked.',
          ),
        ),
      );
    } on ApiFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.stock,
      title: const Text('Linked Sales products'),
      actions: [
        IconButton(
          tooltip: 'Refresh links',
          onPressed: _busy
              ? null
              : () => setState(() {
                  _error = null;
                  _links = _load(false);
                }),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<_LinksResult>(
      future: _links,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final result = snapshot.data;
        final rows = _rows(result?.record);
        final live = !loading && result?.live == true;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ListTile(
              title: Text(widget.itemName),
              subtitle: const Text('Sales products for revenue attribution'),
            ),
            if (loading) const LinearProgressIndicator(),
            if (!loading && snapshot.hasError)
              SuiteNotice('${snapshot.error}',icon:Icons.info_outline)
            else if (!loading && result?.record == null)
              const SuiteNotice('No saved Sales product links.', icon: Icons.cloud_off_outlined, hint: 'Connect and refresh to load the latest data.')
            else if (!loading) ...[
              if (!live)
                const ListTile(title: Text('Saved product links · Read-only')),
              if (rows.isEmpty)
                const SuiteNotice('No Sales products linked.', icon: Icons.inbox_outlined),
              for (final row in rows)
                ListTile(
                  title: Text('${row['label']}'),
                  subtitle: row['available'] == false
                      ? const Text('Unavailable for new links')
                      : null,
                  trailing: !live || !widget.canRemove
                      ? null
                      : IconButton(
                          tooltip: 'Remove ${row['label']}',
                          icon: const Icon(Icons.link_off),
                          onPressed: _busy
                              ? null
                              : () => _change(
                                  rows,
                                  row,
                                  remove: true,
                                  revision: widget.api.sessionRevision,
                                ),
                        ),
                ),
              if (_error case final String error) ListTile(title: Text(error)),
              if (live && widget.canLink)
                FilledButton.icon(
                  onPressed: _busy ? null : () => _choose(rows),
                  icon: const Icon(Icons.add_link),
                  label: const Text('Choose Sales product'),
                ),
            ],
          ],
        );
      },
    ),
  );
}

class _SalesProductOptions extends StatefulWidget {
  const _SalesProductOptions({
    required this.api,
    required this.headers,
    required this.alreadyLinked,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final Set<int> alreadyLinked;

  @override
  State<_SalesProductOptions> createState() => _SalesProductOptionsState();
}

class _SalesProductOptionsState extends State<_SalesProductOptions> {
  final _search = TextEditingController();
  String _appliedSearch = '';
  int _page = 1;
  late var _options = _load();

  Future<Json> _load() async =>
      await widget.api.request(
            'GET',
            '/fam/inventory/sales-products',
            scopeHeaders: widget.headers,
            query: {'search': _appliedSearch, 'page': _page},
          )
          as Json;

  void _move(int page) => setState(() {
    _page = page;
    _options = _load();
  });

  void _applySearch() {
    FocusManager.instance.primaryFocus?.unfocus();
    _appliedSearch = _search.text.trim();
    _move(1);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.stock, title: const Text('Choose Sales product')),
    body: FutureBuilder<Json>(
      future: _options,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final data = loading ? null : snapshot.data;
        final rows = (data?['items'] as List? ?? const []).whereType<Json>();
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _search,
              maxLength: 160,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _applySearch(),
              decoration: InputDecoration(
                labelText: 'Search Sales products',
                suffixIcon: IconButton(
                  tooltip: 'Search products',
                  onPressed: _applySearch,
                  icon: const Icon(Icons.search),
                ),
              ),
            ),
            if (loading)
              const LinearProgressIndicator()
            else if (snapshot.hasError) ...[
              SuiteNotice('${snapshot.error}',icon:Icons.info_outline),
              TextButton(
                onPressed: () => _move(_page),
                child: const Text('Retry choices'),
              ),
            ] else ...[
              for (final row in rows)
                ListTile(
                  title: Text('${row['label']}'),
                  subtitle: widget.alreadyLinked.contains(row['id'])
                      ? const Text('Already linked')
                      : null,
                  onTap:
                      row['id'] is! int ||
                          widget.alreadyLinked.contains(row['id'])
                      ? null
                      : () => Navigator.pop(context, row),
                ),
              if (rows.isEmpty)
                const SuiteNotice('No matching products.', icon: Icons.search_off_rounded, hint: 'Try a different search or filter.'),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _page > 1 ? () => _move(_page - 1) : null,
                    child: const Text('Previous products'),
                  ),
                  OutlinedButton(
                    onPressed: data?['has_more'] == true
                        ? () => _move(_page + 1)
                        : null,
                    child: const Text('More products'),
                  ),
                ],
              ),
            ],
          ],
        );
      },
    ),
  );
}
