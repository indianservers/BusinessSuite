import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/pos_returns_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets('POS return retries the saved request after reopening', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final writes = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          if (request.path == '/srm/pos/return-sales') {
            return response({
              'items': [
                {
                  'id': 12,
                  'order_number': 'POS-12',
                  'lines': [
                    {
                      'id': 13,
                      'description': 'Paper',
                      'returnable_quantity': 2,
                      'product_id': 4,
                    },
                  ],
                },
              ],
            });
          }
          expect(request.path, '/srm/pos/returns');
          if (request.method == 'GET') return response({'items': []});
          writes.add(request);
          return writes.length == 1
              ? response({'detail': 'Response interrupted'}, 503)
              : response({
                  'id': 15,
                  'return_number': 'RET-15',
                  'refund_amount': 25,
                }, 201);
        }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PosReturnsPage(
          api: api,
          canCreate: true,
          scope: 'pos-returns-qa',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create return'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('POS-12'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paper · 2 returnable').last);
    await tester.pumpAndSettle();
    final create = find.text('Create return');
    await tester.scrollUntilVisible(
      create,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.textContaining('Response interrupted'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(create);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry same return'));
    await tester.pumpAndSettle();

    expect(writes, hasLength(2));
    expect(
      writes.last.headers['X-Offline-Operation'],
      writes.first.headers['X-Offline-Operation'],
    );
    expect(writes.last.data, writes.first.data);
    expect(writes.last.data['lines'], [
      {
        'sales_order_line_id': 13,
        'product_id': 4,
        'quantity': '1',
        'condition': 'sellable',
        'restock': true,
      },
    ]);
    expect(find.text('RET-15'), findsOneWidget);
  });
}
