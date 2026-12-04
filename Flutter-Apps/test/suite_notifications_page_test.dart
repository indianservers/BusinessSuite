import 'dart:convert';

import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/suite_notifications_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore;

void main() {
  testWidgets('Saved notifications open without sending read receipts', (
    tester,
  ) async {
    const sqlite = MethodChannel('com.tekartik.sqflite');
    final messenger = tester.binding.defaultBinaryMessenger;
    const scope = 'account-snapshot-test';
    databaseFactory = databaseFactorySqflitePlugin;
    messenger.setMockMethodCallHandler(sqlite, (call) async {
      switch (call.method) {
        case 'getDatabasesPath':
          return '/test';
        case 'openDatabase':
          return {'id': 1};
        case 'execute':
          return null;
        case 'query':
          final arguments = call.arguments as Map;
          if ((arguments['sql'] as String).toUpperCase().contains(
            'USER_VERSION',
          )) {
            return [
              {'user_version': 3},
            ];
          }
          expect(
            (arguments['arguments'] as List).first,
            '$scope:/notifications/:false:1',
          );
          return [
            {
              'saved_at': DateTime.now().millisecondsSinceEpoch,
              'rows': jsonEncode([
                {
                  'pages': 1,
                  'items': [
                    {
                      'id': 9,
                      'title': 'Saved notice',
                      'message': 'QA details',
                      'is_read': false,
                    },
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
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((_) async {
          fail('Offline notifications must not contact the server');
        }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SuiteNotificationsPage(
          api: api,
          cacheScope: scope,
          offline: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Saved notifications · offline'), findsOneWidget);
    final markAll = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == 'Mark all as read',
    );
    expect(tester.widget<IconButton>(markAll).onPressed, isNull);
    await tester.tap(find.text('Saved notice'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('QA details'),
      ),
      findsOneWidget,
    );
  });
}
