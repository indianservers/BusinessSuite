import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/pos_sessions_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets(
    'Cashier opens, retries cash once, and closes the same register',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      final writes = <RequestOptions>[];
      var opened = false;
      var closed = false;
      var reconciled = false;
      var movementCalls = 0;
      Map<String, dynamic> session() => {
        'session': {
          'id': 7,
          'session_number': 'POS-7',
          'opening_cash': 100,
          'status': closed ? 'closed' : 'open',
        },
        'cash_intent_version': 119,
        'cash_currency': 'INR',
        'expected_cash': movementCalls > 0 ? 110 : 100,
        'reconciliation_required': !reconciled,
        if (closed)
          'closing': {
            'counted_cash': 108,
            'expected_cash': 110,
            'variance': -2,
          },
      };
      final api = ApiClient(
        baseUrl: 'https://example.test/api/v1',
        store: MemoryStore(),
        transport: Dio()
          ..httpClientAdapter = FakeAdapter((request) async {
            expect(request.headers['X-Suite-Branch'], '4');
            if (request.method == 'GET') {
              return switch (request.path) {
                '/srm/pos/sessions/active' => response(
                  opened && !closed ? session() : {'session': null},
                ),
                '/srm/pos/sessions' => response([if (opened) session()]),
                _ => fail('Unexpected request ${request.path}'),
              };
            }
            writes.add(request);
            switch (request.path) {
              case '/srm/pos/sessions':
                opened = true;
                return response(session(), 201);
              case '/srm/pos/cash-movements':
                movementCalls++;
                return movementCalls == 1
                    ? response({'detail': 'Cash result interrupted'}, 503)
                    : response(session(), 201);
              case '/srm/pos/cashier-closing':
                closed = true;
                return response(session(), 201);
              default:
                fail('Unexpected request ${request.path}');
            }
          }),
      );
      Future<void> open() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          MaterialApp(
            home: PosSessionsPage(
              api: api,
              canManage: true,
              cacheScope: 'register-qa',
              headers: const {'X-Suite-Branch': '4'},
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> fill(String label, String value) async {
        await tester.enterText(find.widgetWithText(TextField, label), value);
        await tester.pumpAndSettle();
      }

      Future<void> confirm(String label) async {
        await tester.tap(find.widgetWithText(FilledButton, label).last);
        await tester.pumpAndSettle();
      }

      await open();
      await tester.tap(find.text('Open Session'));
      await tester.pumpAndSettle();
      await fill('Opening cash', '100');
      await confirm('Open Session');
      expect(find.text('POS session opened.'), findsOneWidget);
      final close = find.widgetWithText(FilledButton, 'Close Session');
      expect(tester.widget<FilledButton>(close).onPressed, isNull);

      await tester.tap(find.text('Record cash movement'));
      await tester.pumpAndSettle();
      await fill('Cash amount (INR)', '10');
      await fill('Reason', 'Change float');
      await confirm('Record cash movement');
      expect(find.textContaining('Cash result interrupted'), findsOneWidget);

      await open();
      await tester.tap(find.text('Retry same cash movement'));
      await tester.pumpAndSettle();
      expect(writes[1].data, writes[2].data);
      expect(writes[2].data['request_key'], isNotEmpty);
      expect(writes[2].data['session_id'], 7);
      expect(find.text('Cash movement recorded.'), findsOneWidget);

      reconciled = true;
      await tester.tap(find.byTooltip('Refresh register'));
      await tester.pumpAndSettle();
      await tester.tap(close);
      await tester.pumpAndSettle();
      await fill('Counted cash (INR)', '108');
      expect(find.text('Variance: -2.00'), findsOneWidget);
      await confirm('Close Session');
      expect(writes.last.data, {
        'session_id': 7,
        'counted_cash': '108',
        'notes': '',
      });
      expect(find.text('Cashier closing posted.'), findsOneWidget);
      expect(find.text('No open session'), findsOneWidget);
    },
  );
}
