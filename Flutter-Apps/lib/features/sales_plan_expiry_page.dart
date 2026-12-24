import 'dart:convert';

import 'package:flutter/material.dart';
import '../workspace_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';
import 'crm_follow_ups_page.dart';
import 'sales_customer_360_page.dart';

class SalesPlanExpiryPage extends StatefulWidget {
  const SalesPlanExpiryPage({
    super.key,
    required this.api,
    required this.headers,
    required this.scope,
    required this.offline,
    this.source = 'srm',
  });

  final ApiClient api;
  final Map<String, String> headers;
  final String? scope;
  final bool offline;
  final String source;

  @override
  State<SalesPlanExpiryPage> createState() => _SalesPlanExpiryPageState();
}

class _SalesPlanExpiryPageState extends State<SalesPlanExpiryPage> {
  static const _path = '/customer-plans/expiry-report';
  String _kind = 'membership';
  String _period = 'two_weeks';
  DateTimeRange? _range;
  int _page = 1;
  late bool _offline = widget.offline;
  late var _report = _load();
  Json? _saved;
  int _generation = 0;

  String _day(DateTime date) => date.toIso8601String().split('T').first;

  Future<({Json? record, bool live})> _load() {
    final generation = ++_generation;
    _saved = null;
    final range = _period == 'custom' ? _range : null;
    final query = <String, dynamic>{
      'source': widget.source,
      'kind': _kind,
      'period': _period,
      'page': _page,
      if (range != null) ...{
        'start': _day(range.start),
        'end': _day(range.end),
      },
    };
    final prefix =
        '${widget.scope}:$_path:${widget.headers['X-Suite-Branch'] ?? ''}:'
        '${widget.source == 'srm' ? '' : '${widget.source}:'}';
    final report = loadCrmDetail(
      api: widget.api,
      path: _path,
      scope: widget.scope,
      cacheKey: widget.scope == null ? null : '$prefix${jsonEncode(query)}',
      headers: widget.headers,
      query: query,
      offline: _offline,
      project: (data) => data,
      onCached: (record) {
        if (mounted && generation == _generation) {
          setState(() => _saved = record);
        }
      },
      onUnavailable: () {
        if (mounted && generation == _generation) _offline = true;
      },
      clearDeniedSnapshots: widget.scope == null
          ? null
          : () => clearCrmDetailSnapshots(prefix),
    );
    report.ignore(); // FutureBuilder renders failures on repaint.
    return report;
  }

  void _changePage(int page) => setState(() {
    _page = page;
    _report = _load();
  });

  Future<void> _selectPeriod(String period) async {
    if (period == 'custom') {
      final range = await showDateRangePicker(
        context: context,
        firstDate: DateTime(1900),
        lastDate: DateTime(2200),
        initialDateRange: _range,
        helpText: 'Expiry dates',
      );
      if (!mounted || range == null) return;
      _range = range;
    }
    setState(() {
      _period = period;
      _page = 1;
      _report = _load();
    });
  }

  void _openCustomer(int id, bool offline) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SalesCustomer360Page(
        api: widget.api,
        customerId: id,
        scopeHeaders: widget.headers,
        cacheScope: widget.scope,
        source: widget.source,
        offline: offline,
      ),
    ),
  );

  Future<void> _previewMessage(Json row, String channel) async {
    final revision = widget.api.sessionRevision;
    final label = channel == 'sms' ? 'SMS' : 'WhatsApp';
    final preview = widget.api
        .request(
          'POST',
          '$_path/${row['id']}/message',
          scopeHeaders: widget.headers,
          query: {'source': widget.source, 'kind': _kind},
          data: {'channel': channel},
        )
        .then<({Json? record, ApiFailure? error})>(
          (response) => (record: response as Json, error: null),
          onError: (Object error) {
            if (error is ApiFailure) return (record: null, error: error);
            throw error;
          },
        );
    String? edited;
    String? launchError;
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => FutureBuilder(
          future: preview,
          builder: (context, snapshot) {
            final data = snapshot.data?.record;
            final error = snapshot.error ?? snapshot.data?.error;
            final phone = data?['destination']?.toString() ?? '';
            final body = edited ?? data?['body']?.toString() ?? '';
            final validPhone = RegExp(r'^\+?[0-9]{7,15}$').hasMatch(phone);
            final current = revision == widget.api.sessionRevision;
            return AlertDialog(
              title: Text('$label renewal message'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!current)
                      const Text('Your session changed. Reopen this message.')
                    else if (error != null)
                      Text('$error')
                    else if (data == null)
                      const LinearProgressIndicator()
                    else if (!validPhone)
                      const Text('The customer phone number is invalid.')
                    else ...[
                      Text('To $phone'),
                      TextFormField(
                        initialValue: body,
                        maxLines: 4,
                        maxLength: 1000,
                        decoration: const InputDecoration(labelText: 'Message'),
                        onChanged: (value) => update(() => edited = value),
                      ),
                      if (launchError != null) Text(launchError!),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('Close'),
                ),
                if (current && validPhone && body.trim().isNotEmpty)
                  FilledButton(
                    onPressed: () async {
                      if (revision != widget.api.sessionRevision) return;
                      final uri = channel == 'sms'
                          ? Uri(
                              scheme: 'sms',
                              path: phone,
                              query: 'body=${Uri.encodeComponent(body)}',
                            )
                          : Uri.https(
                              'wa.me',
                              '/${phone.replaceFirst('+', '')}',
                              {'text': body},
                            );
                      try {
                        if (await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        ))
                          return;
                      } catch (_) {
                        // Some devices have no handler for the selected channel.
                      }
                      if (dialog.mounted)
                        update(
                          () => launchError =
                              'Could not open $label on this device.',
                        );
                    },
                    child: Text('Open $label'),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _setReminder(Json row) async {
    final kind = _kind;
    final revision = widget.api.sessionRevision;
    final form = GlobalKey<FormState>();
    var lead = 14;
    var saving = false;
    String? error;
    final scheduled = await showDialog<Json>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => PopScope(
          canPop: !saving,
          child: AlertDialog(
            title: const Text('Set expiry reminder'),
            content: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${row['customer']} · ${row[kind]} · ${row['expiry']}'),
                  TextFormField(
                    initialValue: '14',
                    enabled: !saving,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Days before expiry',
                    ),
                    validator: (value) {
                      final days = int.tryParse(value?.trim() ?? '');
                      return days == null || days < 0 || days > 365
                          ? 'Enter a whole number from 0 to 365'
                          : null;
                    },
                    onSaved: (value) => lead = int.parse(value!.trim()),
                  ),
                  if (error != null) Text(error!),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialog),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (!form.currentState!.validate() ||
                            revision != widget.api.sessionRevision)
                          return;
                        form.currentState!.save();
                        update(() {
                          saving = true;
                          error = null;
                        });
                        try {
                          final result =
                              await widget.api.request(
                                    'POST',
                                    '$_path/${row['id']}/reminder',
                                    scopeHeaders: widget.headers,
                                    query: {
                                      'source': widget.source,
                                      'kind': kind,
                                    },
                                    data: {'lead_days': lead},
                                  )
                                  as Json;
                          if (dialog.mounted &&
                              revision == widget.api.sessionRevision) {
                            Navigator.pop(dialog, result);
                          }
                        } on ApiFailure catch (failure) {
                          if (dialog.mounted)
                            update(() {
                              saving = false;
                              error = failure.message;
                            });
                        }
                      },
                child: const Text('Save reminder'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || scheduled == null || revision != widget.api.sessionRevision)
      return;
    final time = DateTime.tryParse('${scheduled['remind_at']}');
    final date = time == null
        ? null
        : MaterialLocalizations.of(context).formatMediumDate(time.toLocal());
    final id = scheduled['id'];
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          date == null ? 'Reminder saved.' : 'Reminder saved for $date.',
        ),
        action: id is int
            ? SnackBarAction(
                label: 'View reminder',
                onPressed: () {
                  if (!mounted || revision != widget.api.sessionRevision)
                    return;
                  showFollowUpDetail(
                    context,
                    api: widget.api,
                    headers: widget.headers,
                    summary: {
                      'id': id,
                      'title': 'Expiry reminder',
                      'customer_name': row['customer'],
                    },
                    cacheScope: widget.scope,
                    offline: false,
                  );
                },
              )
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.sales,
      title: Text(
        _kind == 'membership'
            ? 'Membership Expiry Report'
            : 'Subscription Expiry Report',
      ),
      actions: [
        IconButton(
          tooltip: 'Reminders',
          icon: const Icon(Icons.notifications_outlined),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => CrmFollowUpsPage(
                api: widget.api,
                headers: widget.headers,
                cacheScope: widget.scope,
                offline: _offline,
                canEdit: false,
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Refresh expiry report',
          onPressed: () => setState(() {
            _offline = false;
            _report = _load();
          }),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder(
      future: _report,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final data = loading ? _saved : snapshot.data?.record;
        final live = !loading && snapshot.data?.live == true;
        final items = (data?['items'] as List? ?? const []).whereType<Json>();
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<String>(
              borderRadius: menuCorners,
              menuMaxHeight: 360,
              icon: const MenuChevron(),
              isExpanded: true,
              initialValue: _kind,
              decoration: const InputDecoration(labelText: 'Plan type'),
              items: const [
                DropdownMenuItem(
                  value: 'membership',
                  child: Text('Memberships'),
                ),
                DropdownMenuItem(
                  value: 'subscription',
                  child: Text('Subscriptions'),
                ),
              ],
              onChanged: (kind) {
                if (kind == null || kind == _kind) return;
                setState(() {
                  _kind = kind;
                  _page = 1;
                  _report = _load();
                });
              },
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final (period, label) in const [
                  ('two_weeks', 'Next 2 weeks'),
                  ('two_months', 'Next 2 months'),
                  ('custom', 'Custom range'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: _period == period,
                    onSelected: (_) => _selectPeriod(period),
                  ),
              ],
            ),
            if (loading) const LinearProgressIndicator(),
            if (!loading && snapshot.hasError)
              SuiteNotice('${snapshot.error}',icon:Icons.info_outline)
            else if (data != null) ...[
              if (!live) const ListTile(title: Text('Saved expiry report')),
              Text('${data['start']} to ${data['end']}, inclusive'),
              if (items.isEmpty)
                const ListTile(
                  title: Text('No plans expire in this date range.'),
                ),
              for (final row in items)
                Card(
                  child: Column(
                    children: [
                      ListTile(
                        title: Text('${row['customer']}'),
                        subtitle: Text(
                          '${row[_kind]} · ${row['number']}\nExpires ${row['expiry']} · ${row['status']}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: row['customer_id'] is int
                            ? () => _openCustomer(
                                row['customer_id'] as int,
                                !live,
                              )
                            : null,
                      ),
                      if (live && row['id'] is int && row['has_phone'] == true)
                        Wrap(
                          spacing: 8,
                          children: [
                            TextButton(
                              onPressed: () => _previewMessage(row, 'sms'),
                              child: const Text('SMS'),
                            ),
                            TextButton(
                              onPressed: () => _previewMessage(row, 'whatsapp'),
                              child: const Text('WhatsApp'),
                            ),
                          ],
                        ),
                      if (live &&
                          data['can_remind'] == true &&
                          row['id'] is int &&
                          row['expiry'] is String &&
                          data['today'] is String &&
                          (row['expiry'] as String).compareTo(
                                data['today'] as String,
                              ) >=
                              0)
                        TextButton(
                          onPressed: () => _setReminder(row),
                          child: const Text('Set reminder'),
                        ),
                    ],
                  ),
                ),
              if (!loading && (_page > 1 || data['has_more'] == true))
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton(
                      onPressed: _page > 1
                          ? () => _changePage(_page - 1)
                          : null,
                      child: const Text('Previous'),
                    ),
                    Text('Page $_page'),
                    OutlinedButton(
                      onPressed: data['has_more'] == true && _page < 10000
                          ? () => _changePage(_page + 1)
                          : null,
                      child: const Text('Next'),
                    ),
                  ],
                ),
            ] else if (!loading)
              const SuiteNotice('No saved expiry report for this view.',icon:Icons.cloud_off_outlined, hint:'Connect and refresh to load the latest data.'),
          ],
        );
      },
    ),
  );
}
