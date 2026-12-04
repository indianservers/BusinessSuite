import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/crm_tickets_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets('An offline ticket survives reopening and reconciles a replay', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final posts = <Map<String, dynamic>>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          if (request.method == 'POST') {
            posts.add(request.data as Map<String, dynamic>);
            return response({'detail': 'Duplicate ticket number'}, 409);
          }
          return response({
            'items': [
              {'id': 42, ...posts.single},
            ],
          });
        }),
    );
    Future<void> reopen() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          home: CrmTicketsPage(
            api: api,
            headers: const {'X-Suite-Branch': '6'},
            cacheScope: 'ticket-queue-test',
            offline: true,
            canCreate: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await reopen();
    await tester.tap(find.text('Create ticket offline'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Subject'),
      'Saved without a connection',
    );
    final save = find.text('Save ticket');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(posts, isEmpty);
    await reopen();
    expect(find.text('1 pending ticket'), findsOneWidget);
    await tester.tap(find.text('Sync tickets'));
    await tester.pumpAndSettle();
    expect(posts.single['subject'], 'Saved without a connection');
    expect(find.text('1 pending ticket'), findsNothing);
    expect(find.text('Saved without a connection'), findsOneWidget);
  });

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
          if (request.path == '/crm/contacts') {
            return response({
              'items': [
                {'id': 8, 'full_name': 'Warehouse contact'},
              ],
            });
          }
          if (request.path == '/crm/companies') {
            return response({
              'items': [
                {'id': 12, 'name': 'Warehouse company'},
              ],
            });
          }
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
    final formScroll = find
        .descendant(
          of: find.byType(SingleChildScrollView),
          matching: find.byType(Scrollable),
        )
        .first;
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
    final due = find.text('Next follow-up');
    await tester.scrollUntilVisible(due, 120, scrollable: formScroll);
    await tester.tap(due);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    for (final (label, name) in const [
      ('Contact', 'Warehouse contact'),
      ('Company', 'Warehouse company'),
    ]) {
      final field = find.text(label);
      await tester.scrollUntilVisible(field, 120, scrollable: formScroll);
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(find.text(name), findsOneWidget);
    }
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(save, 120, scrollable: formScroll);
    await Scrollable.ensureVisible(tester.element(save), alignment: 0.5);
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
    expect(writes.last.data['contact_id'], 8);
    expect(writes.last.data['company_id'], 12);
    final today = DateTime.now();
    expect(
      writes.last.data['due_date'],
      DateTime.utc(today.year, today.month, today.day).toIso8601String(),
    );
    expect(
      requests.map((request) => request.headers['X-Suite-Branch']),
      everyElement('6'),
    );
    expect(find.text('Replacement approved'), findsOneWidget);
    await tester.tap(find.text('Replacement approved'));
    await tester.pumpAndSettle();
    final clear = find.byTooltip('Clear follow-up date');
    await tester.scrollUntilVisible(clear, 120, scrollable: formScroll);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(find.text('No date set'), findsOneWidget);
    final company = find.text('Company');
    await tester.scrollUntilVisible(company, 120, scrollable: formScroll);
    await tester.tap(company);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove link'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(save, 120, scrollable: formScroll);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      requests.where((request) => request.method == 'PATCH').last.data,
      containsPair('due_date', null),
    );
    final updated = requests
        .where((request) => request.method == 'PATCH')
        .last
        .data;
    expect(updated, containsPair('company_id', null));
    expect(updated, isNot(contains('contact_id')));
  });
}
