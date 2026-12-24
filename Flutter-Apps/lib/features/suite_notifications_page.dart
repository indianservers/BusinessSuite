import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';

class SuiteNotificationsPage extends StatefulWidget {
  const SuiteNotificationsPage({
    super.key,
    required this.api,
    this.cacheScope,
    this.offline = false,
  });
  final ApiClient api;
  final String? cacheScope;
  final bool offline;

  @override
  State<SuiteNotificationsPage> createState() => _SuiteNotificationsPageState();
}

class _SuiteNotificationsPageState extends State<SuiteNotificationsPage> {
  bool _unread = false;
  bool _saving = false;
  bool _live = false;
  late bool _offline = widget.offline;
  late final _session = widget.api.sessionRevision;
  int _page = 1;
  int _generation = 0;
  late var _result = _load();
  String? get _cachePrefix => widget.cacheScope == null
      ? null
      : '${widget.cacheScope}:/notifications/:';

  Future<({Json? record, bool live})> _load() async {
    final generation = ++_generation;
    final prefix = _cachePrefix;
    final result = await loadCrmDetail(
      api: widget.api,
      path: '/notifications/',
      scope: widget.cacheScope,
      cacheKey: prefix == null ? null : '$prefix$_unread:$_page',
      headers: const {},
      offline: _offline,
      query: {'unread_only': _unread, 'page': _page},
      project: (record) => record,
      shouldCache: () => generation == _generation,
      clearDeniedSnapshots: prefix == null
          ? null
          : () => clearCrmDetailSnapshots(prefix),
    );
    if (mounted &&
        generation == _generation &&
        _session == widget.api.sessionRevision) {
      setState(() => _live = result.live);
    }
    return result;
  }

  void _refresh({int? page, bool? unread, bool reconnect = false}) =>
      setState(() {
        _page = page ?? _page;
        _unread = unread ?? _unread;
        if (reconnect) _offline = false;
        _live = false;
        _result = _load();
      });

  Future<bool> _mark(String path) async {
    if (_saving || !_live || _session != widget.api.sessionRevision) {
      return false;
    }
    setState(() => _saving = true);
    try {
      await widget.api.request('PUT', path);
      if (mounted && _session == widget.api.sessionRevision) {
        if (_cachePrefix case final String prefix) {
          try {
            await clearCrmDetailSnapshots(prefix);
          } catch (_) {
            // A failed local refresh must not change the server result.
          }
        }
        if (mounted && _session == widget.api.sessionRevision) {
          _refresh(page: 1);
        }
      }
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _open(Json item) async {
    final id = item['id'];
    if (item['is_read'] == false && id is int) {
      await _mark('/notifications/$id/read');
    }
    if (!mounted || _session != widget.api.sessionRevision) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${item['title'] ?? 'Notification'}'),
        content: SingleChildScrollView(
          child: SelectableText('${item['message'] ?? ''}'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.business,
      title: const Text('Notifications'),
      actions: [
        IconButton(
          tooltip: 'Mark all as read',
          icon: const Icon(LucideIcons.checkCheck),
          onPressed: _saving || !_live
              ? null
              : () => _mark('/notifications/mark-all-read'),
        ),
        IconButton(
          tooltip: 'Refresh notifications',
          icon: const Icon(LucideIcons.refreshCw),
          onPressed: _saving ? null : () => _refresh(reconnect: true),
        ),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('All')),
              ButtonSegment(value: true, label: Text('Unread')),
            ],
            selected: {_unread},
            onSelectionChanged: _saving
                ? null
                : (value) => _refresh(page: 1, unread: value.single),
          ),
        ),
        Expanded(
          child: FutureBuilder(
            future: _result,
            builder: (context, snapshot) {
              if (_session != widget.api.sessionRevision) {
                return const SizedBox.shrink();
              }
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('${snapshot.error}', textAlign: TextAlign.center),
                      TextButton(
                        onPressed: () => _refresh(reconnect: true),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                );
              }
              final result = snapshot.requireData;
              final data = result.record;
              if (data == null) {
                return const Center(
                  child: Text('Connect to load notifications.'),
                );
              }
              final rows = (data['items'] as List? ?? [])
                  .whereType<Json>()
                  .toList();
              final pages = data['pages'] as int? ?? 1;
              return Column(
                children: [
                  if (!result.live) const Text('Saved notifications · offline'),
                  Expanded(
                    child: rows.isEmpty
                        ? Center(
                            child: SuiteNotice(
                              _unread
                                  ? 'No unread notifications'
                                  : 'No notifications',
                              icon: Icons.notifications_none_rounded,
                            ),
                          )
                        : ListView.builder(
                            itemCount: rows.length,
                            itemBuilder: (context, index) {
                              final item = rows[index];
                              final unread = item['is_read'] == false;
                              return ListTile(
                                leading: Icon(
                                  unread
                                      ? LucideIcons.bellDot
                                      : LucideIcons.bell,
                                ),
                                title: Text(
                                  '${item['title'] ?? 'Notification'}',
                                  style: TextStyle(
                                    fontWeight: unread
                                        ? FontWeight.w700
                                        : FontWeight.normal,
                                  ),
                                ),
                                subtitle: Text(
                                  '${item['message'] ?? ''}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onTap: _saving ? null : () => _open(item),
                              );
                            },
                          ),
                  ),
                  if (pages > 1)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'Previous page',
                          icon: const Icon(LucideIcons.chevronLeft),
                          onPressed: _saving || _page <= 1
                              ? null
                              : () => _refresh(page: _page - 1),
                        ),
                        Text('$_page of $pages'),
                        IconButton(
                          tooltip: 'Next page',
                          icon: const Icon(LucideIcons.chevronRight),
                          onPressed: _saving || _page >= pages
                              ? null
                              : () => _refresh(page: _page + 1),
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
