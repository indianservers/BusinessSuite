import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/people_membership_removal_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets('Removal requires handover and a fresh impact preview', (
    tester,
  ) async {
    var previews = 0;
    final writes = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          const base = '/project-management/people-management';
          if (request.path == '$base/8/preview') {
            previews++;
            expect(request.queryParameters, {'project_id': 5});
            return response({
              'version': 'preview-$previews',
              'tasks': [
                {'id': 100, 'title': 'Verify stock count'},
              ],
            });
          }
          if (request.path == '$base/directory') {
            expect(request.queryParameters, {
              'project_id': 5,
              'status': 'active',
            });
            return response({
              'items': [
                {'id': 9, 'name': 'Mira Rao', 'email': 'mira@example.test'},
              ],
            });
          }
          expect(request.path, '$base/8/actions');
          writes.add(request);
          return writes.length == 1
              ? response({'detail': 'Assignments changed'}, 409)
              : response({'message': 'Membership removed'});
        }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<bool>(
                  builder: (_) => PeopleMembershipRemovalPage(
                    api: api,
                    person: {'id': 8, 'name': 'Asha Rao'},
                    membership: {'project_id': 5, 'name': 'Stocktake'},
                    isWorkspace: false,
                  ),
                ),
              ),
              child: const Text('Review removal'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Review removal'));
    await tester.pumpAndSettle();
    expect(find.text('Verify stock count'), findsOneWidget);
    final apply = find.widgetWithText(
      FilledButton,
      'Remove project membership',
    );
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await tester.enterText(
      find.widgetWithText(TextField, 'Removal reason'),
      'Warehouse handover',
    );

    Future<void> chooseReplacement() async {
      await tester.tap(find.byType(DropdownButtonFormField<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mira Rao · mira@example.test').last);
      await tester.pumpAndSettle();
    }

    await chooseReplacement();
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(find.textContaining('Assignments changed'), findsOneWidget);
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await tester.tap(find.text('Refresh impact preview'));
    await tester.pumpAndSettle();
    await chooseReplacement();
    await tester.tap(apply);
    await tester.pumpAndSettle();

    expect(writes.map((request) => request.data['preview_version']), [
      'preview-1',
      'preview-2',
    ]);
    expect(writes.last.data, {
      'action': 'remove_project',
      'project_id': 5,
      'replacement_user_id': 9,
      'reason': 'Warehouse handover',
      'preview_version': 'preview-2',
    });
    expect(find.text('Review removal'), findsOneWidget);
  });
}
