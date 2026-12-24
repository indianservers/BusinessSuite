import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/api_client.dart';
import '../core/crm_detail_snapshot.dart';
import '../core/models.dart';

class CrmSalesFunnelPage extends StatefulWidget {
  const CrmSalesFunnelPage({
    super.key,
    required this.api,
    required this.headers,
    required this.scope,
    required this.offline,
  });

  final ApiClient api;
  final Map<String, String> headers;
  final String? scope;
  final bool offline;

  @override
  State<CrmSalesFunnelPage> createState() => _CrmSalesFunnelPageState();
}

class _CrmSalesFunnelPageState extends State<CrmSalesFunnelPage> {
  static const _columns = {
    'stage': 'Stage',
    'count': 'Count',
    'amount': 'Amount',
    'conversionRate': 'Conversion rate',
    'stageToStageRate': 'Stage-to-stage rate',
  };
  late var _report = _load(widget.offline);
  bool _exporting = false;
  Json? _saved;
  int _generation = 0;

  Future<({Json? record, bool live})> _load(bool offline) {
    final generation = ++_generation;
    final report = loadCrmDetail(
      api: widget.api,
      path: '/crm/funnel',
      scope: widget.scope,
      headers: widget.headers,
      offline: offline,
      project: (record) => record,
      onCached: (record) {
        if (mounted && generation == _generation) {
          setState(() => _saved = record);
        }
      },
    );
    report.ignore(); // FutureBuilder displays errors on the next frame.
    return report;
  }

  String _csvCell(Object? value) {
    var cell = value?.toString() ?? '';
    if (value is String && RegExp(r'^\s*[=+@\-\t\r\n]').hasMatch(cell)) {
      cell = "'$cell";
    }
    return '"${cell.replaceAll('"', '""')}"';
  }

  Future<void> _export(List<Json> rows) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final csv = [
        _columns.keys.join(','),
        for (final row in rows)
          _columns.keys.map((key) => _csvCell(row[key])).join(','),
      ].join('\r\n');
      await FilePicker.saveFile(
        fileName: 'crm-sales-funnel.csv',
        bytes: Uint8List.fromList(utf8.encode(csv)),
        mimeType: 'text/csv',
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the funnel export.')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  int _count(Json row) => int.tryParse('${row['count']}') ?? 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: workspaceBar(SuiteArea.crm,
      title: const Text('Sales Funnel'),
      actions: [
        IconButton(
          tooltip: 'Refresh sales funnel',
          onPressed: () => setState(() {
            _saved = null;
            _report = _load(false);
          }),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder(
      future: _report,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final record = loading ? _saved : snapshot.data?.record;
        final rows = (record?['items'] as List? ?? const [])
            .whereType<Json>()
            .toList();
        final maxCount = rows.fold(
          0,
          (max, row) => _count(row) > max ? _count(row) : max,
        );
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (loading) const LinearProgressIndicator(),
            if (!loading && snapshot.hasError)
              SuiteNotice('${snapshot.error}',icon:Icons.info_outline)
            else if (record != null) ...[
              if (loading || snapshot.data?.live == false)
                const ListTile(title: Text('Saved sales funnel')),
              if (rows.isNotEmpty) ...[
                if (!loading)
                  OutlinedButton.icon(
                    onPressed: _exporting ? null : () => _export(rows),
                    icon: const Icon(Icons.download),
                    label: const Text('Export funnel'),
                  ),
                ExpansionTile(
                  title: const Text('Conversion chart'),
                  children: [
                    for (final row in rows)
                      ListTile(
                        title: Text('${row['stage']}'),
                        trailing: Text('${_count(row)}'),
                        subtitle: LinearProgressIndicator(
                          value: maxCount == 0
                              ? 0
                              : (_count(row) / maxCount).clamp(0.0, 1.0),
                        ),
                      ),
                  ],
                ),
                Text(
                  'Funnel Details',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                for (final row in rows)
                  ListTile(
                    title: Text('${row['stage']}'),
                    trailing: Text('${_count(row)}'),
                    subtitle: Text(
                      [
                        if (row['amount'] != null) 'Amount ${row['amount']}',
                        if (row['conversionRate'] != null)
                          'Conversion ${row['conversionRate']}%',
                        if (row['stageToStageRate'] != null)
                          'From previous stage ${row['stageToStageRate']}%',
                      ].join(' · '),
                    ),
                  ),
              ] else
                const SuiteNotice('No funnel stages in this report.', icon: Icons.inbox_outlined),
            ] else if (!loading)
              const SuiteNotice('No saved sales funnel.', icon: Icons.cloud_off_outlined, hint: 'Connect and refresh to load the latest data.'),
          ],
        );
      },
    ),
  );
}
