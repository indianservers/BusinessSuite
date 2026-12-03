import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/my_assignments_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets('Assignment progress and review use the shared PMS workflow', (
    tester,
  ) async {
    final writes = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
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
      MaterialApp(home: MyAssignmentsPage(api: api, canExecute: true)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Count warehouse stock'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Progress %'), '45');
    await tester.enterText(
      find.widgetWithText(TextField, 'Work notes'),
      'Counted the first aisle.',
    );
    await tester.tap(find.text('Save Progress'));
    await tester.pumpAndSettle();
    expect(writes.single.path, '/project-management/work/tasks/7/progress');
    expect(writes.single.data, {
      'progress_percent': 45,
      'notes': 'Counted the first aisle.',
    });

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
  });
}
