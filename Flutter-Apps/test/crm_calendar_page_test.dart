import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/crm_calendar_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets('Calendar schedules and edits a call through the shared API', (
    tester,
  ) async {
    final day = DateTime(2026, 11, 25);
    const calendar = '/crm/calendar';
    const calls = '/crm/calls';
    final requests = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests.add(request);
          return switch ((request.method, request.path)) {
            ('GET', calendar) => response({
              'items': [
                {
                  'id': 'calls:8',
                  'recordId': 8,
                  'source': 'calls',
                  'title': 'Existing callback',
                  'start': DateTime(2026, 11, 25, 9).toUtc().toIso8601String(),
                },
              ],
            }),
            ('GET', '/crm/engagements/permissions') => response({
              'calls': {'manage': true},
              'meetings': {'manage': false},
            }),
            ('GET', '/crm/calls/8') => response({
              'id': 8,
              'phone_number': '9876543210',
              'direction': 'Outbound',
            }),
            ('POST', calls) => response({'id': 10}, 201),
            ('PATCH', '/crm/calls/8') => response({'id': 8}),
            _ => throw StateError('Unexpected request ${request.path}'),
          };
        }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CrmCalendarPage(
          api: api,
          headers: const {'X-Suite-Branch': '6'},
          initialDate: day,
          allowCreate: true,
          allowEdit: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> saveCall(String phone) async {
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Phone number'),
        phone,
      );
      final save = find.text('Save to CRM');
      await tester.scrollUntilVisible(
        save,
        160,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(save);
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Create calendar item'));
    await tester.pumpAndSettle();
    expect(find.text('Schedule meeting'), findsNothing);
    await tester.tap(find.text('Log call'));
    await tester.pumpAndSettle();
    await saveCall('9123456789');
    final created = requests.singleWhere((request) => request.method == 'POST');
    expect(created.path, calls);
    expect(
      DateTime.parse(created.data['call_time'] as String).toLocal(),
      DateTime(2026, 11, 25, 10),
    );

    await tester.tap(find.text('Existing callback'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit call'));
    await tester.pumpAndSettle();
    expect(find.text('9876543210'), findsOneWidget);
    await saveCall('9876543299');
    final updated = requests.singleWhere(
      (request) => request.method == 'PATCH',
    );
    expect(updated.path, '/crm/calls/8');
    expect(updated.data['phone_number'], '9876543299');
    expect(requests.where((request) => request.path == calendar), hasLength(3));
    expect(
      requests.map((request) => request.headers['X-Suite-Branch']),
      everyElement('6'),
    );
  });
}
