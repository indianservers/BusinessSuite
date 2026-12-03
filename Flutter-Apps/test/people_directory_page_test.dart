import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/people_directory_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets('People directory searches across pages and opens memberships', (
    tester,
  ) async {
    final pages = <int>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          expect(request.path, '/users/directory');
          final page = request.queryParameters['page'] as int;
          pages.add(page);
          expect(request.queryParameters['page_size'], 200);
          return response({
            'total': 201,
            'items': [
              if (page == 1)
                for (var id = 1; id <= 200; id++)
                  {
                    'id': id,
                    'name': 'Staff $id',
                    'email': 'staff$id@example.test',
                    'role': 'Employee',
                    'is_active': true,
                    'workspace_ids': [],
                  },
              if (page == 2)
                {
                  'id': 201,
                  'name': 'Asha Rao',
                  'email': 'asha@example.test',
                  'role': 'Manager',
                  'is_active': true,
                  'workspace_ids': [3],
                  'work_categories': ['Operations'],
                },
            ],
            'workspaces': [
              {'id': 3, 'name': 'Warehouse'},
            ],
            'teams': [
              {
                'id': 5,
                'name': 'Inventory',
                'workspace_id': 3,
                'member_ids': [201],
              },
            ],
          });
        }),
    );

    await tester.pumpWidget(MaterialApp(home: PeopleDirectoryPage(api: api)));
    await tester.pumpAndSettle();
    expect(pages, [1, 2]);
    await tester.enterText(find.byType(TextField), 'asha@example.test');
    await tester.pumpAndSettle();
    expect(find.text('1 of 201 users'), findsOneWidget);
    await tester.tap(find.text('Asha Rao'));
    await tester.pumpAndSettle();
    expect(find.text('Operations'), findsOneWidget);
    expect(find.text('Warehouse'), findsOneWidget);
    expect(find.text('Inventory'), findsOneWidget);
  });
}
