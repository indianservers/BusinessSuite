import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/api_client.dart';
import '../core/assignment_progress_queue.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';
import 'assignment_review_history_page.dart';

class MyAssignmentsPage extends StatefulWidget {
  const MyAssignmentsPage({
    super.key,
    required this.api,
    required this.canExecute,
    this.cacheScope,
    this.offline = false,
  });

  final ApiClient api;
  final bool canExecute;
  final String? cacheScope;
  final bool offline;

  @override
  State<MyAssignmentsPage> createState() => _MyAssignmentsPageState();
}

class _MyAssignmentsPageState extends State<MyAssignmentsPage> {
  static const _base = '/project-management/work';
  int _page = 1;
  Json? _data;
  bool _live = false;
  bool _loading = false;
  String? _error;
  late final _session = widget.api.sessionRevision;

  @override
  void initState() {
    super.initState();
    _load(1, offline: widget.offline);
  }

  Future<void> _load(int page, {bool offline = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _live = false;
      _error = null;
      if (_page != page) _data = null;
      _page = page;
    });
    try {
      final scope = widget.cacheScope;
      if (!offline && scope != null && widget.canExecute) {
        try {
          await AssignmentProgressQueue(scope).sync(widget.api);
        } catch (_) {
          // A queue storage failure must not hide assignments.
        }
      }
      if (!mounted || _session != widget.api.sessionRevision) return;
      final result = await loadCrmDetail(
        api: widget.api,
        path: '$_base/assignments',
        scope: widget.cacheScope,
        cacheKey: widget.cacheScope == null
            ? null
            : '${widget.cacheScope}:$_base/assignments:$page',
        headers: const {},
        query: {'page': page},
        offline: offline,
        project: (data) => {'items': data['items'], 'total': data['total']},
        onCached: (data) {
          if (mounted && _session == widget.api.sessionRevision) {
            setState(() => _data = data);
          }
        },
      );
      if (!mounted || _session != widget.api.sessionRevision) return;
      setState(() {
        _data = result.record;
        _live = result.live;
        if (_data == null) _error = 'Connect to load assignments.';
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _data = null;
          _error = '$error';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(Json task) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _AssignmentDetails(
          api: widget.api,
          task: task,
          canExecute: widget.canExecute,
          cacheScope: widget.cacheScope,
          offline: !_live,
        ),
      ),
    );
    if (mounted && changed == true) await _load(_page);
  }

  @override
  Widget build(BuildContext context) {
    final rows = (_data?['items'] as List? ?? []).cast<Json>();
    final total = _data?['total'] as int? ?? 0;
    return Scaffold(
      appBar: workspaceBar(SuiteArea.hr,
        title: const Text('My PMS Assignments'),
        actions: [
          IconButton(
            tooltip: 'Refresh assignments',
            onPressed: _loading ? null : () => _load(_page),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_loading) const LinearProgressIndicator(),
          if (_error != null) Text(_error!),
          if (!_loading && !_live && _data != null)
            const Text('Saved assignments · offline'),
          if (!_loading && _data != null && rows.isEmpty)
            const Text('No assignments on this page.'),
          for (final row in rows)
            Card(
              child: ListTile(
                title: Text('${row['title']}'),
                subtitle: Text(
                  [
                    row['status'],
                    if (row['due_date'] != null) 'Due ${row['due_date']}',
                    '${row['progress'] ?? 0}%',
                  ].join(' · '),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _open(row),
              ),
            ),
          if (_data != null || _page > 1)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Previous assignments page',
                  onPressed: _loading || _page == 1
                      ? null
                      : () => _load(_page - 1, offline: !_live),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('Page $_page · $total assignments'),
                IconButton(
                  tooltip: 'Next assignments page',
                  onPressed: _loading || _page * 50 >= total
                      ? null
                      : () => _load(_page + 1, offline: !_live),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _AssignmentDetails extends StatefulWidget {
  const _AssignmentDetails({
    required this.api,
    required this.task,
    required this.canExecute,
    required this.cacheScope,
    required this.offline,
  });

  final ApiClient api;
  final Json task;
  final bool canExecute;
  final String? cacheScope;
  final bool offline;

  @override
  State<_AssignmentDetails> createState() => _AssignmentDetailsState();
}

class _AssignmentDetailsState extends State<_AssignmentDetails> {
  static const _storage = FlutterSecureStorage();
  late final _notes = TextEditingController(
    text: widget.task['notes'] as String? ?? '',
  );
  late final _progress = TextEditingController(
    text: '${widget.task['progress'] ?? 0}',
  );
  final _links = TextEditingController();
  final _files = <Json>[];
  late final _session = widget.api.sessionRevision;
  late String _status = '${widget.task['status']}';
  bool _busy = false;
  bool _changed = false;
  bool _dirty = false;
  bool _confirmingExit = false;
  bool _hasLocalDraft = false;
  Json? _pendingProgress;
  late String? _progressVersion = widget.task['progress_version'] as String?;
  late final _queue = widget.cacheScope == null
      ? null
      : AssignmentProgressQueue(widget.cacheScope!);
  String? _message;

  String? get _draftKey {
    final scope = widget.cacheScope;
    return scope == null
        ? null
        : 'pms_assignment_draft_${Uri.encodeComponent(scope)}_${widget.task['id']}';
  }

  @override
  void initState() {
    super.initState();
    final key = _draftKey;
    if (key != null && _editable) _restoreLocalDraft(key);
  }

  Future<void> _restoreLocalDraft(String key) async {
    _busy = true;
    try {
      final raw = await _storage.read(key: key);
      final pending = await _queue?.pending(widget.task['id'] as int);
      if (!mounted || _session != widget.api.sessionRevision) return;
      _pendingProgress = pending;
      if (raw == null && pending != null) {
        final progress = pending['progress'] as Json;
        _notes.text = progress['notes'] as String;
        _progress.text = '${progress['progress_percent']}';
      }
      if (raw == null || !mounted || _session != widget.api.sessionRevision) {
        return;
      }
      final draft = jsonDecode(raw) as Json;
      _notes.text = draft['notes'] as String;
      _progress.text = draft['progress'] as String;
      _links.text = draft['links'] as String;
      _files.addAll((draft['files'] as List).cast<Json>());
      _hasLocalDraft = true;
    } catch (error) {
      if (mounted) _message = 'Could not open the local draft: $error';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveLocalDraft() async {
    final key = _draftKey;
    if (key == null || _busy || _session != widget.api.sessionRevision) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await _storage.write(
        key: key,
        value: jsonEncode({
          'notes': _notes.text,
          'progress': _progress.text,
          'links': _links.text,
          'files': [
            for (final file in _files) {'id': file['id'], 'name': file['name']},
          ],
        }),
      );
      if (!mounted || _session != widget.api.sessionRevision) return;
      setState(() {
        _hasLocalDraft = true;
        _dirty = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _message = 'Could not save the local draft: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeLocalDraft() async {
    final key = _draftKey;
    if (key == null || _busy || _session != widget.api.sessionRevision) return;
    setState(() => _busy = true);
    try {
      await _storage.delete(key: key);
      if (!mounted || _session != widget.api.sessionRevision) return;
      setState(() {
        _hasLocalDraft = false;
        _dirty = true;
        _message = 'Local draft removed. Your edits are still open.';
      });
    } catch (error) {
      if (mounted) {
        setState(() => _message = 'Could not remove the local draft: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _locked {
    final release = DateTime.tryParse('${widget.task['start_date']}');
    return _prerequisites.isNotEmpty ||
        widget.task['pack_run_id'] != null &&
            release != null &&
            release.isAfter(DateUtils.dateOnly(DateTime.now()));
  }

  List get _prerequisites => widget.task['blocked_by'] as List? ?? [];
  bool get _editable =>
      widget.canExecute &&
      !_locked &&
      !const {'Done', 'In Review', 'Cancelled'}.contains(_status);

  Future<void> _action(String action, {Object? data}) async {
    if (_busy ||
        !_editable ||
        widget.offline ||
        _session != widget.api.sessionRevision) {
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final result =
          await widget.api.request(
                'POST',
                '/project-management/work/tasks/${widget.task['id']}/$action',
                data: data,
              )
              as Json;
      if (!mounted || _session != widget.api.sessionRevision) return;
      final fullySaved =
          action == 'submissions' && (data as Json)['draft'] == false ||
          action == 'progress' && _files.isEmpty && _links.text.isEmpty;
      setState(() {
        if (action == 'files') {
          _files.add(result);
          _dirty = true;
          _message = 'Evidence uploaded.';
        } else {
          _changed = true;
          if (action == 'start') _status = '${result['status']}';
          if (action == 'progress') _status = 'In Progress';
          if (action == 'start' || action == 'progress') {
            _progressVersion = result['progress_version'] as String?;
          }
          if (action == 'progress' && _files.isEmpty && _links.text.isEmpty) {
            _dirty = false;
          }
          if (fullySaved) _dirty = false;
          if (action == 'submissions' && fullySaved) {
            _status = 'In Review';
          }
          _message = 'Saved in the shared PMS history.';
        }
      });
      final key = _draftKey;
      if (fullySaved && _hasLocalDraft && key != null) {
        try {
          await _storage.delete(key: key);
          if (mounted) setState(() => _hasLocalDraft = false);
        } catch (_) {
          if (mounted) {
            setState(
              () => _message =
                  'Saved to PMS. The local draft could not be cleared.',
            );
          }
        }
      }
    } catch (error) {
      if (mounted) setState(() => _message = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveProgress() async {
    final progress = int.tryParse(_progress.text.trim());
    if (progress == null || progress < 0 || progress > 99) {
      setState(() => _message = 'Enter a progress percentage from 0 to 99.');
      return;
    }
    final version = _progressVersion;
    final data = <String, dynamic>{
      'progress_percent': progress,
      'notes': _notes.text,
      'expected_progress_version': ?version,
    };
    if (!widget.offline) {
      await _action('progress', data: data);
      return;
    }
    final queue = _queue;
    if (_busy ||
        _session != widget.api.sessionRevision ||
        version == null ||
        queue == null ||
        _pendingProgress != null) {
      return;
    }
    setState(() => _busy = true);
    try {
      final task = widget.task['id'] as int;
      await queue.enqueue(task, data);
      final pending = await queue.pending(task);
      if (mounted && _session == widget.api.sessionRevision) {
        setState(() {
          _pendingProgress = pending;
          if (_files.isEmpty && _links.text.isEmpty) _dirty = false;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _message = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearProgressConflict() async {
    final queue = _queue;
    final key = _draftKey;
    if (queue == null ||
        key == null ||
        _busy ||
        _session != widget.api.sessionRevision) {
      return;
    }
    setState(() => _busy = true);
    try {
      final task = widget.task['id'] as int;
      final progress = _pendingProgress!['progress'] as Json;
      await _storage.write(
        key: key,
        value: jsonEncode({
          'notes': progress['notes'],
          'progress': '${progress['progress_percent']}',
          'links': _links.text,
          'files': _files,
        }),
      );
      await queue.discardConflict(task);
      if (!mounted || _session != widget.api.sessionRevision) return;
      setState(() {
        _notes.text = progress['notes'] as String;
        _progress.text = '${progress['progress_percent']}';
        _pendingProgress = null;
        _hasLocalDraft = true;
        _dirty = false;
        _message = 'Queued progress is open for editing.';
      });
    } catch (error) {
      if (mounted) setState(() => _message = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _submit({required bool draft}) {
    final links = _links.text
        .split('\n')
        .map((link) => link.trim())
        .where((link) => link.isNotEmpty)
        .toList();
    if (links.length > 5) {
      setState(() => _message = 'Use at most five evidence links.');
      return;
    }
    _action(
      'submissions',
      data: {
        'notes': _notes.text,
        'links': links,
        'files': _files.map((file) => file['id']).toList(),
        'draft': draft,
        'confirmed': !draft,
      },
    );
  }

  Future<void> _attach() async {
    try {
      final file = await FilePicker.pickFile();
      if (file == null || !mounted || _session != widget.api.sessionRevision) {
        return;
      }
      final length = await file.length();
      const maxBytes = 25 * 1024 * 1024;
      if (length != null && length > maxBytes) {
        throw StateError('Choose evidence up to 25 MB.');
      }
      final bytes = await file.readAsBytes();
      if (!mounted || _session != widget.api.sessionRevision) return;
      if (bytes.length > maxBytes) {
        throw StateError('Choose evidence up to 25 MB.');
      }
      await _action(
        'files',
        data: FormData.fromMap({
          'file': MultipartFile.fromBytes(bytes, filename: file.name),
        }),
      );
    } catch (error) {
      if (mounted) setState(() => _message = '$error');
    }
  }

  void _markDirty(String _) {
    if (!_dirty) setState(() => _dirty = true);
  }

  Future<void> _leave() async {
    if (_busy || _confirmingExit) return;
    if (_dirty) {
      _confirmingExit = true;
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard unsaved assignment changes?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Discard'),
            ),
          ],
        ),
      );
      _confirmingExit = false;
      if (!mounted || discard != true) return;
    }
    Navigator.of(context).pop(_changed);
  }

  @override
  void dispose() {
    _notes.dispose();
    _progress.dispose();
    _links.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _editable && !_busy;
    final connected = enabled && !widget.offline && _pendingProgress == null;
    final canQueue =
        enabled &&
        widget.offline &&
        _queue != null &&
        _progressVersion != null &&
        _pendingProgress == null;
    return PopScope<bool>(
      canPop: !_busy && !_changed && !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: workspaceBar(SuiteArea.hr, title: Text('${widget.task['title']}')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(_status, style: Theme.of(context).textTheme.titleMedium),
            if (widget.task['description'] case final String description
                when description.isNotEmpty)
              SelectableText(description),
            if (widget.task['reviewer_user_id'] != null)
              Text('Reviewer #${widget.task['reviewer_user_id']}'),
            if (widget.task['maximum_score'] != null)
              Text('Maximum score ${widget.task['maximum_score']}'),
            if (_prerequisites.isNotEmpty)
              Text(
                'Waiting for prerequisites: ${_prerequisites.map((item) => item['title']).join(', ')}',
              ),
            if (_locked && _prerequisites.isEmpty)
              Text('Opens on ${widget.task['start_date']}.'),
            if (_busy) const LinearProgressIndicator(),
            if (_hasLocalDraft) const Text('Local draft saved on this device.'),
            if (_pendingProgress case final Json pending)
              if (pending['error'] != null) ...[
                Text('${pending['error']}'),
                if (_editable && !widget.offline)
                  TextButton(
                    onPressed: enabled ? _clearProgressConflict : null,
                    child: const Text('Open queued progress for editing'),
                  ),
              ] else
                const Text('Progress queued for sync.'),
            if (_editable) ...[
              OutlinedButton(
                onPressed: connected ? () => _action('start') : null,
                child: const Text('Start Task'),
              ),
              TextField(
                controller: _progress,
                onChanged: _markDirty,
                enabled: enabled,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Progress %'),
              ),
              TextField(
                controller: _notes,
                onChanged: _markDirty,
                enabled: enabled,
                maxLength: 5000,
                maxLines: 5,
                decoration: const InputDecoration(labelText: 'Work notes'),
              ),
              OutlinedButton(
                onPressed: connected || canQueue ? _saveProgress : null,
                child: Text(
                  widget.offline ? 'Queue progress' : 'Save Progress',
                ),
              ),
              TextField(
                controller: _links,
                onChanged: _markDirty,
                enabled: enabled,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Evidence links (one per line)',
                ),
              ),
              OutlinedButton.icon(
                onPressed: connected && _files.length < 10 ? _attach : null,
                icon: const Icon(Icons.attach_file),
                label: const Text('Upload evidence'),
              ),
              for (final file in _files) Text('${file['name']}'),
              if (_draftKey != null)
                OutlinedButton(
                  onPressed: enabled && _dirty ? _saveLocalDraft : null,
                  child: const Text('Save on device'),
                ),
              if (_hasLocalDraft)
                TextButton(
                  onPressed: enabled ? _removeLocalDraft : null,
                  child: const Text('Remove local draft'),
                ),
              ValueListenableBuilder(
                valueListenable: _notes,
                builder: (context, value, _) {
                  final canSubmit = connected && value.text.trim().isNotEmpty;
                  return Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: canSubmit
                            ? () => _submit(draft: true)
                            : null,
                        child: const Text('Save Draft'),
                      ),
                      FilledButton(
                        onPressed: canSubmit
                            ? () => _submit(draft: false)
                            : null,
                        child: const Text('Submit for Review'),
                      ),
                    ],
                  );
                },
              ),
            ] else if ((_notes.text).isNotEmpty)
              SelectableText(_notes.text),
            if (_message != null) Text(_message!),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => AssignmentReviewHistoryPage(
                          api: widget.api,
                          taskId: widget.task['id'] as int,
                          title: '${widget.task['title']}',
                          cacheScope: widget.cacheScope,
                          offline: widget.offline,
                        ),
                      ),
                    ),
              child: const Text('Submission and Review History'),
            ),
          ],
        ),
      ),
    );
  }
}
