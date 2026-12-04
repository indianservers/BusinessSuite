import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/crm_tickets_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets('Tickets create and update through the branch-scoped CRM API', (
    tester,
  ) async {
    final requests = <RequestOptions>[];
    Map<String, dynamic>? ticket;
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests.add(request);
          if (request.method != 'GET') {
            ticket = {
              'id': 42,
              ...?ticket,
              ...request.data as Map<String, dynamic>,
            };
            return response(ticket!);
          }
          if (request.path.endsWith('/42')) return response(ticket!);
          return response({
            'items': [?ticket],
            'pages': 1,
          });
        }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CrmTicketsPage(
          api: api,
          headers: const {'X-Suite-Branch': '6'},
          cacheScope: null,
          offline: false,
          canCreate: true,
          canEdit: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create ticket'));
    await tester.pumpAndSettle();
    final subject = find.widgetWithText(TextFormField, 'Subject');
    await tester.enterText(subject, 'Replacement required');
    final save = find.text('Save ticket');
    final formScroll = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(save, 200, scrollable: formScroll);
    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replacement required'));
    await tester.pumpAndSettle();
    await tester.enterText(subject, 'Replacement approved');
    await tester.scrollUntilVisible(save, 200, scrollable: formScroll);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resolved').last);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    final writes = requests
        .where((request) => request.method != 'GET')
        .toList();
    expect(writes.map((request) => request.method), ['POST', 'PATCH']);
    expect(writes.map((request) => request.path), [
      '/crm/tickets',
      '/crm/tickets/42',
    ]);
    expect(writes.first.data['ticket_number'], startsWith('TCK-'));
    expect(writes.last.data['subject'], 'Replacement approved');
    expect(writes.last.data['status'], 'Resolved');
    expect(
      requests.map((request) => request.headers['X-Suite-Branch']),
      everyElement('6'),
    );
    expect(find.text('Replacement approved'), findsOneWidget);
  });
}
