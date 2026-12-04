import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/core/crm_ticket_drafts.dart';
import 'package:business_suite_mobile/features/crm_tickets_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets(
    'Rejected tickets can be corrected without changing their number',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      const scope = 'ticket-correction-test';
      const headers = {'X-Suite-Branch': '6'};
      const number = 'TCK-CORRECTION';
      final drafts = CrmTicketDrafts(scope);
      final posts = <Map<String, dynamic>>[];
      final api = ApiClient(
        baseUrl: 'https://example.test/api/v1',
        store: MemoryStore(),
        transport: Dio()
          ..httpClientAdapter = FakeAdapter((request) async {
            if (request.method == 'POST') {
              posts.add(request.data as Map<String, dynamic>);
              if (posts.length == 1) {
                return response({'detail': 'Correct the subject'}, 422);
              }
              return response({'id': 42, ...posts.last}, 201);
            }
            return response({
              'items': [
                if (posts.length > 1) {'id': 42, ...posts.last},
              ],
            });
          }),
      );
      await tester.runAsync(() async {
        await drafts.save({
          'ticket_number': number,
          'subject': 'Needs correction',
          'contact_id': 12,
        }, headers);
        await drafts.sync(api, branch: '6');
      });
      await tester.pumpWidget(
        MaterialApp(
          home: CrmTicketsPage(
            api: api,
            headers: headers,
            cacheScope: scope,
            offline: true,
            canCreate: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 pending ticket'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Needs correction'));
      await tester.pumpAndSettle();
      expect(find.text('Correct the subject'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Subject'),
        'Corrected request',
      );
      final save = find.text('Save ticket');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('Correct the subject'), findsNothing);
      await tester.tap(find.text('Sync tickets'));
      await tester.pumpAndSettle();
      expect(find.text('1 pending ticket'), findsNothing);
      expect(find.text('Corrected request'), findsOneWidget);
      expect(posts.map((ticket) => ticket['ticket_number']), [number, number]);
      expect(posts.last['contact_id'], 12);
    },
  );
}
