import 'dart:async';
import 'dart:convert';

import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/crm_engagements_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets('Saved calls render during refresh and clear on denial', (
    tester,
  ) async {
    const sqlite = MethodChannel('com.tekartik.sqflite');
    final messenger = tester.binding.defaultBinaryMessenger;
    databaseFactory = databaseFactorySqflitePlugin;
    var cleared = false;
    messenger.setMockMethodCallHandler(sqlite, (call) async {
      switch (call.method) {
        case 'getDatabasesPath':
          return '/test';
        case 'openDatabase':
          return {'id': 1};
        case 'execute':
          return null;
        case 'update':
          cleared = true;
          return 1;
        case 'query':
          final arguments = call.arguments as Map;
          if ((arguments['sql'] as String).toUpperCase().contains(
            'USER_VERSION',
          )) {
            return [
              {'user_version': 3},
            ];
          }
          return [
            {
              'saved_at': DateTime.now().millisecondsSinceEpoch,
              'rows': jsonEncode([
                {
                  'items': [
                    {'id': 9, 'title': 'Warehouse call'},
                  ],
                },
              ]),
            },
          ];
        default:
          fail('Unexpected SQLite method ${call.method}');
      }
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(sqlite, null);
      databaseFactory = null;
    });

    final pending = Completer<ResponseBody>();
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()..httpClientAdapter = FakeAdapter((_) => pending.future),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CrmEngagementsPage(
          api: api,
          kind: CrmEngagementKind.calls,
          cacheScope: 'activity-refresh-test',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Warehouse call'), findsOneWidget);
    expect(find.text('Saved activities · refreshing'), findsOneWidget);
    expect(find.text('Log call'), findsNothing);

    pending.complete(response({'detail': 'Access denied'}, 403));
    await tester.pumpAndSettle();
    expect(find.text('Warehouse call'), findsNothing);
    expect(cleared, isTrue);
  });

  final kinds = ValueVariant(CrmEngagementKind.values.toSet());

  testWidgets('CRM activity uses the shared permissions and API', (
    tester,
  ) async {
    final kind = kinds.currentValue!;
    final meeting = kind == CrmEngagementKind.meetings;
    var checkedAvailability = false;
    final writes = <RequestOptions>[];
    final followUps = <RequestOptions>[];
    final reads = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          if (request.path == '/crm/engagements/permissions') {
            return response({
              kind.name: {'view': true, 'manage': true},
            });
          }
          if (request.path == '/crm/engagements/availability') {
            checkedAvailability = true;
            return response({'total': 1});
          }
          if (request.path == '/crm/leads') {
            return response({
              'items': [
                {'id': 42, 'name': 'Warehouse lead'},
              ],
            });
          }
          if (request.path == '/crm/leads/42') {
            expect(request.headers['X-Suite-Branch'], '6');
            return response({'id': 42, 'full_name': 'Warehouse lead'});
          }
          if (request.path == '/crm/engagements/${kind.name}/7/follow-up') {
            followUps.add(request);
            return response({'id': 8}, 201);
          }
          expect(request.path, kind.endpoint);
          if (request.method == 'GET') {
            reads.add(request);
            return response({
              'items': [
                if (writes.isNotEmpty)
                  {'id': 7, 'title': 'Warehouse activity', 'lead_id': 42},
              ],
              'pages': 1,
            });
          }
          writes.add(request);
          return response({'id': 7}, 201);
        }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CrmEngagementsPage(
          api: api,
          kind: kind,
          canCreateFollowUp: true,
          userId: 42,
          headers: const {'X-Suite-Branch': '6'},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(meeting ? 'Schedule meeting' : 'Log call'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, meeting ? 'Title' : 'Phone number'),
      meeting ? 'Warehouse review' : '9876543210',
    );
    if (!meeting) {
      await tester.tap(find.text('Outbound'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Missed').last);
      await tester.pumpAndSettle();
    }
    final save = find.text('Save to CRM');
    final link = find.text('Related record');
    await tester.scrollUntilVisible(
      link,
      140,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(link);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Warehouse lead'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      save,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    if (meeting) {
      expect(find.text('Overlapping meetings'), findsOneWidget);
      expect(writes, isEmpty);
      await tester.tap(find.text('Save anyway'));
      await tester.pumpAndSettle();
    }
    expect(checkedAvailability, meeting);
    expect(writes.single.method, 'POST');
    expect(writes.single.data['lead_id'], 42);
    expect(writes.single.data[kind.dateField], endsWith('Z'));
    if (!meeting) expect(writes.single.data['direction'], 'Missed');
    expect(
      writes.single.data[meeting ? 'title' : 'phone_number'],
      meeting ? 'Warehouse review' : '9876543210',
    );
    expect(find.text('Saved to CRM.'), findsOneWidget);
    await tester.tap(find.text('Warehouse activity'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lead'));
    await tester.pumpAndSettle();
    expect(find.text('Warehouse lead'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Warehouse activity'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create follow-up task'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose due date and time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save follow-up'));
    await tester.pumpAndSettle();
    expect(followUps.single.method, 'POST');
    expect(followUps.single.data['title'], 'Follow up: Warehouse activity');
    expect(followUps.single.data['due'], endsWith('Z'));
    expect(find.text('Follow-up task saved.'), findsOneWidget);
    await tester.tap(find.text('Activity filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Any time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Today').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    final filter = meeting ? 'Scheduled' : 'Missed';
    await tester.tap(find.text(filter).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assigned to me'));
    await tester.pumpAndSettle();
    final query = reads.last.queryParameters;
    expect(query['activity_view'], 'today');
    expect(query['local_day_start'], endsWith('Z'));
    expect(query['local_day_end'], endsWith('Z'));
    expect(query[meeting ? 'status' : 'direction'], filter);
    expect(query['owner_id'], 42);
  }, variant: kinds);
}
