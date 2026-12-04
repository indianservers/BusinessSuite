import 'dart:convert';

import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/core/inventory_stock_receipts.dart';
import 'package:business_suite_mobile/features/inventory_pending_movements_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets(
    'Stock queue shows scoped entries and syncs the original request',
    (tester) async {
      const base = 'https://example.test/api/v1';
      final receipts = InventoryStockReceipts('["$base",4,7]');
      final other = InventoryStockReceipts('["$base",4,9]');
      String movement(int product, {String? error}) => jsonEncode({
        'id': 'original-request',
        'queuedBranch': '3',
        'payload': {
          'product_id': product,
          'warehouse_id': 4,
          'movement_type': 'delivery_note',
          'quantity': '2',
        },
        'error': ?error,
      });
      FlutterSecureStorage.setMockInitialValues({
        receipts.key('3', 12): movement(12),
        receipts.key('3', 13): movement(13, error: 'Insufficient stock'),
        other.key('3', 14): movement(14),
      });
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      final requests = <RequestOptions>[];
      final api = ApiClient(
        baseUrl: base,
        store: MemoryStore(),
        transport: Dio()
          ..httpClientAdapter = FakeAdapter((request) async {
            requests.add(request);
            return response({}, 201);
          }),
      );
      await api.acceptTokens({'access_token': 'qa', 'refresh_token': 'qa'});
      await tester.pumpWidget(
        MaterialApp(
          home: InventoryPendingMovementsPage(api: api, receipts: receipts),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Delivery note · Item #12'), findsOneWidget);
      expect(find.textContaining('Insufficient stock'), findsOneWidget);
      expect(find.text('Delivery note · Item #14'), findsNothing);
      await tester.tap(find.text('Sync queued movements'));
      await tester.pumpAndSettle();
      expect(
        requests.single.headers['X-Offline-Operation'],
        'original-request',
      );
      expect(requests.single.headers['X-Suite-Branch'], '3');
      expect(requests.single.headers['X-Suite-Organization'], '7');
      expect(find.text('Delivery note · Item #12'), findsNothing);
      expect(find.text('Delivery note · Item #13'), findsOneWidget);
    },
  );
}
