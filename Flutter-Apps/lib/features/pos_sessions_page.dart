import 'dart:convert';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/suite_read_cache.dart';

class PosSessionsPage extends StatefulWidget {
  const PosSessionsPage({
    super.key,
    required this.api,
    required this.canManage,
    this.cacheScope,
    this.headers = const {},
    this.offline = false,
  });

  final ApiClient api;
  final bool canManage;
  final String? cacheScope;
  final Map<String, String> headers;
  final bool offline;

  @override
  State<PosSessionsPage> createState() => _PosSessionsPageState();
}

enum _RegisterAction {
  open('Open Session', 'Opening cash', '/srm/pos/sessions'),
  movement('Record cash movement', 'Cash amount', '/srm/pos/cash-movements'),
  close('Close Session', 'Counted cash', '/srm/pos/cashier-closing');

  const _RegisterAction(this.label, this.amountLabel, this.path);
  final String label;
  final String amountLabel;
  final String path;
}

class _PosSessionsPageState extends State<PosSessionsPage> {
  static const _storage = FlutterSecureStorage();
  static const _activePath = '/srm/pos/sessions/active';
  late final _revision = widget.api.sessionRevision;
  Json? _active;
  List<Json> _history = [];
  Json? _pending;
  Json? _confirmedClosing;
  bool _live = false;
  bool _busy = false;
  bool _pendingReady = false;
  String? _notice;

  bool get _current => mounted && _revision == widget.api.sessionRevision;
  Json? get _session => _active?['session'] as Json?;
  String? get _cacheKey => widget.cacheScope == null
      ? null
      : '${widget.cacheScope}:pos-sessions:${widget.headers['X-Suite-Branch'] ?? ''}';
  String? get _pendingKey => _cacheKey == null
      ? null
      : 'pos_cash_intent_${Uri.encodeComponent(_cacheKey!)}';
  bool get _canWrite => widget.canManage && _live && !_busy && _pendingReady;
  bool get _reconcile => _active?['reconciliation_required'] == true;

  @override
  void initState() {
    super.initState();
    _restorePending();
    _load(offline: widget.offline);
  }

  Future<void> _restorePending() async {
    try {
      final key = _pendingKey;
      final raw = key == null ? null : await _storage.read(key: key);
      if (!_current) return;
      setState(() {
        if (raw != null) _pending = jsonDecode(raw) as Json;
        _pendingReady = true;
      });
    } catch (_) {
      if (_current) {
        setState(
          () => _notice =
              'Could not open saved cash movements. Refresh to retry.',
        );
      }
    }
  }

  Future<void> _cache() async {
    final key = _cacheKey;
    if (key == null || _active == null) return;
    try {
      await SuiteReadCache.write(key, [
        {'active': _active, 'history': _history},
      ]);
    } catch (_) {}
  }

  Future<void> _load({bool offline = false, bool keepNotice = false}) async {
    if (_busy || !_current) return;
    setState(() {
      _busy = true;
      _live = false;
      if (!keepNotice) _notice = null;
    });
    final key = _cacheKey;
    try {
      if (!offline) {
        try {
          final results = await Future.wait([
            widget.api.request(
              'GET',
              _activePath,
              scopeHeaders: widget.headers,
            ),
            widget.api.request(
              'GET',
              _RegisterAction.open.path,
              scopeHeaders: widget.headers,
            ),
          ]);
          if (!_current) return;
          setState(() {
            _active = results.first as Json;
            _history = (results.last as List).cast<Json>();
            _live = true;
          });
          await _cache();
          return;
        } on ApiFailure catch (error) {
          if (!error.connectionFailure && (error.status ?? 0) < 500) {
            if (key != null && const {401, 403, 404}.contains(error.status)) {
              try {
                await SuiteReadCache.clear(key);
              } catch (_) {}
            }
            rethrow;
          }
        }
      }
      final saved = key == null
          ? null
          : (await SuiteReadCache.read(key))?.firstOrNull;
      if (!_current) return;
      if (saved == null) throw ApiFailure('Connect to load register sessions.');
      setState(() {
        _active = saved['active'] as Json?;
        _history = (saved['history'] as List).cast<Json>();
      });
    } catch (error) {
      if (_current) {
        setState(() {
          _active = null;
          _history = [];
          _confirmedClosing = null;
          _notice = '$error';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _prompt(_RegisterAction action) async {
    final sessionId = _session?['id'];
    final values = await showDialog<Json>(
      context: context,
      builder: (_) => _RegisterAmountDialog(
        action: action,
        sessionId: sessionId as int?,
        expectedCash: _active?['expected_cash'],
        currency: _active?['cash_currency'] as String?,
      ),
    );
    if (!_current || values == null || !_canWrite) return;
    await _send(action, values);
  }

  Future<void> _send(_RegisterAction action, Json data) async {
    if (!_current || !_canWrite) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    var sent = false;
    final key = _pendingKey;
    try {
      if (action == _RegisterAction.movement && _pending == null) {
        if (key != null) {
          await _storage.write(key: key, value: jsonEncode(data));
        }
        if (!_current) return;
        _pending = data;
      }
      sent = true;
      final result =
          await widget.api.request(
                'POST',
                action.path,
                data: data,
                scopeHeaders: widget.headers,
              )
              as Json;
      if (!_current) return;
      if (action == _RegisterAction.movement) {
        if (key != null) await _storage.delete(key: key);
        _pending = null;
      }
      if (!_current) return;
      setState(() {
        final sessionId = (result['session'] as Json?)?['id'];
        if (sessionId != null) {
          _history = [
            result,
            ..._history.where(
              (row) => (row['session'] as Json?)?['id'] != sessionId,
            ),
          ];
        }
        if (action == _RegisterAction.close) {
          _confirmedClosing = result;
          _active = {'session': null};
        } else {
          _confirmedClosing = null;
          _active = result;
        }
        _notice = switch (action) {
          _RegisterAction.open => 'POS session opened.',
          _RegisterAction.movement => 'Cash movement recorded.',
          _RegisterAction.close => 'Cashier closing posted.',
        };
      });
      await _cache();
    } catch (error) {
      if (_current) setState(() => _notice = '$error');
      if (action == _RegisterAction.movement &&
          error is ApiFailure &&
          const {400, 404, 422}.contains(error.status)) {
        try {
          if (key != null) await _storage.delete(key: key);
          _pending = null;
        } catch (_) {}
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (sent && _current) await _load(keepNotice: true);
  }

  Widget _amount(String label, Object? value, Object? currency) {
    final amount = num.tryParse('$value');
    return ListTile(
      dense: true,
      title: Text(label),
      trailing: Text(
        amount == null
            ? '—'
            : [currency, amount.toStringAsFixed(2)].nonNulls.join(' '),
      ),
    );
  }

  Widget _summary(Json snapshot) {
    final session = snapshot['session'] as Json?;
    final closing = snapshot['closing'] as Json?;
    final currency = snapshot['cash_currency'];
    return ExpansionTile(
      title: Text('${session?['session_number'] ?? 'Register session'}'),
      subtitle: Text(
        '${session?['register_name'] ?? 'POS register'} · ${session?['status'] ?? ''}',
      ),
      children: [
        if (session?['branch'] != null)
          ListTile(title: Text('${session!['branch']}')),
        _amount('Opening cash', session?['opening_cash'], currency),
        _amount('Cash sales', snapshot['cash_sales'], currency),
        _amount('Cash in', snapshot['cash_in'], currency),
        _amount('Cash out', snapshot['cash_out'], currency),
        _amount(
          'Expected cash',
          closing?['expected_cash'] ?? snapshot['expected_cash'],
          currency,
        ),
        if (closing != null) ...[
          _amount('Counted cash', closing['counted_cash'], currency),
          _amount('Variance', closing['variance'], currency),
        ],
        for (final movement
            in (snapshot['movements'] as List? ?? []).whereType<Json>())
          _amount(
            '${movement['movement_type'] == 'cash_out' ? 'Cash out' : 'Cash in'} · ${movement['reason'] ?? ''}',
            movement['amount'],
            currency,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) return const SizedBox.shrink();
    final active = _active;
    final session = _session;
    final closing = _confirmedClosing;
    final pending = _pending;
    return Scaffold(
      appBar: workspaceBar(SuiteArea.sales,
        title: const Text('POS Sessions'),
        actions: [
          IconButton(
            tooltip: 'Refresh register',
            onPressed: _busy
                ? null
                : () {
                    if (!_pendingReady) _restorePending();
                    _load();
                  },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_notice != null) Text(_notice!),
          if (!_live && active != null)
            const Text('Saved register sessions · offline'),
          if (active != null) ...[
            Text(
              session == null
                  ? 'No open session'
                  : '${session['session_number']}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (session != null) ...[
              _amount(
                'Expected cash',
                active['expected_cash'],
                active['cash_currency'],
              ),
              _amount(
                'Cash sales',
                active['cash_sales'],
                active['cash_currency'],
              ),
              Text('Sales count: ${active['sales_count'] ?? 0}'),
              if (_reconcile)
                const Text(
                  'Reconcile unassigned cash receipts before closing this register.',
                ),
            ],
          ],
          if (pending != null) ...[
            Text(
              '${pending['movement_type'] == 'cash_out' ? 'Cash out' : 'Cash in'} ${pending['amount']} awaiting confirmation.',
            ),
            OutlinedButton(
              onPressed: _canWrite
                  ? () => _send(_RegisterAction.movement, pending)
                  : null,
              child: const Text('Retry same cash movement'),
            ),
          ] else if (widget.canManage && active != null)
            Wrap(
              spacing: 8,
              children: [
                if (session == null)
                  FilledButton(
                    onPressed: _canWrite
                        ? () => _prompt(_RegisterAction.open)
                        : null,
                    child: const Text('Open Session'),
                  )
                else ...[
                  OutlinedButton(
                    onPressed: _canWrite && active['cash_intent_version'] == 119
                        ? () => _prompt(_RegisterAction.movement)
                        : null,
                    child: const Text('Record cash movement'),
                  ),
                  FilledButton(
                    onPressed:
                        _canWrite &&
                            !_reconcile &&
                            active['expected_cash'] != null
                        ? () => _prompt(_RegisterAction.close)
                        : null,
                    child: const Text('Close Session'),
                  ),
                ],
              ],
            ),
          const ListTile(title: Text('Session history')),
          if (closing != null &&
              !_history.any(
                (row) =>
                    row['session']?['id'] == closing['session']?['id'] &&
                    row['closing'] != null,
              ))
            _summary(closing),
          for (final row in _history) _summary(row),
        ],
      ),
    );
  }
}

class _RegisterAmountDialog extends StatefulWidget {
  const _RegisterAmountDialog({
    required this.action,
    required this.sessionId,
    this.expectedCash,
    this.currency,
  });

  final _RegisterAction action;
  final int? sessionId;
  final Object? expectedCash;
  final String? currency;

  @override
  State<_RegisterAmountDialog> createState() => _RegisterAmountDialogState();
}

class _RegisterAmountDialogState extends State<_RegisterAmountDialog> {
  var _amount = '';
  var _reason = '';
  var _branch = 'Main Branch';
  var _register = 'Main POS Register';
  var _type = 'cash_in';

  void _save() {
    final action = widget.action;
    Navigator.of(context).pop(switch (action) {
      _RegisterAction.open => {
        'branch': _branch.trim(),
        'register_name': _register.trim(),
        'opening_cash': _amount.trim(),
      },
      _RegisterAction.movement => {
        'session_id': widget.sessionId,
        'movement_type': _type,
        'amount': _amount.trim(),
        'reason': _reason.trim(),
        'request_key': const Uuid().v4(),
      },
      _RegisterAction.close => {
        'session_id': widget.sessionId,
        'counted_cash': _amount.trim(),
        'notes': _reason.trim(),
      },
    });
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.action;
    final amount = num.tryParse(_amount.trim());
    final valid =
        amount != null &&
        amount < 1e12 &&
        RegExp(r'^(?:\d+(?:\.\d{0,2})?|\.\d{1,2})$').hasMatch(_amount.trim()) &&
        (action != _RegisterAction.movement || amount > 0) &&
        (action != _RegisterAction.open ||
            _branch.trim().isNotEmpty && _register.trim().isNotEmpty);
    final expected = num.tryParse('${widget.expectedCash}');
    return AlertDialog(
      title: Text(action.label),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (action == _RegisterAction.open) ...[
              TextFormField(
                initialValue: _branch,
                onChanged: (value) => setState(() => _branch = value),
                decoration: const InputDecoration(labelText: 'Branch label'),
              ),
              TextFormField(
                initialValue: _register,
                onChanged: (value) => setState(() => _register = value),
                decoration: const InputDecoration(labelText: 'Register name'),
              ),
            ],
            if (action == _RegisterAction.movement)
              DropdownButtonFormField<String>(
                borderRadius: menuCorners,
                menuMaxHeight: 360,
                icon: const MenuChevron(),
                isExpanded: true,
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Movement'),
                items: const [
                  DropdownMenuItem(value: 'cash_in', child: Text('Cash in')),
                  DropdownMenuItem(value: 'cash_out', child: Text('Cash out')),
                ],
                onChanged: (value) => setState(() => _type = value!),
              ),
            TextField(
              onChanged: (value) => setState(() => _amount = value),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: widget.currency == null
                    ? action.amountLabel
                    : '${action.amountLabel} (${widget.currency})',
              ),
            ),
            if (action != _RegisterAction.open)
              TextField(
                onChanged: (value) => _reason = value,
                decoration: InputDecoration(
                  labelText: action == _RegisterAction.movement
                      ? 'Reason'
                      : 'Closing notes',
                ),
              ),
            if (action == _RegisterAction.close && expected != null) ...[
              Text('Expected cash: ${expected.toStringAsFixed(2)}'),
              if (valid)
                Text('Variance: ${(amount - expected).toStringAsFixed(2)}'),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: valid ? _save : null,
          child: Text(action.label),
        ),
      ],
    );
  }
}
