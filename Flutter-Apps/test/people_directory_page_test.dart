import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/people_directory_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets('People directory searches across pages and opens memberships', (
    tester,
  ) async {
    final pages = <int>[];
    final writes = <RequestOptions>[];
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          const membership = '/project-management/people-management';
          if (request.path == '$membership/201') {
            return response({
              'status': 'active',
              'permissions': {'memberships': true},
              'workspaces': [
                {'workspace_id': 3},
              ],
              'projects': [],
            });
          }
          if (request.path == '$membership/options') {
            return response({
              'workspaces': [
                {'id': 3, 'name': 'Warehouse'},
                {'id': 4, 'name': 'Dispatch'},
              ],
              'projects': [
                {'id': 9, 'name': 'Stocktake', 'project_key': 'STK'},
              ],
            });
          }
          if (request.path == '$membership/memberships/bulk') {
            writes.add(request);
            return response({
              'warnings': ['Review project access with the owner.'],
            });
          }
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

    Future<void> open() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          home: PeopleDirectoryPage(api: api, cacheScope: 'directory-qa'),
        ),
      );
      await tester.pumpAndSettle();
    }

    await open();
    await tester.pumpAndSettle();
    expect(pages, [1, 2]);
    await tester.enterText(find.byType(TextField), 'asha@example.test');
    await tester.pumpAndSettle();
    expect(find.text('1 of 201 users'), findsOneWidget);
    await tester.tap(find.text('Saved directory views'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save current filters'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'View name'),
      'Warehouse managers',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await open();
    await tester.tap(find.text('Saved directory views'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Warehouse managers'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 201 users'), findsOneWidget);
    await tester.tap(find.text('Asha Rao'));
    await tester.pumpAndSettle();
    expect(find.text('Operations'), findsOneWidget);
    expect(find.text('Warehouse'), findsOneWidget);
    expect(find.text('Inventory'), findsOneWidget);
    final add = find.text('Add to workspace / project');
    await tester.scrollUntilVisible(
      add,
      120,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.text('Warehouse'), findsNothing);
    await tester.tap(find.text('Dispatch'));
    await tester.tap(find.text('Stocktake'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Reason'),
      'Warehouse handover',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add memberships'));
    await tester.pumpAndSettle();
    expect(writes.single.method, 'POST');
    expect(writes.single.data, {
      'user_ids': [201],
      'workspace_ids': [4],
      'project_ids': [9],
      'role': 'Member',
      'reason': 'Warehouse handover',
    });
    expect(find.text('Review project access with the owner.'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(pages, [1, 2, 1, 2, 1, 2]);
  });
}
