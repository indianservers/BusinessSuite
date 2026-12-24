import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/crm_offline_edits.dart';
import '../core/models.dart';
import 'crm_engagements_page.dart' show pickCrmActivityTime;

class CrmCalendarTaskForm extends StatefulWidget {
  const CrmCalendarTaskForm({
    super.key,
    required this.api,
    required this.headers,
    required this.initialDue,
    this.record,
    this.drafts,
    this.offline = false,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final DateTime initialDue;
  final Json? record;
  final CrmOfflineEdits? drafts;
  final bool offline;

  @override
  State<CrmCalendarTaskForm> createState() => _CrmCalendarTaskFormState();
}

class _CrmCalendarTaskFormState extends State<CrmCalendarTaskForm> {
  final _form = GlobalKey<FormState>();
  final _values = <String, dynamic>{};
  late final _revision = widget.api.sessionRevision;
  late final _operation = const Uuid().v4();
  late DateTime _due =
      DateTime.tryParse('${widget.record?['due_date'] ?? ''}')?.toLocal() ??
      widget.initialDue;
  bool _saving = false;
  String? _error;

  Future<void> _pickDue() async {
    final selected = await pickCrmActivityTime(context, _due);
    if (mounted && selected != null) setState(() => _due = selected);
  }

  Future<void> _save() async {
    if (_saving ||
        widget.api.sessionRevision != _revision ||
        !_form.currentState!.validate()) {
      return;
    }
    _form.currentState!.save();
    setState(() {
      _saving = true;
      _error = null;
    });
    final id = widget.record?['id'];
    final data = {
      ..._values,
      'due_date': _due.toUtc().toIso8601String(),
      if (id == null) 'import_key': _operation,
    };
    try {
      if (widget.offline && id == null && widget.drafts != null) {
        await _queue(data);
      } else {
        try {
          await widget.api.request(
            id == null ? 'POST' : 'PATCH',
            '/crm/tasks${id == null ? '' : '/$id'}',
            scopeHeaders: widget.headers,
            data: data,
          );
        } on ApiFailure catch (error) {
          if (!error.connectionFailure ||
              id != null ||
              widget.drafts == null ||
              widget.api.sessionRevision != _revision) {
            rethrow;
          }
          await _queue(data);
        }
      }
      if (mounted && widget.api.sessionRevision == _revision) {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _queue(Json data) => widget.drafts!.enqueueCalendarTask(
    _operation,
    data,
    widget.headers['X-Suite-Branch'] ?? '',
  );

  @override
  Widget build(BuildContext context) {
    final locale = MaterialLocalizations.of(context);
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: workspaceBar(SuiteArea.crm,
          title: Text(widget.record == null ? 'Create task' : 'Edit task'),
        ),
        body: Form(
          key: _form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  initialValue: widget.record?['title'] as String?,
                  decoration: const InputDecoration(labelText: 'Title'),
                  maxLength: 220,
                  enabled: !_saving,
                  validator: (value) =>
                      (value ?? '').trim().isEmpty ? 'Enter a title' : null,
                  onSaved: (value) => _values['title'] = value!.trim(),
                ),
                TextFormField(
                  initialValue: widget.record?['description'] as String?,
                  decoration: const InputDecoration(labelText: 'Description'),
                  maxLines: 3,
                  enabled: !_saving,
                  onSaved: (value) => _values['description'] = value?.trim(),
                ),
                for (final (key, label, fallback, options) in const [
                  (
                    'status',
                    'Status',
                    'To Do',
                    ['To Do', 'In Progress', 'Done'],
                  ),
                  (
                    'priority',
                    'Priority',
                    'Medium',
                    ['Low', 'Medium', 'High', 'Urgent'],
                  ),
                ])
                  DropdownButtonFormField<String>(
                    borderRadius: menuCorners,
                    menuMaxHeight: 360,
                    icon: const MenuChevron(),
                    isExpanded: true,
                    initialValue: '${widget.record?[key] ?? fallback}',
                    decoration: InputDecoration(labelText: label),
                    items: [
                      for (final option in {
                        ...options,
                        '${widget.record?[key] ?? fallback}',
                      })
                        DropdownMenuItem(value: option, child: Text(option)),
                    ],
                    onChanged: _saving ? null : (_) {},
                    onSaved: (value) => _values[key] = value,
                  ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Due date and time'),
                  subtitle: Text(
                    '${locale.formatMediumDate(_due)} · ${TimeOfDay.fromDateTime(_due).format(context)}',
                  ),
                  trailing: const Icon(Icons.event_outlined),
                  onTap: _saving ? null : _pickDue,
                ),
                if (_error != null) Text(_error!),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(
                    _saving
                        ? 'Saving…'
                        : widget.offline
                        ? 'Save task offline'
                        : 'Save task',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
