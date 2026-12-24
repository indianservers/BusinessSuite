import 'package:business_suite_mobile/app_controller.dart';
import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/core/models.dart';
import 'package:business_suite_mobile/main.dart';
import 'package:business_suite_mobile/suite_theme.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() => registerNavigationChecks();

void registerNavigationChecks({bool device = false}) {
  for (final size
      in device
          ? [null]
          : [
              const Size(360, 797),
              const Size(797, 360),
              const Size(320, 640),
            ]) {
    testWidgets('Task search and module tools at ${size ?? "device size"}', (
      tester,
    ) async {
      if (size != null) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        FlutterSecureStorage.setMockInitialValues({});
      }
      final canCreate = device || size?.width == 360;
      final dio = Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          return switch (request.path) {
            '/access/me' => response({
              'companyId': 7,
              'companyName': 'Meridian Trading',
              'grants': {
                for (final key in [
                  'srm',
                  'power_apps',
                  'crm',
                  'hrms',
                  'project_management',
                  'fam',
                ])
                  key: {'enabled': true},
              },
            }),
            '/notifications/unread-count' => response({'unread': 0}),
            '/access/launcher-preferences' => response({
              'favorites': ['crm'],
            }),
            _ => response([]),
          };
        });
      final api = ApiClient(
        baseUrl: 'https://example.test/api/v1',
        store: MemoryStore(),
        transport: dio,
      );
      await api.acceptTokens({'access_token': 'test', 'refresh_token': 'test'});
      final controller = AppController(api, suiteLogin: true)
        ..loading = false
        ..user = SessionUser.fromJson({
          'id': 2,
          'email': 'demo@example.test',
          if (canCreate)
            'role': {
              'permissions': [
                {'name': 'crm_manage'},
                {'name': 'srm_manage'},
              ],
            },
        });
      await tester.pumpWidget(BusinessSuiteApp(controller: controller));
      await tester.pumpAndSettle();
      for (final label in ['New lead', 'New sales order']) {
        final shortcut = find.widgetWithText(ActionChip, label);
        if (canCreate) {
          await tester.ensureVisible(shortcut);
          await tester.pumpAndSettle();
          await tester.tap(shortcut);
          await tester.pumpAndSettle();
          expect(find.widgetWithText(AppBar, label), findsOneWidget);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        } else {
          expect(shortcut, findsNothing);
        }
      }
      await tester.scrollUntilVisible(
        find.byType(TextField),
        -160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'payslips');
      await tester.pumpAndSettle();
      expect(find.text('AI HRMS'), findsOneWidget);
      expect(find.text('VyaparaCRM'), findsNothing);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('VyaparaCRM'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('VyaparaCRM'));
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.text('Tools'))).colorScheme.primary,
        isNot(suitePurple),
      );
      await tester.tap(find.text('Tools'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Search tools'),
        'calendar',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Calendar'));
      await tester.pumpAndSettle();
      expect(find.text('CRM Calendar'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tools'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Search tools'),
        'deals',
      );
      await tester.pumpAndSettle();
      if (device) {
        await tester.tap(find.widgetWithText(ListTile, 'Deals'));
      } else {
        await tester.testTextInput.receiveAction(TextInputAction.search);
      }
      await tester.pumpAndSettle();
      expect(find.text('Search tools'), findsNothing);
      expect(find.text('Deals'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        Theme.of(
          tester.element(find.text('Business Suite')),
        ).colorScheme.primary,
        suitePurple,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    });
  }
}
