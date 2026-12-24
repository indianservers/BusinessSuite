import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';

class AssignmentReviewHistoryPage extends StatefulWidget {
  const AssignmentReviewHistoryPage({
    super.key,
    required this.api,
    required this.taskId,
    required this.title,
    this.cacheScope,
    this.offline = false,
  });

  final ApiClient api;
  final int taskId;
  final String title;
  final String? cacheScope;
  final bool offline;

  @override
  State<AssignmentReviewHistoryPage> createState() =>
      _AssignmentReviewHistoryPageState();
}

class _AssignmentReviewHistoryPageState
    extends State<AssignmentReviewHistoryPage> {
  static const _base = '/project-management/work';
  late final _session = widget.api.sessionRevision;
  var _page = 1;
  late var _onlineRequested = !widget.offline;
  int? _downloading;
  String? _message;
  late var _history = _read();

  Future<({Json? record, bool live})> _read() => loadCrmDetail(
    api: widget.api,
    path: '$_base/submissions',
    scope: widget.cacheScope,
    cacheKey: widget.cacheScope == null
        ? null
        : '${widget.cacheScope}:$_base/submissions:${widget.taskId}:$_page',
    headers: const {},
    offline: !_onlineRequested,
    project: (record) => {'items': record['items'], 'total': record['total']},
    query: {'task_id': widget.taskId, 'page': _page},
  );

  void _load(int page, {required bool online}) => setState(() {
    _page = page;
    _onlineRequested = online;
    _history = _read();
    _message = null;
  });

  Future<void> _saveEvidence(int fileId) async {
    if (_downloading != null || _session != widget.api.sessionRevision) return;
    setState(() {
      _downloading = fileId;
      _message = null;
    });
    try {
      var result =
          await widget.api.request(
                'GET',
                '$_base/files/$fileId',
                responseType: ResponseType.bytes,
                returnResponse: true,
              )
              as Response;
      if (!mounted || _session != widget.api.sessionRevision) return;
      final location = result.headers.value('location');
      if ((result.statusCode ?? 0) >= 300) {
        final uri = location == null
            ? null
            : result.requestOptions.uri.resolve(location);
        if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
          throw StateError('The download did not provide a secure URL.');
        }
        final download = Dio();
        try {
          result = await download.get<List<int>>(
            uri.toString(),
            options: Options(
              responseType: ResponseType.bytes,
              followRedirects: false,
            ),
          );
        } finally {
          download.close();
        }
      }
      if (!mounted || _session != widget.api.sessionRevision) return;
      final header = result.headers.value('content-disposition') ?? '';
      final suggested = RegExp(
        r'filename="?([^";]+)',
      ).firstMatch(header)?.group(1);
      final name = (suggested ?? 'pms-evidence-$fileId.bin')
          .split(RegExp(r'[/\\]'))
          .last
          .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final bytes = result.data as List<int>;
      final saved = await FilePicker.saveFile(
        fileName: name == '.' || name == '..' || name.isEmpty
            ? 'pms-evidence-$fileId.bin'
            : name,
        bytes: Uint8List.fromList(bytes),
      );
      if (mounted && _session == widget.api.sessionRevision && saved != null) {
        setState(() => _message = 'Evidence saved.');
      }
    } catch (error) {
      if (mounted && _session == widget.api.sessionRevision) {
        setState(() => _message = '$error');
      }
    } finally {
      if (mounted) setState(() => _downloading = null);
    }
  }

  String _plain(String text) {
    const marker = '<!--suite-richtext:v1-->';
    if (!text.startsWith(marker)) return text;
    return text
        .substring(marker.length)
        .replaceAll(
          RegExp(r'<(?:br\s*/?|/p|/li|/h[1-6]|/tr)>', caseSensitive: false),
          '\n',
        )
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .trim();
  }

  Widget _field(String label, Object? value) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelLarge),
        SelectableText(_plain('$value')),
      ],
    ),
  );

  Widget _submission(Json row, {required bool live}) {
    const details = {
      'notes': 'Work notes',
      'revision_note': 'Revision note',
      'feedback': 'Reviewer feedback',
      'strengths': 'Strengths',
      'improvements': 'Improvements',
      'reviewed_at': 'Reviewed',
    };
    final links = (row['links'] as List? ?? []).whereType<String>();
    final files = (row['files'] as List? ?? []).whereType<int>();
    final rubric = row['rubric_scores'] as Map? ?? const {};
    return Card(
      child: ExpansionTile(
        key: ValueKey(row['id']),
        title: Text('Version ${row['version']} · ${row['status']}'),
        subtitle: Text(
          [
            if (row['user_name'] != null) row['user_name'],
            if (row['created_at'] != null)
              row['created_at'].toString().split('T').first,
            if (row['raw_score'] != null)
              'Score ${row['raw_score']} / ${row['maximum_score']}',
          ].join(' · '),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final entry in details.entries)
            if (row[entry.key] != null &&
                row[entry.key].toString().trim().isNotEmpty)
              _field(entry.value, row[entry.key]),
          for (final entry in rubric.entries)
            _field('${entry.key}', entry.value),
          if (links.isNotEmpty) _field('Evidence links', links.join('\n')),
          for (final file in files)
            OutlinedButton.icon(
              onPressed: live && _downloading == null
                  ? () => _saveEvidence(file)
                  : null,
              icon: const Icon(Icons.download_outlined),
              label: Text(
                _downloading == file
                    ? 'Downloading evidence…'
                    : 'Save evidence #$file',
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.hr,
      title: const Text('Submission and Review History'),
      actions: [
        IconButton(
          tooltip: 'Refresh review history',
          onPressed: _downloading == null
              ? () => _load(_page, online: true)
              : null,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<({Json? record, bool live})>(
      future: _history,
      builder: (context, snapshot) {
        if (_session != widget.api.sessionRevision) {
          return const SizedBox.shrink();
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final result = snapshot.data;
        final record = result?.record;
        if (record == null) {
          return Center(
            child: Text(
              snapshot.hasError
                  ? '${snapshot.error}'
                  : 'Connect to load review history.',
            ),
          );
        }
        final live = result!.live;
        final rows = (record['items'] as List).cast<Json>();
        final total = record['total'] as int;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
            if (!live) const Text('Saved review history · offline'),
            if (_message != null) Text(_message!),
            if (rows.isEmpty) const Text('No submissions yet.'),
            for (final row in rows) _submission(row, live: live),
            if (total > 50 || _page > 1)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Previous reviews page',
                    onPressed: _page > 1
                        ? () => _load(_page - 1, online: live)
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text('Page $_page · $total submissions'),
                  IconButton(
                    tooltip: 'Next reviews page',
                    onPressed: _page * 50 < total
                        ? () => _load(_page + 1, online: live)
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
          ],
        );
      },
    ),
  );
}
