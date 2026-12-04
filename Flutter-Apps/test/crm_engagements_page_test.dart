import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/crm_engagements_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  final kinds = ValueVariant(CrmEngagementKind.values.toSet());

  testWidgets('CRM activity uses the shared permissions and API', (
    tester,
  ) async {
    final kind = kinds.currentValue!;
    final meeting = kind == CrmEngagementKind.meetings;
    var checkedAvailability = false;
    final writes = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          if (request.path == '/crm/engagements/permissions') {
            return response({
              kind.name: {'view': true, 'manage': true},
            });
          }
          if (request.path == '/crm/engagements/availability') {
            checkedAvailability = true;
            return response({'total': 1});
          }
          expect(request.path, kind.endpoint);
          if (request.method == 'GET') {
            return response({'items': [], 'pages': 0});
          }
          writes.add(request);
          return response({'id': 7}, 201);
        }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CrmEngagementsPage(api: api, kind: kind),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(meeting ? 'Schedule meeting' : 'Log call'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, meeting ? 'Title' : 'Phone number'),
      meeting ? 'Warehouse review' : '9876543210',
    );
    final save = find.text('Save to CRM');
    await tester.scrollUntilVisible(
      save,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    if (meeting) {
      expect(find.text('Overlapping meetings'), findsOneWidget);
      expect(writes, isEmpty);
      await tester.tap(find.text('Save anyway'));
      await tester.pumpAndSettle();
    }
    expect(checkedAvailability, meeting);
    expect(writes.single.method, 'POST');
    expect(writes.single.data[kind.dateField], endsWith('Z'));
    expect(
      writes.single.data[meeting ? 'title' : 'phone_number'],
      meeting ? 'Warehouse review' : '9876543210',
    );
    expect(find.text('Saved to CRM.'), findsOneWidget);
  }, variant: kinds);
}
