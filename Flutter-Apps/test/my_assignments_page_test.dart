import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/my_assignments_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets('Assignment progress and review use the shared PMS workflow', (
    tester,
  ) async {
    final writes = <RequestOptions>[];
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          if (request.path == '/project-management/work/submissions') {
            expect(request.queryParameters, {'task_id': 7, 'page': 1});
            return response({
              'total': 1,
              'items': [
                {
                  'id': 8,
                  'version': 1,
                  'status': 'Needs Revision',
                  'raw_score': 6,
                  'maximum_score': 10,
                  'feedback':
                      '<!--suite-richtext:v1--><p>Count aisle two &amp; attach totals.</p>',
                  'files': [19],
                },
              ],
            });
          }
          if (request.method == 'GET') {
            expect(request.path, '/project-management/work/assignments');
            expect(request.queryParameters['page'], 1);
            return response({
              'total': 1,
              'items': [
                {
                  'id': 7,
                  'title': 'Count warehouse stock',
                  'status': 'Assigned',
                  'progress': 0,
                },
              ],
            });
          }
          writes.add(request);
          return response({});
        }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MyAssignmentsPage(
          api: api,
          canExecute: true,
          cacheScope: 'assignment-qa',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Count warehouse stock'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Progress %'), '45');
    await tester.enterText(
      find.widgetWithText(TextField, 'Work notes'),
      'Counted the first aisle.',
    );
    final saveLocal = find.text('Save on device');
    await tester.scrollUntilVisible(
      saveLocal,
      130,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(saveLocal);
    await tester.pumpAndSettle();
    await tester.tap(saveLocal);
    await tester.pumpAndSettle();
    expect(writes, isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Count warehouse stock'));
    await tester.pumpAndSettle();
    expect(find.text('Counted the first aisle.'), findsOneWidget);
    expect(find.text('45'), findsOneWidget);
    await tester.tap(find.text('Save Progress'));
    await tester.pumpAndSettle();
    expect(writes.single.path, '/project-management/work/tasks/7/progress');
    expect(writes.single.data, {
      'progress_percent': 45,
      'notes': 'Counted the first aisle.',
    });
    expect(find.text('Local draft saved on this device.'), findsNothing);

    final submit = find.text('Submit for Review');
    await tester.scrollUntilVisible(
      submit,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(writes.last.path, '/project-management/work/tasks/7/submissions');
    expect(writes.last.data, {
      'notes': 'Counted the first aisle.',
      'links': [],
      'files': [],
      'draft': false,
      'confirmed': true,
    });
    expect(find.text('In Review'), findsOneWidget);
    await tester.tap(find.text('Submission and Review History'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Version 1 · Needs Revision'));
    await tester.pumpAndSettle();
    expect(find.text('Score 6 / 10'), findsOneWidget);
    expect(find.text('Count aisle two & attach totals.'), findsOneWidget);
    expect(find.text('Save evidence #19'), findsOneWidget);
  });
}
