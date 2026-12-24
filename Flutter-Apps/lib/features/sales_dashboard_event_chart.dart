import 'package:flutter/material.dart';
import '../workspace_ui.dart';

import '../core/models.dart';

class SalesDashboardEventChart extends StatefulWidget {
  const SalesDashboardEventChart({super.key, required this.events});

  final List<Json> events;

  @override
  State<SalesDashboardEventChart> createState() =>
      _SalesDashboardEventChartState();
}

class _SalesDashboardEventChartState extends State<SalesDashboardEventChart> {
  static const _pageSize = 25;
  String? _currency;
  String? _eventType;
  int _visible = _pageSize;

  double? _amount(Json event) {
    final value = double.tryParse('${event['amount']}');
    return value != null && value.isFinite ? value : null;
  }

  @override
  Widget build(BuildContext context) {
    final currencies = widget.events
        .map((event) => '${event['currency'] ?? 'Unknown'}')
        .toSet();
    final types = widget.events
        .map((event) => '${event['event_type'] ?? 'Unknown'}')
        .toSet();
    final currency = currencies.contains(_currency)
        ? _currency
        : currencies.firstOrNull;
    final type = types.contains(_eventType) ? _eventType : types.firstOrNull;
    final events =
        widget.events
            .where(
              (event) =>
                  '${event['currency'] ?? 'Unknown'}' == currency &&
                  '${event['event_type'] ?? 'Unknown'}' == type,
            )
            .toList()
          ..sort(
            (a, b) => '${a['date'] ?? ''}'.compareTo('${b['date'] ?? ''}'),
          );
    final maximum = events.fold<double>(0, (result, event) {
      final amount = _amount(event)?.abs() ?? 0;
      return amount > result ? amount : result;
    });
    if (currencies.isEmpty)
      return const SuiteNotice('No commercial events.', icon: Icons.inbox_outlined);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          borderRadius: menuCorners,
          menuMaxHeight: 360,
          icon: const MenuChevron(),
          key: ValueKey(('currency', currency)),
          initialValue: currency,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Event currency'),
          items: [
            for (final value in currencies)
              DropdownMenuItem(value: value, child: Text(value)),
          ],
          onChanged: (value) => setState(() {
            _currency = value;
            _visible = _pageSize;
          }),
        ),
        DropdownButtonFormField<String>(
          borderRadius: menuCorners,
          menuMaxHeight: 360,
          icon: const MenuChevron(),
          key: ValueKey(('event', type)),
          initialValue: type,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Event type'),
          items: [
            for (final value in types)
              DropdownMenuItem(
                value: value,
                child: Text(value.replaceAll('_', ' ')),
              ),
          ],
          onChanged: (value) => setState(() {
            _eventType = value;
            _visible = _pageSize;
          }),
        ),
        const SizedBox(height: 12),
        const Text(
          'Bar lengths show absolute amounts. Labels show signed amounts.',
        ),
        if (events.isEmpty)
          const SuiteNotice('No events for this currency and type.', icon: Icons.inbox_outlined),
        for (final event in events.take(_visible))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${event['date'] ?? 'Date unavailable'} · $currency ${event['amount'] ?? '—'}',
                ),
                if (_amount(event) case final double amount)
                  ExcludeSemantics(
                    child: LinearProgressIndicator(
                      value: maximum == 0 ? 0 : amount.abs() / maximum,
                      minHeight: 8,
                    ),
                  ),
              ],
            ),
          ),
        if (events.length > _visible)
          TextButton(
            onPressed: () => setState(() => _visible += _pageSize),
            child: Text('Show more events ($_visible of ${events.length})'),
          ),
      ],
    );
  }
}
