import 'dart:convert';

import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/employee_categories_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore;

void main() {
  testWidgets('Categories save a versioned hierarchy and service assignments', (
    tester,
  ) async {
    final requests = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests.add(request);
          if (request.path == '/branches/context') {
            return ResponseBody.fromString(
              jsonEncode({
                'branches': [
                  {
                    'id': 4,
                    'name': 'Main branch',
                    'is_active': true,
                    'can_write': true,
                  },
                ],
              }),
              200,
              headers: {
                Headers.contentTypeHeader: [Headers.jsonContentType],
              },
            );
          }
          if (request.path == '/access/services/employee-category-services') {
            expect(request.headers['X-Suite-Branch'], '4');
            expect(request.queryParameters['page'], 1);
            return ResponseBody.fromString(
              jsonEncode({
                'pages': 1,
                'items': [
                  {
                    'id': 12,
                    'name': 'Inventory consultation',
                    'code': 'INV-C',
                    'category_ids': ['operations'],
                    'revision': 7,
                  },
                ],
              }),
              200,
              headers: {
                Headers.contentTypeHeader: [Headers.jsonContentType],
              },
            );
          }
          expect(request.path, '/access/services/employee-categories');
          final payload = request.data as Map?;
          return ResponseBody.fromString(
            jsonEncode({
              'version': request.method == 'GET' ? 3 : 4,
              'can_manage': true,
              'categories':
                  payload?['categories'] ??
                  [
                    {
                      'id': 'operations',
                      'name': 'Operations',
                      'active': true,
                      'children': [],
                      'legacy': true,
                    },
                  ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        }),
    );
    await tester.pumpWidget(
      MaterialApp(home: EmployeeCategoriesPage(api: api)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Operations'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add subcategory'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Warehouse');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Services for Warehouse'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Main branch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inventory consultation'));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save HRMS categories'));
    await tester.pumpAndSettle();

    expect(requests.map((request) => request.method), [
      'GET',
      'GET',
      'GET',
      'PUT',
    ]);
    expect(requests.last.headers['X-Suite-Branch'], '4');
    final payload = requests.last.data as Map;
    expect(payload['version'], 3);
    final category = (payload['categories'] as List).single as Map;
    expect(category.containsKey('legacy'), isFalse);
    final child = (category['children'] as List).single as Map;
    expect(child['name'], 'Warehouse');
    expect((payload['service_links'] as List).single, {
      'service_id': 12,
      'category_ids': [child['id']],
      'expected_revision': 7,
    });
    expect(find.text('Employee categories saved.'), findsOneWidget);
  });
}
