import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/inventory_movement_products_page.dart';
import 'package:business_suite_mobile/features/inventory_stock_movement_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets(
    'Delivery Notes filters stock and opens the shared delivery form',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      final searches = <Object?>[];
      final api = ApiClient(
        baseUrl: 'https://example.test/api/v1',
        store: MemoryStore(),
        transport: Dio()
          ..httpClientAdapter = FakeAdapter((request) async {
            if (request.path == '/srm/inventory/items') {
              searches.add(request.queryParameters['search']);
              return response({
                'items': [
                  {
                    'id': 7,
                    'item_name': 'Shipping boxes',
                    'sku': 'BOX',
                    'active': true,
                  },
                  {
                    'id': 8,
                    'item_name': 'Retired boxes',
                    'sku': 'OLD',
                    'active': false,
                  },
                ],
              });
            }
            expect(request.path, '/srm/inventory/warehouses');
            expect(request.headers['X-Suite-Branch'], '3');
            return response({
              'items': [
                {'id': 4, 'warehouse_name': 'Warehouse Main'},
              ],
            });
          }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: InventoryMovementProductsPage(
            api: api,
            cacheScope: '["https://example.test/api/v1",7,8]',
            headers: const {'X-Suite-Branch': '3'},
            mode: InventoryMovementMode.delivery,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Retired boxes'), findsNothing);
      await tester.enterText(find.byType(TextField), 'BOX');
      await tester.tap(find.byTooltip('Search stock items'));
      await tester.pumpAndSettle();
      expect(searches, [null, 'BOX']);
      await tester.tap(find.text('Shipping boxes'));
      await tester.pumpAndSettle();
      expect(find.text('Delivery note'), findsOneWidget);
      expect(find.text('Movement date'), findsOneWidget);
      expect(find.text('Post delivery note'), findsOneWidget);
    },
  );
}
