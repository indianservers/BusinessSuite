import 'dart:async';
import 'dart:convert';

import 'package:business_suite_mobile/app_controller.dart';
import 'package:business_suite_mobile/suite_theme.dart';
import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/core/crm_detail_snapshot.dart';
import 'package:business_suite_mobile/core/crm_offline_edits.dart';
import 'package:business_suite_mobile/core/crm_ticket_drafts.dart';
import 'package:business_suite_mobile/core/inventory_offline_creates.dart';
import 'package:business_suite_mobile/core/inventory_stock_receipts.dart';
import 'package:business_suite_mobile/core/models.dart';
import 'package:business_suite_mobile/core/notes_offline_cache.dart';
import 'package:business_suite_mobile/core/sales_order_drafts.dart';
import 'package:business_suite_mobile/core/suite_read_cache.dart';
import 'package:business_suite_mobile/features/crm_calendar_page.dart';
import 'package:business_suite_mobile/features/crm_engagements_page.dart';
import 'package:business_suite_mobile/features/crm_lead_page.dart';
import 'package:business_suite_mobile/features/sales_contract_page.dart';
import 'package:business_suite_mobile/features/sales_billing_plan_page.dart';
import 'package:business_suite_mobile/features/crm_contact_page.dart';
import 'package:business_suite_mobile/features/crm_customer_page.dart';
import 'package:business_suite_mobile/features/crm_task_page.dart';
import 'package:business_suite_mobile/features/crm_tickets_page.dart';
import 'package:business_suite_mobile/features/crm_deal_page.dart';
import 'package:business_suite_mobile/features/crm_quotation_page.dart';
import 'package:business_suite_mobile/features/crm_pipeline_page.dart';
import 'package:business_suite_mobile/features/inventory_purchase_order_form.dart';
import 'package:business_suite_mobile/features/gst_invoice_page.dart';
import 'package:business_suite_mobile/features/finance_vouchers_page.dart';
import 'package:business_suite_mobile/features/gst_collections_page.dart';
import 'package:business_suite_mobile/features/inventory_drafts_page.dart';
import 'package:business_suite_mobile/features/inventory_stock_movement_page.dart';
import 'package:business_suite_mobile/features/my_attendance_page.dart';
import 'package:business_suite_mobile/features/my_assignments_page.dart';
import 'package:business_suite_mobile/features/employee_categories_page.dart';
import 'package:business_suite_mobile/features/my_leave_page.dart';
import 'package:business_suite_mobile/features/my_payslips_page.dart';
import 'package:business_suite_mobile/features/notes_page.dart';
import 'package:business_suite_mobile/features/payment_requests_page.dart';
import 'package:business_suite_mobile/features/people_directory_page.dart';
import 'package:business_suite_mobile/features/pos_returns_page.dart';
import 'package:business_suite_mobile/features/pos_sessions_page.dart';
import 'package:business_suite_mobile/features/sales_order_page.dart';
import 'package:business_suite_mobile/features/sales_order_drafts_page.dart';
import 'package:business_suite_mobile/features/suite_dashboard.dart';
import 'package:business_suite_mobile/main.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../test/api_client_test.dart' show FakeAdapter, MemoryStore, response;

Widget _testApp({required Widget home, GlobalKey<NavigatorState>? navigatorKey}) =>
    MaterialApp(
      navigatorKey: navigatorKey,
      theme: suiteTheme(),
      debugShowCheckedModeBanner: false,
      home: home,
    );

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android queues and syncs inventory barcode and HSN edits', (tester) async {
    final base = 'https://inventory-identifiers-${DateTime.now().microsecondsSinceEpoch}.example.test/api/v1';
    const branch = {'X-Suite-Branch': '3'};
    const path = '/srm/inventory/items/12';
    final scope = jsonEncode([base, 8, 9]);
    final requests = <RequestOptions>[];
    final product = <String, dynamic>{
      'id': 12, 'item_name': 'Packaging', 'sku': 'PACK', 'barcode': 'OLD',
      'hsn_code': '4819', 'updated_at': '2026-12-05T00:00:00Z',
    };
    var connected = true;
    final api = ApiClient(
      baseUrl: base,
      store: MemoryStore(),
      transport: Dio()..httpClientAdapter = FakeAdapter((request) async {
        requests.add(request);
        if (!connected) throw StateError('Unexpected offline request ${request.path}');
        if (request.path == '/branches/context') {
          return response({'branches': [{'id': 3, 'name': 'Main', 'can_write': true, 'is_active': true}]});
        }
        expectSync(request.path, path);
        if (request.method == 'PUT') product.addAll(request.data as Json);
        return response(product);
      }),
    );
    await api.acceptTokens({'access_token': 'device-qa', 'refresh_token': 'qa'});
    Future<void> open({required bool offline}) async {
      await tester.pumpWidget(_testApp(home: InventoryProductPage(
        api: api, summary: const {'id': 12}, offline: offline, canEditProduct: true,
        cacheScope: scope, scopeHeaders: branch,
      )));
      await tester.pumpAndSettle();
    }

    Future<void> waitFor(Finder finder) async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(finder, findsOneWidget, reason: 'Requests: ${requests.map((r) => r.path)}. '
          'Screen: ${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data)}');
    }
    await open(offline: false);
    await waitFor(find.text('Packaging'));
    await flushCrmDetailWrite('$scope:$path:3');
    expect((await SuiteReadCache.read('$scope:$path:3'))?.single['barcode'], 'OLD');
    await InventoryOfflineCreates(scope).writableBranches(api);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    connected = false;
    final count = requests.length;
    await open(offline: true);
    await waitFor(find.text('Packaging'));
    final edit = find.text('Edit product details');
    await waitFor(edit);
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    for (final (label, value) in [('Barcode', '000123'), ('HSN code', '')]) {
      final field = find.widgetWithText(TextFormField, label);
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save edit offline'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await open(offline: true);
    await waitFor(find.textContaining('Barcode: 000123'));
    expect(find.textContaining('HSN code: Cleared'), findsOneWidget);
    expect(requests, hasLength(count));
    connected = true;
    await tester.tap(find.text('Sync now'));
    await tester.pumpAndSettle();
    final update = requests.singleWhere((request) => request.method == 'PUT');
    expect(update.data, {
      'barcode': '000123', 'hsn_code': null, 'expected_updated_at': '2026-12-05T00:00:00Z',
    });
    expect(update.headers['X-Suite-Branch'], '3');
    expect(update.headers['X-Offline-Operation'], isNotEmpty);
    expect(await InventoryOfflineCreates(scope).entries(), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Android launcher shows seven applications and opens Settings', (
    tester,
  ) async {
    const grants = [
      'srm',
      'power_apps',
      'hrms',
      'crm',
      'project_management',
      'fam',
    ];
    var settingsRequests = 0;
    var settingsStatus = 200;
    final api = ApiClient(
      baseUrl: 'https://launcher-${DateTime.now().microsecondsSinceEpoch}.example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()..httpClientAdapter = FakeAdapter((request) async {
        if (request.path == '/access/settings') settingsRequests++;
        return switch (request.path) {
          '/access/me' => response({
            'companyId': 82,
            'companyName': 'Launcher QA',
            'grants': {for (final key in grants) key: {'enabled': true}},
          }),
          '/access/launcher-preferences' => response({'favorites': []}),
          '/notifications/unread-count' => response({'unread': 0}),
          '/access/settings' when settingsStatus != 200 =>
            response({}, settingsStatus),
          '/access/settings' => response({
            'companyName': 'Launcher QA',
            'options': [{'id': 'account', 'title': 'Account security'}],
          }),
          _ => throw StateError('Unexpected request ${request.path}'),
        };
      }),
    );
    await api.acceptTokens({'access_token': 'device-qa', 'refresh_token': 'qa'});
    final controller = AppController(api, suiteLogin: true)
      ..user = SessionUser.fromJson({'id': 992, 'email': 'launcher@example.test'})
      ..loading = false;
    addTearDown(controller.dispose);
    await tester.pumpWidget(BusinessSuiteApp(controller: controller));
    await tester.pumpAndSettle();
    expect(find.text('Your applications (7)'), findsOneWidget);
    for (final entry in {
      'Appointments': LucideIcons.calendarDays,
      'Power Apps': LucideIcons.zap,
      'AI HRMS': LucideIcons.users,
      'VyaparaCRM': LucideIcons.users,
      'KaryaFlow PMS': LucideIcons.listChecks,
      'Sales & POS': LucideIcons.shoppingCart,
      'Finance & Accounting': LucideIcons.chartNoAxesColumnIncreasing,
    }.entries) {
      final tile = find.widgetWithText(Card, entry.key);
      await tester.scrollUntilVisible(
        tile,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.descendant(of: tile, matching: find.byIcon(entry.value)),
        findsOneWidget,
      );
    }
    expect(find.byTooltip('Notifications'), findsOneWidget);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text(api.dio.options.baseUrl), findsOneWidget);
    expect(find.text('Account security'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.offline = true;
    await tester.pumpWidget(BusinessSuiteApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Saved workspace settings'), findsOneWidget);
    expect(tester.widget<ListTile>(find.widgetWithText(ListTile, 'Account security')).onTap, isNull);
    expect(settingsRequests, 1);
    settingsStatus = 503;
    final refresh = find.byTooltip('Refresh workspace settings');
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(settingsRequests, 2);
    expect(find.text('Saved workspace settings'), findsOneWidget);
    settingsStatus = 200;
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(settingsRequests, 3);
    expect(find.text('Saved workspace settings'), findsNothing);
    expect(
      tester.widget<ListTile>(find.widgetWithText(ListTile, 'Account security')).onTap,
      isNotNull,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Saved workspace settings'), findsOneWidget);
    settingsStatus = 403;
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(find.text('Could not load workspace settings'), findsOneWidget);
    expect(find.text('Account security'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('No saved workspace settings'), findsOneWidget);
    expect(find.text('Account security'), findsNothing);
    expect(settingsRequests, 4);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Android creates CRM sales targets and reads saved performance offline', (tester) async {
    const identity = {'id': 984, 'email': 'targets@example.test'};
    var online = true;
    var targetsAvailable = true;
    Completer<ResponseBody>? lostAnalysisRefresh;
    var salesPerformanceStatus = 200;
    Json? target;
    final requests = <RequestOptions>[];
    final writes = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://crm-targets-${DateTime.now().microsecondsSinceEpoch}.example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()..httpClientAdapter = FakeAdapter((request) async {
        requests.add(request);
        if (!online) throw StateError('Unexpected offline request ${request.path}');
        if (request.path == '/crm/targets' && request.method == 'POST') {
          writes.add(request);
          final created = target ??= {'id': 38, ...request.data as Json};
          return writes.length == 1
              ? response({'detail': 'Temporary failure'}, 503)
              : response(created, 201);
        }
        return switch (request.path) {
          '/access/me' => response({
            'companyId': 35,
            'managed': true,
            'grants': {'crm': {
              'enabled': true, 'permissions': ['crm_view', 'crm_targets_manage'],
              'actions': ['view', 'create'],
            }},
          }),
          '/access/launcher-preferences' => response({'favorites': []}),
          '/notifications/unread-count' => response({'unread': 0}),
          '/crm/lead-management/leads' => response({'items': [], 'total': 0}),
          '/crm/dashboard' => response({'period_statistics': {'leads_created': 7}}),
          '/crm/targets' when !targetsAvailable => response({}, 503),
          '/customer-plans/expiry-report' => response({
            'start': '2026-12-05', 'end': '2026-12-19',
            'items': [{
              'id': 4, 'customer_id': 987, 'customer': 'CRM renewal customer',
              'membership': 'CRM plan', 'number': 'CRM-4',
              'expiry': '2026-12-15', 'status': 'active',
            }],
          }),
          '/record-360/company/987' => response({'name': 'CRM renewal customer'}),
          '/crm/lost-analysis' when lostAnalysisRefresh != null =>
            await lostAnalysisRefresh.future,
          '/crm/lost-analysis' => response({
            'summary': {'lostDeals': 1, 'lostAmount': 350},
            'lostReasonBreakdown': [{'reason': 'Budget', 'count': 1}],
            'topCompetitors': [{'competitor': 'Alternative supplier', 'count': 1}],
            'ownerTrends': [{'key': 'QA Owner', 'lost': 1, 'winRate': 0}],
            'deals': [{'id': 711, 'name': 'Lost renewal', 'lost_reason': 'Budget', 'amount': 350}],
          }),
          '/crm/deal-workspace/711/record' => response({'id': 711, 'name': 'Lost renewal', 'status': 'lost'}),
          '/crm/funnel' => response({
            'items': [
              {'stage': 'Lead', 'count': 8, 'amount': 2200, 'conversionRate': 100},
              {'stage': 'Receipt Collected', 'count': 2, 'amount': 650, 'stageToStageRate': 50},
            ],
          }),
          '/crm/sales-performance' when salesPerformanceStatus != 200 =>
            response({'detail': 'Sales performance unavailable'}, salesPerformanceStatus),
          '/crm/sales-performance' => response({
            'summary': {'pipelineAmount': 2200, 'weightedAmount': 1400},
            'items': [
              {'ownerId': 984, 'owner': 'QA Owner', 'conversionRate': 50, 'dealCount': 4},
            ],
          }),
          '/crm/targets' => response({'items': [if (target != null) target]}),
          '/crm/targets/performance' => response({
            'items': [
              if (target != null) {...target!, 'achievedAmount': '800.00',
                'invoicedAmount': '700.00', 'collectedAmount': '650.00', 'achievementPercent': 53.33},
            ],
          }),
          _ => throw StateError('Unexpected request ${request.path}'),
        };
      }),
    );
    await api.acceptTokens({'access_token': 'device-qa', 'refresh_token': 'qa'});

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<AppController> open({bool offline = false}) async {
      final controller = AppController(api, suiteLogin: true)
        ..user = SessionUser.fromJson(identity)
        ..loading = false
        ..offline = offline;
      await tester.pumpWidget(BusinessSuiteApp(controller: controller));
      await tester.pumpAndSettle();
      await tap(find.text('VyaparaCRM'));
      await tap(find.byTooltip('CRM Dashboard'));
      await tap(find.byTooltip('Sales Targets'));
      return controller;
    }

    Future<void> enter(String label, String value) async {
      final field = find.widgetWithText(TextFormField, label);
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
    }

    final first = await open();
    expect(find.text('No sales targets in this report.'), findsOneWidget);
    await tap(find.text('Create target'));
    await enter('Start date', '2026-12-01');
    await enter('End date', '2026-12-31');
    await enter('Target amount', '1500.00');
    await enter('Currency', 'usd');
    await tap(find.text('Save target'));
    expect(find.text('Temporary failure'), findsOneWidget);
    await tap(find.text('Save target'));
    expect(writes, hasLength(2));
    expect(writes.last.headers['X-Offline-Operation'], isNotEmpty);
    expect(writes.last.headers['X-Offline-Operation'], writes.first.headers['X-Offline-Operation']);
    expect(writes.last.data, {
      'periodType': 'monthly', 'periodStart': '2026-12-01', 'periodEnd': '2026-12-31',
      'targetOwnerType': 'user', 'targetOwnerId': 984, 'targetAmount': '1500.00', 'currency': 'USD',
    });
    expect(find.text('USD 1500.00'), findsOneWidget);
    await tap(find.text('Target Performance'));
    await tap(find.text('user #984'));
    expect(find.text('USD 800.00'), findsOneWidget);
    expect(find.text('USD 650.00'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.byTooltip('Sales Performance'));
    expect(find.text('2200'), findsOneWidget);
    await tap(find.text('QA Owner'));
    expect(find.text('50%'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.text('Sales Funnel'));
    expect(find.textContaining('From previous stage 50%'), findsOneWidget);
    if (const bool.fromEnvironment('CRM_FUNNEL_DEVICE_EXPORT')) {
      final export = find.widgetWithText(OutlinedButton, 'Export funnel');
      await tap(export);
      final deadline = DateTime.now().add(const Duration(minutes: 2));
      while (tester.widget<OutlinedButton>(export).onPressed == null &&
          DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(tester.widget<OutlinedButton>(export).onPressed, isNotNull);
      expect(find.text('Could not save the funnel export.'), findsNothing);
    }
    await tap(find.text('Conversion chart'));
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.text('Lost Analysis'));
    expect(find.text('Lost renewal'), findsOneWidget);
    await tap(find.text('Reasons, competitors and owners'));
    await tester.scrollUntilVisible(find.text('Alternative supplier'), 160);
    expect(find.text('Alternative supplier'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Lost renewal'), 160);
    await tap(find.text('Lost renewal'));
    expect(requests.last.path, '/crm/deal-workspace/711/record');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.text('Membership Expiry Report'));
    expect(requests.last.queryParameters['source'], 'crm');
    await tap(find.text('CRM renewal customer'));
    expect(requests.last.path, '/record-360/company/987');
    expect(requests.last.queryParameters['source'], 'crm');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    online = false;
    final count = requests.length;
    final reopened = await open(offline: true);
    expect(find.text('Saved sales targets'), findsOneWidget);
    expect(find.text('USD 1500.00'), findsOneWidget);
    expect(find.text('Create target'), findsNothing);
    await tap(find.text('Target Performance'));
    await tap(find.text('user #984'));
    expect(find.text('USD 700.00'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.byTooltip('Sales Performance'));
    expect(find.text('Saved sales performance'), findsOneWidget);
    expect(find.text('QA Owner'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.text('Sales Funnel'));
    expect(find.text('Saved sales funnel'), findsOneWidget);
    expect(find.text('Receipt Collected'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.text('Lost Analysis'));
    expect(find.text('Saved lost analysis'), findsOneWidget);
    expect(find.text('Lost renewal'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.text('Membership Expiry Report'));
    expect(find.text('Saved expiry report'), findsOneWidget);
    expect(find.text('CRM renewal customer'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.text('Lost Analysis'));
    expect(requests, hasLength(count));
    online = true;
    final denied = lostAnalysisRefresh = Completer<ResponseBody>();
    await tester.tap(find.byTooltip('Refresh lost analysis'));
    await tester.pump();
    expect(find.text('Lost renewal'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    denied.complete(response({'detail': 'Lost analysis access was removed'}, 403));
    await tester.pumpAndSettle();
    expect(find.text('Lost analysis access was removed'), findsOneWidget);
    expect(find.text('Lost renewal'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.byTooltip('Sales Performance'));
    salesPerformanceStatus = 503;
    await tap(find.byTooltip('Refresh sales performance'));
    expect(find.text('Saved sales performance'), findsOneWidget);
    expect(find.text('QA Owner'), findsOneWidget);
    salesPerformanceStatus = 403;
    await tap(find.byTooltip('Refresh sales performance'));
    expect(find.text('Sales performance unavailable'), findsOneWidget);
    expect(find.text('QA Owner'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.byTooltip('Sales Performance'));
    expect(find.text('No saved sales performance.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.byTooltip('Sales Targets'));
    online = true;
    targetsAvailable = false;
    await tap(find.byTooltip('Refresh sales targets'));
    expect(find.text('Saved sales targets'), findsOneWidget);
    final beforePerformance = requests.length;
    await tap(find.text('Target Performance'));
    expect(requests.skip(beforePerformance).map((request) => request.path),
        contains('/crm/targets/performance'));
    expect(find.text('Saved sales targets'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    first.dispose();
    reopened.dispose();
  });

  testWidgets('Android filters CRM forecasts by currency and opens saved breakdowns', (tester) async {
    const identity = {'id': 983, 'email': 'forecast@example.test'};
    var online = true;
    final requests = <RequestOptions>[];
    final snapshots = <RequestOptions>[];
    Json forecast(RequestOptions request) => {
      'filters': {
        'startDate': request.queryParameters['startDate'] ?? '2026-12-01',
        'endDate': request.queryParameters['endDate'] ?? '2026-12-31',
        'currency': request.queryParameters['currency'] ?? 'INR',
      },
      'summary': {'pipelineAmount': 1000, 'weightedAmount': 800, 'scenarios': {'expected': 810}},
      'items': [
        {
          'label': switch (request.path) {
            '/crm/forecast/by-team' => 'Team 21',
            '/crm/forecast/by-territory' => 'Territory 17',
            _ => 'Owner 9',
          },
          'pipelineAmount': 990, 'dealCount': 4, 'weightedAmount': 750,
        },
      ],
    };
    final api = ApiClient(
      baseUrl: 'https://crm-forecast-${DateTime.now().microsecondsSinceEpoch}.example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()..httpClientAdapter = FakeAdapter((request) async {
        requests.add(request);
        if (!online) throw StateError('Unexpected offline request ${request.path}');
        if (request.path == '/crm/forecast/snapshot') {
          snapshots.add(request);
          return response({'id': 61}, 201);
        }
        return switch (request.path) {
          '/access/me' => response({
            'companyId': 35,
            'managed': true,
            'grants': {'crm': {
              'enabled': true, 'permissions': ['crm_view', 'crm_forecast_manage'],
              'actions': ['view', 'create'],
            }},
          }),
          '/access/launcher-preferences' => response({'favorites': []}),
          '/notifications/unread-count' => response({'unread': 0}),
          '/crm/lead-management/leads' => response({'items': [], 'total': 0}),
          '/crm/dashboard' => response({'period_statistics': {'leads_created': 7}}),
          '/crm/forecast' || '/crm/forecast/by-team' || '/crm/forecast/by-territory' =>
            response(forecast(request)),
          _ => throw StateError('Unexpected request ${request.path}'),
        };
      }),
    );
    await api.acceptTokens({'access_token': 'device-qa', 'refresh_token': 'qa'});

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<AppController> open({bool offline = false}) async {
      final controller = AppController(api, suiteLogin: true)
        ..user = SessionUser.fromJson(identity)
        ..loading = false
        ..offline = offline;
      await tester.pumpWidget(BusinessSuiteApp(controller: controller));
      await tester.pumpAndSettle();
      await tap(find.text('VyaparaCRM'));
      await tap(find.byTooltip('CRM Dashboard'));
      await tap(find.byTooltip('Forecasting'));
      return controller;
    }

    Future<void> applyFilters() async {
      await tap(find.byTooltip('Forecast filters'));
      await tester.enterText(find.widgetWithText(TextFormField, 'Start date'), '2026-11-01');
      await tester.enterText(find.widgetWithText(TextFormField, 'End date'), '2026-12-20');
      await tester.enterText(find.widgetWithText(TextFormField, 'Currency'), 'usd');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tap(find.text('Apply filters'));
    }

    final first = await open();
    expect(find.text('INR 1000'), findsOneWidget);
    await applyFilters();
    expect(find.text('USD 1000'), findsOneWidget);
    const filters = {'startDate': '2026-11-01', 'endDate': '2026-12-20', 'currency': 'USD'};
    await tap(find.text('Team'));
    expect(requests.last.path, '/crm/forecast/by-team');
    expect(requests.last.queryParameters, filters);
    await tap(find.text('Snapshot forecast'));
    await tap(find.text('Save snapshot'));
    expect(snapshots.single.data, {...filters, 'snapshotName': 'Manual CRM forecast snapshot'});
    await tester.scrollUntilVisible(find.text('Territory').hitTestable(), -250);
    await tap(find.text('Territory'));
    expect(requests.last.path, '/crm/forecast/by-territory');
    expect(requests.last.queryParameters, filters);
    await tester.scrollUntilVisible(find.text('Territory 17').hitTestable(), 300);
    expect(find.text('Territory 17'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    online = false;
    final count = requests.length;
    final reopened = await open(offline: true);
    expect(find.text('Saved forecast'), findsOneWidget);
    await applyFilters();
    await tap(find.text('Team'));
    expect(find.text('USD 1000'), findsOneWidget);
    expect(find.text('Snapshot forecast'), findsNothing);
    await tester.scrollUntilVisible(find.text('Team 21').hitTestable(), 300);
    expect(find.text('Team 21'), findsOneWidget);
    expect(requests, hasLength(count));
    await tester.pumpWidget(const SizedBox.shrink());
    first.dispose();
    reopened.dispose();
  });

  testWidgets('Android opens CRM dashboard metrics and cached worklists', (tester) async {
    const identity = {'id': 976, 'email': 'crm-dashboard@example.test'};
    var online = true;
    final requests = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://crm-statistics-${DateTime.now().microsecondsSinceEpoch}.example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()..httpClientAdapter = FakeAdapter((request) async {
        requests.add(request);
        if (!online) throw StateError('Unexpected offline request ${request.path}');
        return switch (request.path) {
          '/access/me' => response({
            'companyId': 35,
            'grants': {'crm': {'enabled': true, 'permissions': ['crm_view']}},
          }),
          '/access/launcher-preferences' => response({'favorites': []}),
          '/notifications/unread-count' => response({'unread': 0}),
          '/crm/lead-management/leads' => response({'items': [], 'total': 0}),
          '/crm/dashboard' => response({
            'period_statistics': {
              'leads_created': request.queryParameters['period'] == 'quarter' ? 26 : 12,
              'open_deals': 7,
              'overdue_followups': 3,
              'won_deals': 4,
              'lost_deals': 1,
              'win_rate': 80,
              'pipeline_by_currency': [
                {'amount': '900.00', 'currency': 'INR'},
                {'amount': '35.00', 'currency': 'USD'},
              ],
              'lead_sources': [{'name': 'Website', 'count': 8}],
              'context': {'business_date': '2026-12-04', 'from_date': '2026-10-01', 'to_date': '2026-12-04'},
            },
          }),
          '/crm/dashboard/records' => response({
            'resources': {
              'pipeline-stages': {'items': [
                {'id': 2, 'name': 'Prospecting'},
                {'id': 3, 'name': 'Won', 'is_won': true},
              ]},
              'deals': {'total': 3, 'items': [
                {'id': 16, 'name': 'Carton expansion', 'stage_id': 2, 'currency': 'INR',
                 'amount': '500.00', 'expected_close_date': '2026-11-30'},
                {'id': 17, 'name': 'Already signed', 'stage_id': 3, 'expected_close_date': '2026-11-30'},
                {'id': 18, 'name': 'Future quarter deal', 'stage_id': 2, 'expected_close_date': '2027-01-10'},
              ]},
              'tasks': {'items': [
                {'id': 64, 'title': 'Check packing quote', 'due_date': '2026-12-03', 'status': 'Open'},
                {'id': 65, 'title': 'Completed call', 'due_date': '2026-12-04', 'status': 'Done'},
                {'id': 66, 'title': 'Tomorrow’s call', 'due_date': '2026-12-05', 'status': 'Open'},
              ]},
              'activities': {'items': [
                {'id': 23, 'subject': 'Confirm delivery appointment', 'due_date': '2026-12-04', 'status': 'Pending'},
              ]},
            },
          }),
          '/crm/statistics/records' when request.queryParameters['kind'] == 'overdue' => response({
            'items': [{'entity': 'tasks', 'id': 64, 'name': 'Check packing quote', 'status': 'Open'}],
            'total': 1, 'page': 1, 'pages': 1,
          }),
          '/crm/statistics/records' => response({
            'items': [
              request.queryParameters['page'] == 1
                  ? {'entity': 'leads', 'id': 42, 'name': 'Nila Shah', 'status': 'New'}
                  : {'entity': 'leads', 'id': 63, 'name': 'Harsha Rao', 'status': 'Qualified'},
            ],
            'total': 26, 'page': request.queryParameters['page'], 'pages': 2,
          }),
          '/crm/tasks/64' => response({
            'title': 'Check packing quote', 'description': 'Review before the follow-up call.',
          }),
          _ => throw StateError('Unexpected request ${request.path}'),
        };
      }),
    );
    await api.acceptTokens({'access_token': 'device-qa', 'refresh_token': 'qa'});

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<AppController> open({bool offline = false}) async {
      final controller = AppController(api, suiteLogin: true)
        ..user = SessionUser.fromJson(identity)
        ..loading = false
        ..offline = offline;
      await tester.pumpWidget(BusinessSuiteApp(controller: controller));
      await tester.pumpAndSettle();
      await tap(find.text('VyaparaCRM'));
      await tap(find.byTooltip('CRM Dashboard'));
      return controller;
    }

    Future<void> showQuarter() async {
      await tap(find.widgetWithText(DropdownButtonFormField<String>, 'Dashboard range'));
      await tap(find.text('This quarter').last);
    }

    Future<void> showPanels() async {
      final pipeline = find.text('Pipeline stages');
      await tester.scrollUntilVisible(pipeline.hitTestable(), 260);
      await tap(pipeline);
      await tap(find.text('Prospecting'));
      expect(find.text('Carton expansion'), findsOneWidget);
      expect(find.text('Already signed'), findsNothing);
      expect(find.text('Future quarter deal'), findsNothing);
      await tap(pipeline);
      final commitments = find.text('Today’s commitments');
      await tester.scrollUntilVisible(commitments.hitTestable(), 260);
      await tap(commitments);
      expect(find.text('Check packing quote'), findsOneWidget);
      expect(find.text('Confirm delivery appointment'), findsOneWidget);
      expect(find.text('Completed call'), findsNothing);
      expect(find.text('Tomorrow’s call'), findsNothing);
      await tap(commitments);
      await tester.scrollUntilVisible(find.text('New leads').hitTestable(), -350);
    }

    final first = await open();
    expect(find.text('12'), findsOneWidget);
    expect(find.text('INR 900.00 · USD 35.00'), findsOneWidget);
    await showQuarter();
    expect(find.text('26'), findsOneWidget);
    expect(requests.last.queryParameters, {'period': 'quarter', 'statistics_only': true});
    await tap(find.text('New leads'));
    expect(find.text('Nila Shah'), findsOneWidget);
    await tap(find.text('Next'));
    expect(find.text('Harsha Rao'), findsOneWidget);
    expect(requests.last.queryParameters, {'kind': 'leads', 'period': 'quarter', 'page': 2, 'page_size': 25});
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(find.text('Overdue follow-ups'));
    await tap(find.text('Check packing quote'));
    expect(find.text('Review before the follow-up call.'), findsOneWidget);
    expect(requests.last.path, '/crm/tasks/64');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await showPanels();
    expect(requests.where((request) => request.path == '/crm/dashboard/records'), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    online = false;
    final count = requests.length;
    final reopened = await open(offline: true);
    expect(find.text('Saved CRM statistics'), findsOneWidget);
    await showQuarter();
    await showPanels();
    await tap(find.text('New leads'));
    expect(find.text('Saved CRM records'), findsOneWidget);
    await tap(find.text('Next'));
    expect(find.text('Harsha Rao'), findsOneWidget);
    expect(requests, hasLength(count));
    await tester.pumpWidget(const SizedBox.shrink());
    first.dispose();
    reopened.dispose();
  });

  testWidgets('Android edits Finance stock item ledger mapping and reopens it offline', (tester) async {
    const identity = {'id': 951, 'email': 'ledger-mapping@example.test'};
    final mapping = <String, dynamic>{
      'item_id': 21,
      'item_name': 'Finance packing carton',
      'sku': 'FIN-CARTON',
      'inventory_ledger_id': 51,
      'valuation_method': 'weighted_average',
      'hsn_code': '4819',
      'version': 'mapping-v1',
    };
    var connected = true;
    final requests = <RequestOptions>[];
    final writes = <RequestOptions>[];
    final linkWrites = <RequestOptions>[];
    final linkedProducts = <Json>[
      {'id': 91, 'product_id': null, 'label': 'Retired Sales item', 'available': false},
    ];
    final api = ApiClient(
      baseUrl: 'https://ledger-map-${DateTime.now().microsecondsSinceEpoch}.example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()..httpClientAdapter = FakeAdapter((request) async {
        requests.add(request);
        if (!connected) throw StateError('Unexpected offline request ${request.path}');
        if (request.path == '/fam/inventory/items/21/link' && request.method == 'POST') {
          linkWrites.add(request);
          linkedProducts.add({
            'id': 92, 'product_id': 43, 'label': 'Sales carton (SALES-CARTON)', 'available': true,
          });
          return response({'id': 92});
        }
        if (request.path == '/fam/inventory/items/21/sales-products/91' && request.method == 'DELETE') {
          linkWrites.add(request);
          linkedProducts.removeWhere((row) => row['id'] == 91);
          return response({'id': 91, 'active': false});
        }
        if (request.method == 'PUT' && request.path == '/fam/inventory/items/21/ledger-mapping') {
          writes.add(request);
          mapping.addAll({...request.data as Json}..remove('expected_version'));
          mapping['version'] = 'mapping-v${writes.length + 1}';
        }
        return switch (request.path) {
          '/access/me' => response({
            'companyId': 35,
            'managed': true,
            'grants': {
              'fam': {
                'enabled': true,
                'permissions': ['fam_inventory_accounting_manage', 'fam_inventory_manage'],
                'actions': ['view', 'edit', 'create', 'delete'],
              },
              'srm': {'enabled': true, 'permissions': ['srm_view']},
            },
          }),
          '/access/launcher-preferences' => response({'favorites': []}),
          '/notifications/unread-count' => response({'unread': 0}),
          '/fam/parties' => response({'items': [], 'total': 0}),
          '/fam/inventory/items' => response({
            'items': [{'id': 21, 'item_name': 'Finance packing carton', 'sku': 'FIN-CARTON'}],
          }),
          '/fam/inventory/items/21/ledger-mapping' => response(mapping),
          '/fam/inventory/items/21/sales-products' => response({'items': linkedProducts}),
          '/fam/inventory/sales-products' when request.queryParameters['page'] == 2 => response({
            'items': [{'id': 43, 'label': 'Sales carton (SALES-CARTON)'}],
            'has_more': false,
          }),
          '/fam/inventory/sales-products' => response({'items': [], 'has_more': true}),
          '/srm/sales-orders' => response([]),
          '/srm/inventory/items' => response([
            {'id': 43, 'item_name': 'Sales carton', 'sku': 'SALES-CARTON'},
          ]),
          '/srm/inventory/items/43' => response({
            'id': 43, 'item_name': 'Sales carton', 'sku': 'SALES-CARTON',
          }),
          '/fam/ledgers' => response([
            {'id': 51, 'ledger_name': 'Existing stock ledger', 'ledger_code': '100'},
            {'id': 52, 'ledger_name': 'Packaging inventory ledger', 'ledger_code': '102', 'active': true},
            {'id': 53, 'ledger_name': 'Retired stock ledger', 'active': false},
          ]),
          _ => throw StateError('Unexpected request ${request.path}'),
        };
      }),
    );
    await api.acceptTokens({'access_token': 'device-qa', 'refresh_token': 'qa'});

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<AppController> open({bool offline = false}) async {
      final controller = AppController(api, suiteLogin: true)
        ..user = SessionUser.fromJson(identity)
        ..loading = false
        ..offline = offline;
      await tester.pumpWidget(BusinessSuiteApp(controller: controller));
      await tester.pumpAndSettle();
      await tap(find.text('Finance & Accounting'));
      await tap(find.byTooltip('Inventory ledger mapping'));
      await tap(find.text('Finance packing carton'));
      return controller;
    }

    final online = await open();
    expect(find.text('Existing stock ledger · 100'), findsOneWidget);
    await tap(find.text('Inventory ledger'));
    expect(find.text('Retired stock ledger'), findsNothing);
    await tap(find.text('Packaging inventory ledger'));
    final hsn = find.widgetWithText(TextFormField, 'HSN code');
    await tester.scrollUntilVisible(hsn.hitTestable(), 300, scrollable: find.byType(Scrollable).first);
    await tester.enterText(hsn, '4823');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final save = find.text('Save mapping');
    await tester.scrollUntilVisible(save.hitTestable(), 300, scrollable: find.byType(Scrollable).first);
    await tap(save);
    expect(writes.single.data, {
      'inventory_ledger_id': 52, 'hsn_code': '4823', 'expected_version': 'mapping-v1',
    });
    expect(find.text('Inventory ledger mapping saved.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(BusinessSuiteApp(controller: online));
    await tester.pumpAndSettle();
    await tap(find.text('Sales & POS'));
    await tap(find.byTooltip('Inventory'));
    await tap(find.text('Sales carton'));
    await tap(find.text('Finance ledger mapping'));
    expect(find.text('Finance ledger mapping for Sales carton'), findsOneWidget);
    await tap(find.text('Finance packing carton'));
    expect(find.text('Packaging inventory ledger · 102'), findsOneWidget);
    expect(writes, hasLength(1));
    await tap(find.text('Linked Sales products'));
    expect(find.text('Unavailable for new links'), findsOneWidget);
    await tap(find.text('Choose Sales product'));
    await tester.enterText(find.widgetWithText(TextField, 'Search Sales products'), 'carton');
    await tap(find.byTooltip('Search products'));
    await tap(find.text('More products'));
    expect(requests.last.queryParameters, {'search': 'carton', 'page': 2});
    await tap(find.text('Sales carton (SALES-CARTON)'));
    await tap(find.widgetWithText(FilledButton, 'Link Sales product'));
    expect(linkWrites.single.data, {
      'stock_item_id': 21,
      'target_module': 'srm',
      'target_record_type': 'product',
      'target_record_id': '43',
    });
    expect(find.text('Sales carton (SALES-CARTON)'), findsOneWidget);
    await tap(find.byTooltip('Remove Retired Sales item'));
    await tap(find.widgetWithText(FilledButton, 'Remove Sales product link'));
    expect(linkWrites.last.method, 'DELETE');
    expect(linkWrites.last.path, '/fam/inventory/items/21/sales-products/91');
    expect(find.text('Retired Sales item'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    connected = false;
    final count = requests.length;
    final offline = await open(offline: true);
    expect(find.text('Saved ledger mapping'), findsOneWidget);
    expect(find.text('Packaging inventory ledger · 102'), findsOneWidget);
    await tap(find.text('Inventory ledger'));
    expect(find.text('Saved choices'), findsOneWidget);
    await tap(find.text('Existing stock ledger'));
    await tester.scrollUntilVisible(hsn.hitTestable(), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('4823'), findsOneWidget);
    expect(tester.widget<TextFormField>(hsn).enabled, true);
    await tester.enterText(hsn, '4824');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final saveDraft = find.text('Save mapping for sync');
    await tester.scrollUntilVisible(saveDraft.hitTestable(), 300,
        scrollable: find.byType(Scrollable).first);
    await tap(saveDraft);
    await tester.scrollUntilVisible(find.text('Linked Sales products').hitTestable(), -300,
        scrollable: find.byType(Scrollable).first);
    await tap(find.text('Linked Sales products'));
    expect(find.text('Saved product links · Read-only'), findsOneWidget);
    expect(find.text('Sales carton (SALES-CARTON)'), findsOneWidget);
    expect(find.text('Choose Sales product'), findsNothing);
    expect(requests, hasLength(count));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    final reopened = await open(offline: true);
    expect(find.text('Mapping edit awaiting sync'), findsOneWidget);
    expect(find.textContaining('HSN code: 4824'), findsOneWidget);
    connected = true;
    await tap(find.byTooltip('Refresh mapping'));
    expect(writes, hasLength(2));
    expect(writes.last.data, {
      'inventory_ledger_id': 51, 'hsn_code': '4824', 'expected_version': 'mapping-v2',
    });
    expect(writes.last.headers['X-Offline-Operation'], isNotEmpty);
    expect(find.text('Mapping edit awaiting sync'), findsNothing);
    await tester.scrollUntilVisible(hsn.hitTestable(), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('4824'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    online.dispose();
    offline.dispose();
    reopened.dispose();
  });

  testWidgets('Android opens the Sales dashboard with scoped offline reports', (tester) async {
    const identity = {'id': 945, 'email': 'dashboard@example.test'};
    var connected = true;
    Completer<void>? summaryGate;
    final requests = <RequestOptions>[];
    final commitments = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://sales-dashboard-${DateTime.now().microsecondsSinceEpoch}.example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()..httpClientAdapter = FakeAdapter((request) async {
        requests.add(request);
        if (!connected) throw StateError('Unexpected offline request ${request.path}');
        if (request.path == '/srm/dashboard-workspace/summary') {
          await summaryGate?.future;
        }
        return switch (request.path) {
          '/access/me' => response({
            'companyId': 35,
            'grants': {'srm': {'enabled': true, 'permissions': ['srm_view']}},
          }),
          '/access/launcher-preferences' => response({'favorites': []}),
          '/notifications/unread-count' => response({'unread': 0}),
          '/srm/sales-orders' => response([]),
          '/srm/dashboard-workspace/context' => response({
            'sections': ['summary', 'orders', 'collections', 'events'],
            'can_plan': true,
            'owners': [{'id': 18, 'name': 'Collections owner'}],
            'customers': [{'id': 72, 'name': 'Studio customer'}],
          }),
          '/srm/dashboard-workspace/summary' => response({
            'series': [
              {
                'metric': 'invoiced',
                'amount': request.queryParameters['customer_id'] == 72 ? '120.00' : '450.00',
                'currency': 'INR',
              },
              if (request.queryParameters['customer_id'] == null)
                {'metric': 'invoiced', 'amount': '90.00', 'currency': 'USD'},
            ],
            if (request.queryParameters['metric'] == 'invoiced' &&
                request.queryParameters['currency'] == 'INR') 'rows': [
              {
                'id': '31', 'label': 'INV-31', 'href': '/srm/invoices/31',
                'currency': 'INR', 'total': '450.00', 'balance': '320.00',
              },
            ],
          }),
          '/srm/dashboard-workspace/events' => response({
            'series': [
              {'date': '2026-12-01', 'event_type': 'invoice_issued', 'currency': 'INR', 'amount': '100.00'},
              {'date': '2026-12-02', 'event_type': 'credit_note', 'currency': 'USD', 'amount': '-70.00'},
              {'date': '2026-12-03', 'event_type': 'credit_note', 'currency': 'USD', 'amount': '-35.00'},
              for (var day = 1; day <= 26; day++)
                {
                  'date': '2026-11-${day.toString().padLeft(2, '0')}',
                  'event_type': 'credit_note',
                  'currency': 'EUR',
                  'amount': '-9.00',
                },
            ],
          }),
          '/srm/invoices/31' => response({
            'id': 31, 'invoice_number': 'INV-31', 'status': 'sent',
            'currency': 'INR', 'total_amount': '450.00', 'balance_amount': '320.00',
          }),
          '/srm/dashboard-workspace/orders' => response({
            'series': [{'status': 'pending_approval', 'count': 1}],
            'rows': [
              {
                'id': '6',
                'label': 'SO-6',
                'href': '/srm/sales-orders/6',
                'amount': '120.00',
                'currency': 'INR',
                'blockers': ['Pending approval'],
              },
            ],
            'total_rows': 1,
          }),
          '/srm/dashboard-workspace/collections' => response({
            'rows': [
              {
                'id': '14',
                'label': 'INV-14',
                'href': '/srm/invoices/14',
                'currency': 'INR',
                'balance': '240.00',
                'commitment_id': commitments.isEmpty ? null : 77 + commitments.length,
                if (commitments.isNotEmpty)
                  'next_action': (commitments.last.data as Json)['next_action'],
              },
            ],
            'total_rows': 1,
          }),
          '/srm/dashboard-workspace/invoices/14/commitment' => (() {
            commitments.add(request);
            return commitments.length == 1
                ? response({'detail': 'Temporary failure'}, 503)
                : response(request.data as Json);
          })(),
          _ => throw StateError('Unexpected request ${request.path}'),
        };
      }),
    );
    await api.acceptTokens({'access_token': 'device-qa', 'refresh_token': 'qa'});

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<AppController> open({bool offline = false}) async {
      final controller = AppController(api, suiteLogin: true)
        ..user = SessionUser.fromJson(identity)
        ..loading = false
        ..offline = offline;
      await tester.pumpWidget(BusinessSuiteApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Sales & POS'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(find.text('Sales & POS'));
      await tap(find.byTooltip('Sales order actions'));
      await tap(find.text('Sales dashboard'));
      return controller;
    }

    Future<void> tapReportHeader(Finder target) async {
      await tester.scrollUntilVisible(
        target,
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(target);
    }

    Future<void> scopeReport() async {
      await tap(find.byTooltip('Reporting filters'));
      await tap(find.widgetWithText(DropdownButtonFormField<String>, 'Reporting period'));
      await tap(find.text('This week').last);
      await tap(find.widgetWithText(DropdownButtonFormField<int>, 'Customer'));
      await tap(find.text('Studio customer').last);
      await tap(find.text('Apply filters'));
    }

    Future<void> drillInvoices() async {
      await tap(find.text('INR 450.00'));
      await tap(find.text('View matching invoices'));
      expect(find.text('INV-31'), findsOneWidget);
      expect(find.text('Gross invoiced · INR'), findsOneWidget);
    }

    Future<void> filterEventChart() async {
      await tapReportHeader(find.widgetWithText(DropdownButtonFormField<String>, 'Report section'));
      await tap(find.text('Commercial event trends').last);
      final countBeforeFilter = requests.length;
      await tap(find.widgetWithText(DropdownButtonFormField<String>, 'Event currency'));
      await tap(find.text('USD').last);
      await tap(find.widgetWithText(DropdownButtonFormField<String>, 'Event type'));
      await tap(find.text('credit note').last);
      expect(find.text('2026-12-02 · USD -70.00'), findsOneWidget);
      expect(find.text('2026-12-03 · USD -35.00'), findsOneWidget);
      expect(find.text('2026-12-01 · INR 100.00'), findsNothing);
      expect(
        tester.widgetList<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
            .map((indicator) => indicator.value),
        [1, 0.5],
      );
      await tap(find.widgetWithText(DropdownButtonFormField<String>, 'Event currency'));
      await tap(find.text('EUR').last);
      expect(find.text('2026-11-26 · EUR -9.00'), findsNothing);
      final more = find.text('Show more events (25 of 26)');
      await tester.scrollUntilVisible(more.hitTestable(), 350);
      await tap(more);
      expect(find.text('2026-11-26 · EUR -9.00'), findsOneWidget);
      expect(requests, hasLength(countBeforeFilter));
      await tester.scrollUntilVisible(
        find.widgetWithText(DropdownButtonFormField<String>, 'Report section').hitTestable(),
        -400,
      );
    }

    final online = await open();
    expect(find.text('INR 450.00'), findsOneWidget);
    expect(find.text('USD 90.00'), findsOneWidget);
    await drillInvoices();
    expect(requests.last.queryParameters, {
      'period': 'month', 'metric': 'invoiced', 'currency': 'INR',
    });
    await tap(find.text('INV-31'));
    await tap(find.text('Open record'));
    expect(find.text('Sales invoice'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tapReportHeader(find.byTooltip('Clear invoice drill-down'));
    await scopeReport();
    expect(find.text('INR 120.00'), findsOneWidget);
    expect(find.text('USD 90.00'), findsNothing);
    expect(requests.last.queryParameters, {'period': 'week', 'customer_id': 72});
    summaryGate = Completer<void>();
    await tester.tap(find.byTooltip('Refresh dashboard'));
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('Saved dashboard results').evaluate().isNotEmpty) break;
    }
    expect(find.text('Saved dashboard results'), findsOneWidget);
    expect(find.text('INR 120.00'), findsOneWidget);
    summaryGate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Saved dashboard results'), findsNothing);
    await filterEventChart();
    await tapReportHeader(find.widgetWithText(DropdownButtonFormField<String>, 'Report section'));
    expect(find.text('Sales target attainment'), findsNothing);
    await tap(find.text('Order pipeline & fulfillment').last);
    expect(find.text('SO-6'), findsOneWidget);
    await tap(find.text('SO-6'));
    expect(find.text('Pending approval'), findsOneWidget);
    expect(requests.last.queryParameters, {'period': 'week', 'customer_id': 72});
    await tapReportHeader(find.widgetWithText(DropdownButtonFormField<String>, 'Report section'));
    await tap(find.text('Collection priorities, aging & forecast').last);
    await tap(find.text('INV-14'));
    await tap(find.text('Plan collection'));
    Future<void> enter(String label, String value) async {
      final field = find.widgetWithText(TextFormField, label);
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
    }
    await enter('Promised payment date', '2026-12-07');
    await enter('Promised amount', '241.00');
    await enter('Next collection action', 'Call on Friday');
    await tap(find.text('Save payment promise'));
    expect(find.text('Amount exceeds the outstanding balance.'), findsOneWidget);
    expect(commitments, isEmpty);
    await enter('Promised amount', '125.25');
    await tap(find.widgetWithText(DropdownButtonFormField<int>, 'Collection owner'));
    await tap(find.text('Collections owner').last);
    await tap(find.text('Save payment promise'));
    expect(find.text('Temporary failure'), findsOneWidget);
    await tap(find.text('Save payment promise'));
    expect(commitments, hasLength(2));
    expect(commitments.last.method, 'PUT');
    expect(commitments.last.data, {
      'promised_date': '2026-12-07',
      'amount': '125.25',
      'next_action': 'Call on Friday',
      'owner_id': 18,
      'expected_commitment_id': null,
    });
    expect(commitments.last.headers['X-Offline-Operation'], isNotEmpty);
    expect(commitments.last.headers['X-Offline-Operation'],
        commitments.first.headers['X-Offline-Operation']);
    expect(find.text('Payment promise saved.'), findsOneWidget);
    await tap(find.text('INV-14'));
    expect(find.text('Call on Friday'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    connected = false;
    final count = requests.length;
    final offline = await open(offline: true);
    expect(find.text('Saved dashboard results'), findsOneWidget);
    expect(find.text('INR 450.00'), findsOneWidget);
    await drillInvoices();
    await tapReportHeader(find.byTooltip('Clear invoice drill-down'));
    await scopeReport();
    expect(find.text('INR 120.00'), findsOneWidget);
    await filterEventChart();
    await tapReportHeader(find.widgetWithText(DropdownButtonFormField<String>, 'Report section'));
    await tap(find.text('Order pipeline & fulfillment').last);
    await tester.scrollUntilVisible(
      find.text('SO-6'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('SO-6'), findsOneWidget);
    await tapReportHeader(find.widgetWithText(DropdownButtonFormField<String>, 'Report section'));
    await tap(find.text('Collection priorities, aging & forecast').last);
    await tester.scrollUntilVisible(
      find.text('INV-14'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(find.text('INV-14'));
    expect(find.text('Call on Friday'), findsOneWidget);
    await tap(find.text('Plan collection'));
    await enter('Promised payment date', '2026-12-09');
    await enter('Promised amount', '90.10');
    await enter('Next collection action', 'Email follow-up');
    await tap(find.text('Save promise for sync'));
    await tap(find.byTooltip('Saved payment promises'));
    expect(find.textContaining('Awaiting sync'), findsOneWidget);
    await tap(find.text('Close'));
    expect(requests, hasLength(count));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    final restored = await open(offline: true);
    await tap(find.byTooltip('Saved payment promises'));
    expect(find.textContaining('90.10'), findsOneWidget);
    await tap(find.text('Close'));
    connected = true;
    await tap(find.byTooltip('Refresh dashboard'));
    expect(commitments, hasLength(3));
    expect(commitments.last.data, {
      'promised_date': '2026-12-09',
      'amount': '90.10',
      'next_action': 'Email follow-up',
      'owner_id': null,
      'expected_commitment_id': 79,
    });
    expect(commitments.last.headers['X-Offline-Operation'], isNotEmpty);
    await tap(find.byTooltip('Saved payment promises'));
    expect(find.text('No saved payment promises.'), findsOneWidget);
    await tap(find.text('Close'));
    await tester.pumpWidget(const SizedBox.shrink());
    online.dispose();
    offline.dispose();
    restored.dispose();
  });

  testWidgets('Android reads and filters saved Sales revenue events', (tester) async {
    const identity = {'id': 943, 'email': 'revenue@example.test'};
    var connected = true;
    var summaryDenied = false;
    Completer<ResponseBody>? salesReportRefresh;
    var offeringReportDenied = false;
    Completer<ResponseBody>? expiryRefresh;
    final requests = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://revenue-${DateTime.now().microsecondsSinceEpoch}.example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()..httpClientAdapter = FakeAdapter((request) async {
        requests.add(request);
        if (!connected) throw StateError('Unexpected offline request ${request.path}');
        return switch (request.path) {
          '/access/me' => response({
            'companyId': 35,
            'grants': {
              'srm': {'enabled': true, 'permissions': ['srm_view']},
            },
          }),
          '/access/launcher-preferences' => response({'favorites': []}),
          '/notifications/unread-count' => response({'unread': 0}),
          '/srm/sales-orders' => response([]),
          '/srm/dashboard' => response({
            'revenue_trend': [
              {'event_type': 'invoice_issued', 'date': '2026-12-01', 'amount': 100, 'currency': 'INR'},
              {'event_type': 'milestone_approved', 'date': '2026-12-03', 'amount': 250, 'currency': 'USD'},
            ],
          }),
          '/srm/reporting/offering-sales' when offeringReportDenied =>
            response({'detail': 'Sales Report access was removed'}, 403),
          '/customer-plans/expiry-report' when expiryRefresh != null =>
            await expiryRefresh!.future,
          '/customer-plans/expiry-report' => response({
            'start': '2026-12-05', 'end': '2027-02-05',
            'today': '2026-12-05', 'can_remind': true,
            'items': [{
              'id': 7, 'customer_id': 19, 'customer': 'Expiry customer',
              request.queryParameters['kind'] as String: 'Renewal plan',
              'number': 'QA-7', 'expiry': '2026-12-15', 'status': 'active',
              'has_phone': true,
            }],
          }),
          '/customer-plans/expiry-report/7/reminder' => response({
            'id': 22, 'remind_at': '2026-12-08T09:00:00Z',
          }),
          '/follow-ups/22' => response({
            'id': 22, 'title': 'Subscription expiry follow-up', 'status': 'Due',
          }),
          '/follow-ups' => response({
            'items': [{'id': 22, 'title': 'Subscription expiry follow-up', 'status': 'Due'}],
            'total': 1,
          }),
          '/customer-plans/expiry-report/7/message' =>
            request.data['channel'] == 'sms'
                ? response({'destination': '+12025550123', 'body': 'Your plan expires soon.'})
                : response({'detail': 'The customer opted out of WhatsApp'}, 409),
          '/srm/reporting/offering-sales' when salesReportRefresh != null =>
            await salesReportRefresh.future,
          '/srm/reporting/offering-sales' => response({
            'start': '2026-11-05', 'end': '2026-12-04',
            'has_more': request.queryParameters['page'] == 1,
            'totals': [{'currency': 'USD', 'gross': '75.00'}],
            'items': [{
              'kind': 'service', 'name': 'Service page ${request.queryParameters['page']}',
              'currency': 'USD', 'quantity': 2, 'tax': '5.00', 'gross': '75.00',
            }],
          }),
          '/srm/reports/lead-to-cash' when summaryDenied =>
            response({'detail': 'Lead-to-cash access was removed'}, 403),
          '/srm/reports/lead-to-cash' => response({
            'crm_won_to_sales_order': 16,
            'sales_order_to_engagement': 8,
            'engagement_to_invoice': 5,
            'invoice_to_collection': 12,
          }),
          _ => throw StateError('Unexpected request ${request.path}'),
        };
      }),
    );
    await api.acceptTokens({'access_token': 'device-qa', 'refresh_token': 'qa'});

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<AppController> open({bool offline = false, String report = 'Revenue Events'}) async {
      final controller = AppController(api, suiteLogin: true)
        ..user = SessionUser.fromJson(identity)
        ..loading = false
        ..offline = offline;
      await tester.pumpWidget(BusinessSuiteApp(controller: controller));
      await tester.pumpAndSettle();
      await tap(find.text('Sales & POS'));
      await tap(find.byTooltip('Sales order actions'));
      await tap(find.text(report));
      return controller;
    }

    Future<void> checkExpiry({required bool offline}) async {
      final controller = await open(offline: offline, report: 'Membership Expiry Report');
      expect(find.text('Expiry customer'), findsOneWidget);
      await tap(find.text('Memberships'));
      await tap(find.text('Subscriptions').last);
      await tap(find.text('Next 2 months'));
      expect(find.text('Subscription Expiry Report'), findsOneWidget);
      expect(find.textContaining('Renewal plan'), findsOneWidget);
      if (offline) {
        expect(find.text('Saved expiry report'), findsOneWidget);
        expect(find.text('Set reminder'), findsNothing);
        expect(find.text('SMS'), findsNothing);
      } else {
        expect(requests.last.queryParameters, {
          'source': 'srm', 'kind': 'subscription', 'period': 'two_months', 'page': 1,
        });
        final pending = expiryRefresh = Completer<ResponseBody>();
        await tester.tap(find.byTooltip('Refresh expiry report'));
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (find.text('Saved expiry report').evaluate().isEmpty &&
            DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('Expiry customer'), findsOneWidget);
        expect(find.text('Set reminder'), findsNothing);
        pending.complete(response({
          'start': '2026-12-05', 'end': '2027-02-05',
          'today': '2026-12-05', 'can_remind': true,
          'items': [{
            'id': 7, 'customer_id': 19, 'customer': 'Expiry customer',
            'subscription': 'Renewal plan', 'number': 'QA-7',
            'expiry': '2026-12-15', 'status': 'active', 'has_phone': true,
          }],
        }));
        await tester.pumpAndSettle();
        expiryRefresh = null;
        await tap(find.text('Set reminder'));
        final days = find.widgetWithText(TextFormField, 'Days before expiry');
        await tester.enterText(days, '7');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tap(find.text('Save reminder'));
        expect(requests.last.method, 'POST');
        expect(requests.last.path, '/customer-plans/expiry-report/7/reminder');
        expect(requests.last.queryParameters, {'source': 'srm', 'kind': 'subscription'});
        expect(requests.last.data, {'lead_days': 7});
        expect(find.textContaining('Reminder saved for'), findsOneWidget);
        await tap(find.text('View reminder'));
        expect(requests.last.path, '/follow-ups/22');
        expect(find.text('Subscription expiry follow-up'), findsOneWidget);
        await tap(find.text('Close'));
        await tap(find.text('SMS'));
        expect(requests.last.data, {'channel': 'sms'});
        expect(find.text('To +12025550123'), findsOneWidget);
        expect(find.text('Your plan expires soon.'), findsOneWidget);
        expect(find.text('Open SMS'), findsOneWidget);
        if (const bool.fromEnvironment('EXPIRY_SMS_DEVICE_HANDOFF')) {
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Message'),
            'Business Suite QA renewal draft & review',
          );
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          await tester.tap(find.text('Open SMS'));
          await tester.pump();
          final deadline = DateTime.now().add(const Duration(seconds: 90));
          var leftApp = false;
          while (DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 200));
            final state = tester.binding.lifecycleState;
            if (state != AppLifecycleState.resumed) leftApp = true;
            if (leftApp && state == AppLifecycleState.resumed) break;
          }
          expect(leftApp, isTrue);
          expect(tester.binding.lifecycleState, AppLifecycleState.resumed);
        }
        await tap(find.text('Close'));
        await tap(find.text('WhatsApp'));
        expect(requests.last.data, {'channel': 'whatsapp'});
        expect(find.text('The customer opted out of WhatsApp'), findsOneWidget);
        expect(find.text('Open WhatsApp'), findsNothing);
        await tap(find.text('Close'));
      }
      await tap(find.byTooltip('Reminders'));
      expect(find.text('Follow-ups'), findsOneWidget);
      expect(find.text('Subscription expiry follow-up'), findsOneWidget);
      if (offline) {
        expect(find.text('Saved follow-ups'), findsOneWidget);
      } else {
        expect(requests.last.path, '/follow-ups');
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      controller.dispose();
    }

    await checkExpiry(offline: false);
    connected = false;
    final beforeExpiry = requests.length;
    await checkExpiry(offline: true);
    expect(requests, hasLength(beforeExpiry));
    connected = true;
    final salesReport = await open(report: 'Sales Report');
    Future<void> applySalesDates() async {
      await tap(find.text('Report dates'));
      final picker = find.byType(DateRangePickerDialog);
      final labels = MaterialLocalizations.of(tester.element(picker));
      await tap(find.byTooltip(labels.inputDateModeButtonLabel));
      final fields = find.descendant(of: picker, matching: find.byType(TextField));
      expect(fields, findsNWidgets(2));
      await tester.enterText(fields.first, '11/15/2026');
      await tester.enterText(fields.last, '11/30/2026');
      await tap(find.text(labels.okButtonLabel));
    }
    expect(find.text('Total sales · USD'), findsOneWidget);
    await tap(find.text('All sales'));
    await tap(find.text('Services').last);
    expect(requests.last.queryParameters, containsPair('kind', 'service'));
    await tap(find.text('Next'));
    expect(find.text('Service page 2'), findsOneWidget);
    final pending = salesReportRefresh = Completer<ResponseBody>();
    await tester.tap(find.byTooltip('Refresh sales report'));
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (find.text('Saved sales report').evaluate().isEmpty &&
        DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Service page 2'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    pending.complete(response({}, 503));
    await tester.pumpAndSettle();
    salesReportRefresh = null;
    expect(find.text('Saved sales report'), findsOneWidget);
    await applySalesDates();
    expect(requests.last.queryParameters, {
      'kind': 'service', 'start': '2026-11-15', 'end': '2026-11-30', 'page': 1,
    });
    expect(find.text('Service page 1'), findsOneWidget);
    await tap(find.text('Last 30 days'));
    expect(requests.last.queryParameters, {'kind': 'service', 'page': 1});
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    connected = false;
    final beforeOfflineReport = requests.length;
    final savedSales = await open(offline: true, report: 'Sales Report');
    await tap(find.text('All sales'));
    await tap(find.text('Services').last);
    await tap(find.text('Next'));
    expect(find.text('Saved sales report'), findsOneWidget);
    expect(find.text('Service page 2'), findsOneWidget);
    await applySalesDates();
    expect(find.text('Saved sales report'), findsOneWidget);
    expect(find.text('Service page 1'), findsOneWidget);
    expect(requests, hasLength(beforeOfflineReport));
    connected = true;
    offeringReportDenied = true;
    await tap(find.byTooltip('Refresh sales report'));
    expect(find.text('Sales Report access was removed'), findsOneWidget);
    expect(find.text('Service page 1'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    connected = false;
    final afterOfferingDenial = requests.length;
    await tap(find.byTooltip('Sales order actions'));
    await tap(find.text('Sales Report'));
    expect(find.text('No saved sales for this view.'), findsOneWidget);
    await tap(find.text('All sales'));
    await tap(find.text('Services').last);
    expect(find.text('No saved sales for this view.'), findsOneWidget);
    expect(requests, hasLength(afterOfferingDenial));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    salesReport.dispose();
    savedSales.dispose();
    connected = true;

    final online = await open();
    expect(find.widgetWithText(ListTile, 'Receipts'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('invoice issued'), 180);
    expect(find.text('INR 100'), findsOneWidget);
    expect(find.text('USD 250'), findsOneWidget);
    final loaded = requests.length;
    await tap(find.text('Milestones only'));
    expect(find.text('milestone approved'), findsOneWidget);
    expect(find.text('invoice issued'), findsNothing);
    expect(requests, hasLength(loaded));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    connected = false;
    final offline = await open(offline: true);
    expect(find.text('Saved lead to cash'), findsOneWidget);
    expect(find.text('Saved revenue events'), findsOneWidget);
    expect(find.text('milestone approved'), findsOneWidget);
    expect(requests, hasLength(loaded));

    connected = true;
    summaryDenied = true;
    await tap(find.byTooltip('Refresh revenue events'));
    expect(find.text('Lead-to-cash access was removed'), findsOneWidget);
    expect(find.text('Receipts'), findsNothing);
    expect(find.text('milestone approved'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    connected = false;
    final afterDenial = requests.length;
    final reopened = await open(offline: true);
    expect(find.text('No saved lead to cash.'), findsOneWidget);
    expect(find.text('Saved revenue events'), findsOneWidget);
    expect(requests, hasLength(afterDenial));
    await tester.pumpWidget(const SizedBox.shrink());
    online.dispose();
    offline.dispose();
    reopened.dispose();
  });

  testWidgets('Android opens and filters saved Sales profitability', (tester) async {
    const identity = {'id': 942, 'email': 'profitability@example.test'};
    const record = {
      'id': 1,
      'engagement_id': 36,
      'gross_margin': '805.00',
      'cash_margin': '420.00',
      'collection_status': 'outstanding',
    };
    var connected = true;
    var denied = false;
    final requests = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://profit-qa-${DateTime.now().microsecondsSinceEpoch}.example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()..httpClientAdapter = FakeAdapter((request) async {
        requests.add(request);
        if (!connected) throw StateError('Unexpected offline request ${request.path}');
        return switch (request.path) {
          '/access/me' => response({
            'companyId': 35,
            'grants': {
              'srm': {
                'enabled': true,
                'permissions': ['srm_profitability_view'],
              },
            },
          }),
          '/access/launcher-preferences' => response({'favorites': []}),
          '/notifications/unread-count' => response({'unread': 0}),
          '/srm/sales-orders' => response([]),
          '/srm/profitability' when denied => response({'detail': 'Profitability access was removed'}, 403),
          '/srm/profitability' when request.queryParameters.isNotEmpty =>
            response({...record, 'engagement_id': 41, 'gross_margin': '705.00'}),
          '/srm/profitability' => response([record]),
          _ => throw StateError('Unexpected request ${request.path}'),
        };
      }),
    );
    await api.acceptTokens({'access_token': 'device-qa', 'refresh_token': 'qa'});

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> filter() async {
      await tap(find.byTooltip('Profitability filters'));
      final field = find.widgetWithText(TextFormField, 'Sales order ID');
      await tester.ensureVisible(field);
      await tester.enterText(field, '52');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tap(find.text('Apply filters'));
    }

    Future<AppController> open({bool offline = false}) async {
      final controller = AppController(api, suiteLogin: true)
        ..user = SessionUser.fromJson(identity)
        ..loading = false
        ..offline = offline;
      await tester.pumpWidget(BusinessSuiteApp(controller: controller));
      await tester.pumpAndSettle();
      await tap(find.text('Sales & POS'));
      await tap(find.byTooltip('Sales order actions'));
      await tap(find.text('Profitability'));
      return controller;
    }

    final online = await open();
    expect(find.text('Engagement #36'), findsOneWidget);
    await tap(find.text('Engagement #36'));
    expect(find.text('420.00'), findsOneWidget);
    await filter();
    expect(find.text('Engagement #41'), findsOneWidget);
    expect(requests.last.queryParameters, {'sales_order_id': 52});
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    connected = false;
    final count = requests.length;
    final offline = await open(offline: true);
    expect(find.text('Saved profitability'), findsOneWidget);
    expect(find.text('Engagement #36'), findsOneWidget);
    await filter();
    expect(find.text('Engagement #41'), findsOneWidget);
    expect(find.text('Engagement #36'), findsNothing);
    expect(requests, hasLength(count));
    connected = true;
    denied = true;
    await tap(find.byTooltip('Refresh profitability'));
    expect(find.text('Profitability access was removed'), findsOneWidget);
    expect(find.text('Engagement #41'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    connected = false;
    final afterDenial = requests.length;
    final reopened = await open(offline: true);
    expect(find.text('No saved profitability for these filters.'), findsOneWidget);
    await filter();
    expect(find.text('No saved profitability for these filters.'), findsOneWidget);
    expect(requests, hasLength(afterDenial));
    await tester.pumpWidget(const SizedBox.shrink());
    online.dispose();
    offline.dispose();
    reopened.dispose();
  });

  testWidgets('Android reopens saved projects and tasks from the offline dashboard', (
    tester,
  ) async {
    const identity = {'id': 931, 'email': 'pms-offline@example.test'};
    const workspace = {'id': 71, 'name': 'Studio workspace', 'role': 'Owner'};
    const overview = {
      'role': 'Owner',
      'projects': [
        {'id': 72, 'name': 'Studio launch', 'project_key': 'STUDIO'},
      ],
      'tasks': [
        {
          'id': 73,
          'project_id': 72,
          'task_key': 'STUDIO-1',
          'title': 'Review launch checklist',
          'status': 'To Do',
          'priority': 'High',
          'updated_at': '2026-12-04T08:00:00Z',
          'description': 'Confirm the launch checklist with the team.',
        },
      ],
    };
    final task = {...(overview['tasks'] as List<Json>).single};
    var connected = true;
    var accessRevoked = false;
    final statusWrites = <RequestOptions>[];
    final taskCreates = <RequestOptions>[];
    Json? createdTask;
    Completer<void>? overviewGate;
    final requests = <String>[];
    final dio = Dio()..httpClientAdapter = FakeAdapter((request) async {
      requests.add(request.path);
      if (!connected) throw StateError('Offline request ${request.path}');
      if (request.method == 'POST' &&
          request.path == '/project-management/projects/72/tasks') {
        taskCreates.add(request);
        final confirmed = createdTask ??= {
          ...request.data as Json,
          'id': 74,
          'project_id': 72,
          'updated_at': '2026-12-04T08:02:00Z',
        };
        if (taskCreates.length == 1) return response({'detail': 'Try again'}, 503);
        return response(confirmed);
      }
      if (request.method == 'PATCH' &&
          request.path == '/project-management/tasks/73') {
        statusWrites.add(request);
        task.addAll(request.data as Json);
        task['updated_at'] = '2026-12-04T08:01:00Z';
        return response(task);
      }
      if (request.path.endsWith('/overview')) await overviewGate?.future;
      if (accessRevoked && request.path.endsWith('/overview')) {
        return response({'detail': 'Workspace access was removed'}, 403);
      }
      return switch (request.path) {
        '/access/me' => response({
          'companyId': 35,
          'grants': {'project_management': {'enabled': true}},
        }),
        '/auth/me' => response(identity),
        '/project-management/workspaces' => response([workspace]),
        '/project-management/workspaces/71/overview' => response({
          ...overview,
          'tasks': [task, if (createdTask != null) createdTask],
        }),
        '/notifications/unread-count' => response({'unread': 0}),
        '/access/launcher-preferences' => response({'favorites': []}),
        _ => throw StateError('Unexpected request ${request.path}'),
      };
    });
    final api = ApiClient(
      baseUrl: 'https://pms-offline-${DateTime.now().microsecondsSinceEpoch}.example.test/api/v1',
      store: MemoryStore(),
      transport: dio,
    );
    await api.acceptTokens({'access_token': 'device-qa', 'refresh_token': 'qa'});
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> open(AppController controller) async {
      await tester.pumpWidget(BusinessSuiteApp(controller: controller));
      await tester.pumpAndSettle();
      await tap(find.text('KaryaFlow PMS'));
      await tap(find.text('Studio launch'));
      expect(find.text('Review launch checklist'), findsOneWidget);
    }

    final online = AppController(api, suiteLogin: true)
      ..user = SessionUser.fromJson(identity)
      ..loading = false
      ..workspaces = [Workspace.fromJson(workspace)]
      ..selected = Workspace.fromJson(workspace);
    await open(online);
    expect(find.byType(FloatingActionButton), findsOneWidget);
    expect(requests.where((path) => path.endsWith('/overview')), hasLength(1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    overviewGate = Completer<void>();
    final tile = find.text('KaryaFlow PMS');
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('Studio launch').evaluate().isNotEmpty &&
          requests.where((path) => path.endsWith('/overview')).length == 2) {
        break;
      }
    }
    expect(find.text('Studio launch'), findsOneWidget);
    expect(find.text('Saved workspace'), findsOneWidget);
    // The previous workspace action can remain in the scaffold while it animates out.
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(requests.where((path) => path.endsWith('/overview')), hasLength(2));
    overviewGate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Saved workspace'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    connected = false;
    final previousRequests = requests.length;
    final offline = AppController(api, suiteLogin: true)
      ..user = SessionUser.fromJson(identity)
      ..loading = false
      ..offline = true;
    await open(offline);
    expect(find.text('Saved workspace'), findsOneWidget);
    await tap(find.text('Task draft'));
    await tester.enterText(find.widgetWithText(TextFormField, 'Task title'), 'Prepare rollout');
    final taskKey = find.widgetWithText(TextFormField, 'Task key');
    await tester.ensureVisible(taskKey);
    await tester.enterText(taskKey, 'studio-2');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tap(find.text('Save task draft'));
    await tap(find.text('Saved task drafts'));
    expect(find.text('STUDIO-2 · Prepare rollout'), findsOneWidget);
    await tap(find.text('Close'));
    await tap(find.text('Review launch checklist'));
    expect(find.text('Confirm the launch checklist with the team.'), findsOneWidget);
    await tap(find.text('Edit task details'));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Task title'),
      'Launch checklist approved',
    );
    final description = find.widgetWithText(TextFormField, 'Description');
    await tester.ensureVisible(description);
    await tester.enterText(description, 'Approved from Android offline.');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tap(find.widgetWithText(DropdownButtonFormField<String>, 'Priority'));
    await tap(find.text('Critical').last);
    await tap(find.widgetWithText(DropdownButtonFormField<String>, 'Status'));
    await tap(find.text('Done').last);
    await tap(find.text('Save task for sync'));
    expect(find.text('Task changes awaiting sync'), findsOneWidget);
    expect(requests, hasLength(previousRequests));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(find.text('Review launch checklist'));
    expect(find.text('Title: Launch checklist approved'), findsOneWidget);
    expect(find.text('Description: Approved from Android offline.'), findsOneWidget);
    expect(find.text('Priority: Critical'), findsOneWidget);
    expect(find.text('Status: Done'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    connected = true;
    await tap(find.byTooltip('Refresh workspaces'));
    expect(taskCreates, hasLength(1));
    await tap(find.text('Saved task drafts'));
    expect(find.text('STUDIO-2 · Prepare rollout'), findsOneWidget);
    await tap(find.text('Close'));
    await tap(find.byTooltip('Refresh workspaces'));
    expect(taskCreates, hasLength(2));
    expect(taskCreates.first.headers['X-Offline-Operation'], isNotEmpty);
    expect(taskCreates.last.headers['X-Offline-Operation'], taskCreates.first.headers['X-Offline-Operation']);
    expect(taskCreates.last.data, taskCreates.first.data);
    expect(find.text('Prepare rollout'), findsOneWidget);
    await tap(find.text('Saved task drafts'));
    expect(find.text('No saved task drafts.'), findsOneWidget);
    await tap(find.text('Close'));
    expect(statusWrites.single.data, {
      'status': 'Done',
      'title': 'Launch checklist approved',
      'description': 'Approved from Android offline.',
      'priority': 'Critical',
      'expected_updated_at': '2026-12-04T08:00:00Z',
    });
    expect(statusWrites.single.headers['X-Offline-Operation'], isNotEmpty);
    expect(find.text('Saved workspace'), findsNothing);
    expect(find.text('Launch checklist approved'), findsOneWidget);
    expect(find.text('STUDIO-1 · Done · Critical'), findsOneWidget);
    accessRevoked = true;
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(find.text('KaryaFlow PMS'));
    expect(find.text('Workspace access was removed'), findsOneWidget);
    expect(find.text('Studio launch'), findsNothing);
    expect(
      await SuiteReadCache.read(
        '${jsonEncode([api.dio.options.baseUrl, identity['id'], 35])}:pms:overview:71',
      ),
      isNull,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    online.dispose();
    offline.dispose();
  });

  final calendarChanges = ValueVariant({
    'task', 'call', 'meeting', 'completion', 'completion conflict',
  });
  testWidgets('Android syncs offline calendar changes and preserves conflicts', (
    tester,
  ) async {
    const branch = '6';
    final completing = calendarChanges.currentValue!.startsWith('completion');
    final completionConflict = calendarChanges.currentValue == 'completion conflict';
    final kind = completing ? 'task' : calendarChanges.currentValue!;
    final task = kind == 'task';
    final source = '${kind}s';
    final revisionField = task ? 'expected_task_revision' : 'expected_activity_revision';
    final dateField = switch (kind) {
      'task' => 'due_date',
      'call' => 'call_time',
      _ => 'start_time',
    };
    final scope = jsonEncode(['https://example.test/calendar-${DateTime.now().microsecondsSinceEpoch}', 4, 7]);
    final day = DateTime(2026, 11, 25);
    final start = day.toUtc().toIso8601String();
    final revision = DateTime.utc(2026, 11, 24).toIso8601String();
    final ticket = {
      'id': '$source:81',
      'recordId': 81,
      'source': source,
      'title': 'Review renewal date',
      'type': kind,
      'start': DateTime(2026, 11, 25, 10).toUtc().toIso8601String(),
      if (kind == 'meeting') 'end': DateTime(2026, 11, 25, 11, 30).toUtc().toIso8601String(),
      (task ? 'taskRevision' : 'activityRevision'): revision,
    };
    await SuiteReadCache.write('$scope:/crm/calendar:$branch:$start', [
      {'items': [ticket]},
    ]);
    final requests = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests.add(request);
          if (request.method == 'PATCH' && completing && !completionConflict) {
            ticket['status'] = 'Completed';
            return response(ticket);
          }
          if (request.method == 'PATCH') {
            return response({'detail': 'Calendar item changed on the web'}, 409);
          }
          if (request.path == '/crm/engagements/permissions') {
            return response({source: {'manage': true}});
          }
          return response({'items': [ticket]});
        }),
    );
    await api.acceptTokens({'access_token': 'qa', 'refresh_token': 'qa'});
    await tester.pumpWidget(_testApp(
      home: CrmCalendarPage(
        api: api,
        headers: const {'X-Suite-Branch': branch},
        cacheScope: scope,
        offline: true,
        initialDate: day,
        allowEdit: true,
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review renewal date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(completing ? 'Mark complete offline' : 'Reschedule $kind offline'));
    await tester.pumpAndSettle();
    if (!completing) {
      await tester.tap(find.text('26').hitTestable().first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }
    expect(requests, isEmpty);
    if (completing) {
      expect(find.textContaining(' · Completion pending'), findsOneWidget);
      await tester.tap(find.text('Review renewal date'));
      await tester.pumpAndSettle();
      expect(find.text('Completion pending'), findsOneWidget);
      expect(find.text('Mark complete offline'), findsNothing);
      await tester.state<NavigatorState>(find.byType(Navigator).last).maybePop();
      await tester.pumpAndSettle();
    }

    final pending = find.text(task ? '1 pending calendar task' : '1 pending calendar item');
    await tester.tap(pending);
    await tester.pumpAndSettle();
    if (completing) {
      expect(find.text('Completion waiting to sync'), findsOneWidget);
    }
    await tester.tap(find.text(task ? 'Sync calendar tasks' : 'Sync calendar items'));
    await tester.pumpAndSettle();
    final update = requests.singleWhere((request) => request.method == 'PATCH');
    expect(update.path, '/crm/$source/81');
    expect(update.headers['X-Suite-Branch'], branch);
    if (completing) {
      expect(update.data['expected_completion_revision'], revision);
      expect(update.data['status'], 'Completed');
      expect(DateTime.parse(update.data['completed_at'] as String).isUtc, isTrue);
      if (!completionConflict) {
        expect(pending, findsNothing);
        expect(find.textContaining(' · Completed'), findsOneWidget);
        expect(find.textContaining('Completion pending'), findsNothing);
        return;
      }
      expect(find.textContaining(' · Completion needs review'), findsOneWidget);
    } else {
      expect(update.data[revisionField], revision);
      expect(DateTime.parse(update.data[dateField] as String).toLocal(),
          DateTime(2026, 11, 26, 10));
    }
    if (kind == 'meeting') {
      expect(DateTime.parse(update.data['end_time'] as String).toLocal(),
          DateTime(2026, 11, 26, 11, 30));
    }
    expect(pending, findsOneWidget);
    expect(find.text('Calendar item changed on the web'), findsOneWidget);
    await tester.tap(find.byTooltip('Discard conflicting change'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(pending, findsNothing);
    expect(find.textContaining('Completion needs review'), findsNothing);
  }, variant: calendarChanges);

  final calendarDraftKinds = ValueVariant({'task', 'call', 'meeting'});
  testWidgets('Android syncs a saved CRM calendar item with its original key', (
    tester,
  ) async {
    const branch = '6';
    final kind = calendarDraftKinds.currentValue!;
    final task = kind == 'task';
    final source = '${kind}s';
    final endpoint = '/crm/$source';
    final subject = kind == 'call' ? '9876543210' : 'Renewal $kind saved offline';
    final (createLabel, dateField) = switch (kind) {
      'call' => ('Log call offline', 'call_time'),
      'meeting' => ('Schedule meeting offline', 'start_time'),
      _ => ('Create task offline', 'due_date'),
    };
    final scope = jsonEncode([
      'https://example.test/${DateTime.now().microsecondsSinceEpoch}',
      4,
      7,
    ]);
    final day = DateTime(2026, 11, 25);
    final writes = <RequestOptions>[];
    var connected = false;
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          if (request.path == endpoint) writes.add(request);
          if (!connected) {
            throw DioException(
              requestOptions: request,
              type: DioExceptionType.connectionError,
            );
          }
          if (request.path == endpoint) {
            if (kind == 'meeting' && writes.length == 2) {
              return response({
                'detail': {'code': 'meeting_overlap', 'message': 'Meeting overlaps the calendar'},
              }, 409);
            }
            return response({'id': 81}, 201);
          }
          if (request.path == '/crm/engagements/permissions') {
            return response({source: {'manage': true}});
          }
          return response({
            'items': [
              if (kind != 'meeting' ||
                  (writes.length == 3 &&
                      request.queryParameters['startDate'] == DateTime(2026, 11, 26).toUtc().toIso8601String()))
              {
                'id': '$source:81',
                'recordId': 81,
                'source': source,
                'title': subject,
                'type': kind,
                'start': writes.last.data[dateField],
              },
            ],
          });
        }),
    );
    await api.acceptTokens({'access_token': 'qa', 'refresh_token': 'qa'});

    Future<void> reopen() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _testApp(
          home: CrmCalendarPage(
            api: api,
            headers: const {'X-Suite-Branch': branch},
            cacheScope: scope,
            offline: true,
            initialDate: day,
            allowCreate: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await reopen();
    await tester.tap(find.text(createLabel));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, kind == 'call' ? 'Phone number' : 'Title'),
      subject,
    );
    final save = find.text(task ? 'Save task offline' : 'Save activity offline');
    if (task) {
      await tester.ensureVisible(save);
    } else {
      await tester.scrollUntilVisible(save, 160, scrollable: find.byType(Scrollable).first);
    }
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(writes, isEmpty);

    await reopen();
    final pending = find.text(task ? '1 pending calendar task' : '1 pending calendar item');
    await tester.tap(pending);
    await tester.pumpAndSettle();
    expect(find.text(subject), findsOneWidget);
    final sync = find.text(task ? 'Sync calendar tasks' : 'Sync calendar items');
    await tester.tap(sync);
    await tester.pumpAndSettle();
    expect(pending, findsOneWidget);
    expect(writes, hasLength(1));

    connected = true;
    await tester.tap(sync);
    await tester.pumpAndSettle();
    if (kind == 'meeting') {
      expect(find.text('Meeting overlaps the calendar'), findsOneWidget);
      await tester.tap(find.text(subject));
      await tester.pumpAndSettle();
      final starts = find.text('Starts');
      await tester.scrollUntilVisible(starts, 160, scrollable: find.byType(Scrollable).first);
      await tester.tap(starts);
      await tester.pumpAndSettle();
      await tester.tap(find.text('26').hitTestable().first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      final ends = find.text('Ends');
      await tester.scrollUntilVisible(ends, 160, scrollable: find.byType(Scrollable).first);
      await tester.tap(ends);
      await tester.pumpAndSettle();
      await tester.tap(find.text('26').hitTestable().first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(save, 160, scrollable: find.byType(Scrollable).first);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('Meeting overlaps the calendar'), findsNothing);
      if (sync.evaluate().isEmpty) {
        await tester.tap(pending);
        await tester.pumpAndSettle();
      }
      await tester.tap(sync);
      await tester.pumpAndSettle();
      expect(writes, hasLength(3));
      expect(writes[1].data, writes.first.data);
      expect(DateTime.parse(writes.last.data['start_time'] as String).toLocal().day, 26);
      await tester.tap(find.byTooltip('Next day'));
      await tester.pumpAndSettle();
    } else {
      expect(writes, hasLength(2));
      expect(writes.last.data, writes.first.data);
    }
    expect(find.text(subject), findsOneWidget);
    expect(pending, findsNothing);
    if (task) {
      expect(writes.last.data['import_key'], isNotEmpty);
    } else {
      expect(writes.last.headers['X-Offline-Operation'], isNotEmpty);
      expect(writes.last.headers['X-Offline-Operation'], writes.first.headers['X-Offline-Operation']);
    }
    expect(writes.last.headers['X-Suite-Organization'], '7');
    expect(writes.last.headers['X-Suite-Branch'], branch);
  }, variant: calendarDraftKinds);

  testWidgets('Android opens the CRM agenda from its saved day and branch', (
    tester,
  ) async {
    const path = '/crm/calendar';
    const scopeHeaders = {'X-Suite-Branch': '6'};
    const contactPath = '/crm/contacts/34';
    const syncPath = '/crm/meetings/17/sync';
    const integrationsPath = '/crm/calendar-integrations';
    const providerSyncPath = '$integrationsPath/12/sync';
    const conflictsPath = '$integrationsPath/12/conflicts';
    var automaticSync = true;
    String? keptVersion;
    String? syncStatus;
    final scope = jsonEncode([
      'https://example.test/agenda-${DateTime.now().microsecondsSinceEpoch}',
      4,
      7,
    ]);
    final day = DateTime(2026, 11, 25);
    final friday = DateTime(2026, 11, 27);
    final requests = <RequestOptions>[];
    final start = day.toUtc().toIso8601String();
    final end = DateTime(2026, 11, 26)
        .toUtc()
        .subtract(const Duration(milliseconds: 1))
        .toIso8601String();
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests.add(request);
          if (request.path == contactPath) {
            return response({'id': 34, 'full_name': 'Calendar QA contact'});
          }
          if (request.path == '/crm/engagements/permissions') {
            return response({'meetings': {'manage': true}});
          }
          if (request.path == syncPath && request.method == 'POST') {
            syncStatus = syncStatus == null ? 'not_configured' : 'synced';
            return response({'sync_status': syncStatus});
          }
          if (request.path == integrationsPath) {
            return response({'items': [
              {'id': 12, 'provider': 'google', 'connected': true, 'sync': {
                'enabled': automaticSync, 'importTarget': 'crm',
                'conflicts': keptVersion == null ? 1 : 0,
              }},
            ]});
          }
          if (request.path == providerSyncPath && request.method == 'PUT') {
            automaticSync = request.data['enabled'] as bool;
            return response({'enabled': automaticSync});
          }
          if (request.path == providerSyncPath && request.method == 'POST') {
            return response({'imported': 2, 'exported': 1});
          }
          if (request.path == conflictsPath) {
            return response({'items': [
              {'id': 50, 'module': 'crm',
                'local': {'title': 'Local renewal review'},
                'remote': {'subject': 'Updated renewal review'},
              },
            ]});
          }
          if (request.path == '$conflictsPath/50' && request.method == 'POST') {
            keptVersion = request.data['keep'] as String;
            return response({'queued': true});
          }
          return response({
            'items': [
              {
                'id': 'meetings:17',
                'recordId': 17,
                'source': 'meetings',
                'title': 'Renewal review',
                'entityType': 'contact',
                'entityId': 34,
                'start': start,
                'type': 'meeting',
                'category': 'Meeting',
                'status': 'Scheduled',
                'ownerId': 4,
                'syncStatus': syncStatus,
              },
              {
                'id': 'calls:19',
                'title': 'Account check-in',
                'start': start,
                'type': 'call',
                'category': 'Call',
                'status': 'Scheduled',
                'ownerId': 8,
              },
              if (request.queryParameters['startDate'] != start)
                {
                  'id': 'calls:18',
                  'title': 'Follow-up call',
                  'start': friday.toUtc().toIso8601String(),
                  'type': 'call',
                  'category': 'Call',
                  'status': 'Scheduled',
                  'ownerId': 4,
                },
            ],
          });
        }),
    );
    Future<void> show({required bool offline, String branch = '6', bool allowEdit = false}) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _testApp(
          home: CrmCalendarPage(
            api: api,
            headers: {'X-Suite-Branch': branch},
            cacheScope: scope,
            offline: offline,
            initialDate: day,
            userId: 4,
            allowEdit: allowEdit,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(offline: false);
    expect(find.text('Renewal review'), findsOneWidget);
    expect(requests.single.path, path);
    expect(requests.single.headers['X-Suite-Branch'], scopeHeaders['X-Suite-Branch']);
    expect(requests.single.queryParameters, {'startDate': start, 'endDate': end});
    await flushCrmDetailWrite('$scope:$path:6:$start');
    String lastMoment(DateTime date) => date.toUtc()
        .subtract(const Duration(milliseconds: 1))
        .toIso8601String();
    Future<void> loadPeriod(String label, DateTime first, DateTime next) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      final from = first.toUtc().toIso8601String();
      final through = lastMoment(next);
      expect(requests.last.queryParameters, {'startDate': from, 'endDate': through});
      await flushCrmDetailWrite('$scope:$path:6:$from/$through');
    }

    await loadPeriod('Week', DateTime(2026, 11, 23), DateTime(2026, 11, 30));
    final fridayCell = find.byTooltip('Friday, November 27, 2026, 1 event');
    await tester.tap(fridayCell);
    await tester.pumpAndSettle();
    expect(find.text('Follow-up call'), findsOneWidget);
    expect(requests, hasLength(2));
    await loadPeriod('Month', DateTime(2026, 10, 26), DateTime(2026, 12, 7));

    await show(offline: true);
    expect(find.text('Renewal review'), findsOneWidget);
    await tester.tap(find.text('Renewal review'));
    await tester.pumpAndSettle();
    expect(find.text('Scheduled'), findsOneWidget);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).last);
    expect(await navigator.maybePop(), isTrue);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Calendar filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All owners'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Owner 8').last);
    await tester.pumpAndSettle();
    expect(find.text('Account check-in'), findsOneWidget);
    expect(find.text('Renewal review'), findsNothing);
    await tester.tap(find.text('Reset filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Calendar filters'));
    await tester.pumpAndSettle();
    expect(find.text('Renewal review'), findsOneWidget);
    await tester.tap(find.text('Day'));
    await tester.pumpAndSettle();
    expect(find.text('Saved agenda · offline'), findsOneWidget);
    expect(find.text('Renewal review'), findsOneWidget);
    await tester.tap(find.byTooltip('Next day'));
    await tester.pumpAndSettle();
    expect(find.text('Connect to load this day.'), findsOneWidget);
    await tester.tap(find.byTooltip('Previous day'));
    await tester.pumpAndSettle();
    expect(find.text('Renewal review'), findsOneWidget);
    for (final label in ['Week', 'Month']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.text('Saved agenda · offline'), findsOneWidget);
      expect(fridayCell, findsOneWidget);
    }
    await show(offline: true, branch: '7');
    expect(find.text('Connect to load this day.'), findsOneWidget);
    expect(requests, hasLength(3));

    Future<void> openContact({required bool offline}) async {
      await show(offline: offline);
      await tester.tap(find.text('Renewal review'));
      await tester.pumpAndSettle();
      if (offline) expect(find.text('Sync to calendar'), findsNothing);
      await tester.tap(find.text('Open related record'));
      await tester.pumpAndSettle();
      expect(find.text('Calendar QA contact'), findsOneWidget);
    }

    await openContact(offline: false);
    expect(requests.last.path, contactPath);
    expect(requests.last.headers['X-Suite-Branch'], '6');
    await flushCrmDetailWrite('$scope:$contactPath:6');
    await tester.pageBack();
    await tester.pumpAndSettle();
    final liveRequests = requests.length;
    await openContact(offline: true);
    expect(find.text('Saved contact details'), findsOneWidget);
    expect(requests, hasLength(liveRequests));
    await tester.pageBack();
    await tester.pumpAndSettle();

    await show(offline: false, allowEdit: true);
    for (final message in [
      'Connect a calendar provider to sync this meeting.',
      'Meeting synced to calendar.',
    ]) {
      await tester.tap(find.text('Renewal review'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Sync to calendar'));
      await tester.tap(find.text('Sync to calendar'));
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }
    final syncs = requests.where((request) => request.path == syncPath);
    expect(syncs, hasLength(2));
    expect(syncs.map((request) => request.headers['X-Suite-Branch']), everyElement('6'));
    await tester.tap(find.byTooltip('Calendar integrations'));
    await tester.pumpAndSettle();
    expect(find.text('Calendar Integrations'), findsOneWidget);
    expect(find.text('Google Calendar'), findsOneWidget);
    await tester.tap(find.text('Automatic sync'));
    await tester.pumpAndSettle();
    expect(automaticSync, isFalse);
    expect(find.text('Sync settings saved.'), findsOneWidget);
    await tester.ensureVisible(find.text('Sync now'));
    await tester.tap(find.text('Sync now'));
    await tester.pumpAndSettle();
    expect(find.text('2 imported, 1 exported.'), findsOneWidget);
    expect(requests.where((request) => request.path == providerSyncPath).map((request) => request.method), ['PUT', 'POST']);
    await tester.ensureVisible(find.text('Review 1 calendar conflict'));
    await tester.tap(find.text('Review 1 calendar conflict'));
    await tester.pumpAndSettle();
    expect(find.text('Local renewal review'), findsOneWidget);
    expect(find.text('Updated renewal review'), findsOneWidget);
    await tester.tap(find.text('Keep calendar version'));
    await tester.pumpAndSettle();
    expect(keptVersion, 'remote');
    expect(find.text('Conflict choice saved and sync requested.'), findsOneWidget);
    expect(find.text('Review 1 calendar conflict'), findsNothing);
    expect(requests.where((request) => request.path == providerSyncPath).map((request) => request.method), ['PUT', 'POST', 'POST']);
  });

  testWidgets('Android reopens a synced ticket offline with the confirmed data', (
    tester,
  ) async {
    const branch = '6';
    const endpoint = CrmTicketDrafts.endpoint;
    final scope = 'confirmed-ticket-${DateTime.now().microsecondsSinceEpoch}';
    String listKey(String branch, {String? status, String search = ''}) =>
        '$scope:$endpoint:$branch:${Uri.encodeComponent(jsonEncode({
          'page': 1,
          'per_page': 25,
          'search': search,
          'status': ?status,
        }))}';
    const initial = {
      'id': 81,
      'subject': 'Original warranty request',
      'status': 'Open',
      'created_at': '2026-11-25T09:00:00Z',
    };
    const changes = {
      'subject': 'Confirmed warranty request',
      'status': 'Resolved',
    };
    final confirmed = {
      ...initial,
      ...changes,
      'updated_at': '2026-11-25T10:00:00Z',
    };
    for (final key in [
      listKey(branch),
      listKey(branch, status: 'Open'),
      listKey('7'),
    ]) {
      await SuiteReadCache.write(key, [
        {'items': [initial], 'pages': 1},
      ]);
    }
    final newerKey = listKey(branch, search: 'warranty');
    final newer = {
      ...confirmed,
      'subject': 'Newer warranty request',
      'updated_at': '2026-11-25T11:00:00Z',
    };
    await SuiteReadCache.write(newerKey, [
      {'items': [newer], 'pages': 1},
    ]);
    final detailsKey = '$scope:$endpoint/81:$branch';
    await SuiteReadCache.write(detailsKey, [initial]);
    final requests = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests.add(request);
          return response(confirmed);
        }),
    );
    const headers = {'X-Suite-Branch': branch};
    final drafts = CrmTicketDrafts(scope);
    await drafts.saveEdit(api, initial, changes, headers);
    await drafts.sync(api, branch: branch);
    expect(requests.single.method, 'PATCH');
    expect((await SuiteReadCache.read(detailsKey))!.single, confirmed);
    expect(
      (await SuiteReadCache.read(listKey(branch, status: 'Open')))!.single['items'],
      isEmpty,
    );
    expect((await SuiteReadCache.read(listKey('7')))!.single['items'], [initial]);
    expect((await SuiteReadCache.read(newerKey))!.single['items'], [newer]);

    await tester.pumpWidget(
      _testApp(
        home: CrmTicketsPage(
          api: api,
          headers: headers,
          cacheScope: scope,
          offline: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final subject = find.text('Confirmed warranty request');
    expect(subject, findsOneWidget);
    await tester.tap(subject);
    await tester.pumpAndSettle();
    expect(subject, findsOneWidget);
    expect(find.text('Resolved'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'newer warranty');
    await tester.tap(find.byTooltip('Submit ticket search'));
    await tester.pumpAndSettle();
    expect(find.text('Newer warranty request'), findsOneWidget);
    expect(subject, findsNothing);
    expect(requests, hasLength(1));
  });

  testWidgets('Android retries an interrupted ticket with the original number', (
    tester,
  ) async {
    const endpoint = '/crm/tickets';
    const subject = 'QA interrupted support ticket';
    const branch = '6';
    final scope = 'ticket-replay-${DateTime.now().microsecondsSinceEpoch}';
    final writes = <RequestOptions>[];
    final lookups = <RequestOptions>[];
    var connected = true;
    Json? saved;
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          if (request.method == 'POST') {
            writes.add(request);
            if (saved != null) {
              return response({'detail': 'Ticket already exists'}, 409);
            }
            saved = {'id': 81, ...request.data as Json};
            connected = false;
          }
          if (!connected) {
            throw DioException(
              requestOptions: request,
              type: DioExceptionType.connectionError,
            );
          }
          if (request.queryParameters.containsKey('ticket_number')) {
            lookups.add(request);
          }
          return response({'items': [?saved], 'pages': 1});
        }),
    );

    Future<void> waitFor(Finder finder) async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(finder, findsOneWidget);
    }

    Future<void> open({required bool offline}) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _testApp(
          home: CrmTicketsPage(
            api: api,
            headers: const {'X-Suite-Branch': branch},
            cacheScope: scope,
            offline: offline,
            canCreate: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await open(offline: false);
    final create = find.text('Create ticket');
    await waitFor(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Subject'),
      subject,
    );
    final save = find.text('Save ticket');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final pending = find.text('1 pending ticket');
    await waitFor(pending);
    await open(offline: true);
    await waitFor(pending);
    expect(writes, hasLength(1));

    connected = true;
    await tester.tap(find.text('Sync tickets'));
    await tester.pumpAndSettle();
    await waitFor(find.text(subject));
    expect(pending, findsNothing);
    expect(writes, hasLength(2));
    expect(writes.map((write) => write.path), everyElement(endpoint));
    expect(
      writes.map((write) => write.headers['X-Suite-Branch']),
      everyElement(branch),
    );
    expect(writes.last.data, writes.first.data);
    expect(
      lookups.single.queryParameters['ticket_number'],
      saved!['ticket_number'],
    );
  });

  testWidgets('Android opens saved tickets while the server refreshes', (
    tester,
  ) async {
    const endpoint = '/crm/tickets';
    const branch = '6';
    final scope = 'tickets-${DateTime.now().microsecondsSinceEpoch}';
    final query = Uri.encodeComponent(
      jsonEncode({'page': 1, 'per_page': 25, 'search': ''}),
    );
    const ticket = {
      'id': 81,
      'subject': 'Warranty replacement',
      'ticket_number': 'TCK-81',
      'status': 'Open',
      'created_at': '2026-11-25T09:00:00Z',
    };
    await SuiteReadCache.write('$scope:$endpoint:$branch:$query', [
      {'items': [ticket], 'pages': 1},
    ]);
    await SuiteReadCache.write('$scope:$endpoint/81:$branch', [
      {...ticket, 'description': 'Saved warranty claim details'},
    ]);
    await SuiteReadCache.write('$scope:/crm/contacts:$branch:picker:', [
      {
        'items': [
          {'id': 96, 'name': 'Saved warehouse contact'},
        ],
      },
    ]);

    final refresh = Completer<ResponseBody>();
    final requests = <RequestOptions>[];
    var refreshFailed = false;
    addTearDown(() {
      if (!refresh.isCompleted) refresh.complete(response({'items': []}));
    });
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests.add(request);
          if (request.method == 'PATCH') {
            return response({'detail': 'Ticket changed on the web'}, 409);
          }
          if (refreshFailed) {
            return response({
              'items': [
                {...ticket, 'status': 'Closed'},
              ],
            });
          }
          return refresh.future;
        }),
    );
    await tester.pumpWidget(
      _testApp(
        home: CrmTicketsPage(
          api: api,
          headers: const {'X-Suite-Branch': branch},
          cacheScope: scope,
          offline: false,
          canCreate: true,
          canEdit: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Saved tickets · refreshing'), findsOneWidget);
    expect(find.text('Create ticket'), findsNothing);
    await tester.tap(find.text('Warranty replacement'));
    await tester.pumpAndSettle();
    expect(find.text('Saved warranty claim details'), findsOneWidget);
    expect(find.text('Save ticket'), findsNothing);
    expect(requests.single.path, endpoint);
    expect(requests.single.headers['X-Suite-Branch'], branch);

    await tester.pageBack();
    await tester.pumpAndSettle();
    refreshFailed = true;
    refresh.complete(response({'detail': 'Service unavailable'}, 503));
    await tester.pumpAndSettle();
    expect(find.text('Saved tickets · offline'), findsOneWidget);
    expect(find.text('Warranty replacement'), findsOneWidget);
    await tester.tap(find.text('Warranty replacement'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Description'),
      'Updated warranty details offline',
    );
    final status = find.text('Open');
    await tester.ensureVisible(status);
    await tester.tap(status);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resolved').last);
    await tester.pumpAndSettle();
    final contact = find.text('Contact');
    await tester.ensureVisible(contact);
    await tester.tap(contact);
    await tester.pumpAndSettle();
    final search = find.widgetWithText(TextField, 'Find related record');
    await tester.enterText(search, 'warehouse');
    await tester.tap(find.byTooltip('Search related records'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saved warehouse contact'));
    await tester.pumpAndSettle();
    final save = find.text('Save changes offline');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('1 pending ticket'), findsOneWidget);
    expect(requests.where((request) => request.method == 'PATCH'), isEmpty);

    await tester.tap(find.text('Sync tickets'));
    await tester.pumpAndSettle();
    final update = requests.singleWhere((request) => request.method == 'PATCH');
    expect(update.path, '$endpoint/81');
    expect(update.data, {
      'status': 'Resolved',
      'description': 'Updated warranty details offline',
      'contact_id': 96,
      'expected_ticket_revision': ticket['created_at'],
    });
    expect(find.text('1 pending ticket'), findsOneWidget);
    expect(find.text('Ticket changed on the web'), findsOneWidget);
    expect(find.textContaining('Closed'), findsOneWidget);
    expect(requests.where((request) => request.path == '/crm/contacts'), isEmpty);
  });

  final engagementKinds = ValueVariant(CrmEngagementKind.values.toSet());

  testWidgets('Android reopens CRM activities and linked records offline', (
    tester,
  ) async {
    final kind = engagementKinds.currentValue!;
    final scope = 'crm-activity-${DateTime.now().microsecondsSinceEpoch}';
    const branch = '6';
    const linkedPath = '/crm/leads/42';
    const activityTitle = 'Warehouse activity';
    const leadName = 'Warehouse lead';
    late String listCacheKey;
    var denied = false;
    final requests = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests.add(request);
          if (request.path == '/crm/engagements/permissions') {
            return response({kind.name: {'view': true, 'manage': true}});
          }
          if (request.path == linkedPath) {
            return response({'id': 42, 'full_name': leadName});
          }
          final query = Uri.encodeComponent(jsonEncode(request.queryParameters));
          listCacheKey = '$scope:${kind.endpoint}:$branch:$query';
          if (denied) return response({'detail': 'Activity access denied'}, 403);
          return response({
            'items': [
              {
                'id': 7,
                'title': activityTitle,
                'lead_id': 42,
                'outcome': 'Delivery confirmed',
              },
            ],
            'pages': 1,
          });
        }),
    );

    Future<void> openActivities({
      required bool offline,
      String selected = branch,
    }) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _testApp(
          home: CrmEngagementsPage(
            api: api,
            kind: kind,
            cacheScope: scope,
            headers: {'X-Suite-Branch': selected},
            offline: offline,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> waitFor(Finder finder) async {
      final deadline = DateTime.now().add(const Duration(seconds: 8));
      while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(
        finder,
        findsOneWidget,
        reason:
            'Requests: ${requests.map((request) => request.path).toList()}. Visible text: '
            '${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).join(', ')}',
      );
    }

    Future<void> openLead() async {
      await waitFor(find.text(activityTitle));
      await tester.tap(find.text(activityTitle));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lead'));
      await tester.pumpAndSettle();
      await waitFor(find.text(leadName));
    }

    await openActivities(offline: false);
    await openLead();
    await flushCrmDetailWrite(listCacheKey);
    await flushCrmDetailWrite('$scope:$linkedPath:$branch');
    expect(requests.map((request) => request.path), [
      kind.endpoint,
      '/crm/engagements/permissions',
      linkedPath,
    ]);
    expect(
      requests.map((request) => request.headers['X-Suite-Branch']),
      everyElement(branch),
    );

    await openActivities(offline: true);
    await waitFor(find.text('Saved activities · offline'));
    await tester.tap(find.byTooltip('Group activities'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Group by outcome'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(ListTile, 'Delivery confirmed'),
      findsNWidgets(2),
    );
    await openLead();
    expect(find.text('Saved record'), findsOneWidget);

    await openActivities(offline: true, selected: '7');
    expect(find.text(activityTitle), findsNothing);
    await waitFor(find.text('Connect to load activities.'));
    expect(requests, hasLength(3));

    final alternate = '$scope:${kind.endpoint}:$branch:alternate-filter';
    final otherBranch = '$scope:${kind.endpoint}:7:alternate-filter';
    await SuiteReadCache.write(alternate, [{'items': []}]);
    await SuiteReadCache.write(otherBranch, [{'items': []}]);
    denied = true;
    await openActivities(offline: false);
    await waitFor(find.text('Activity access denied'));
    expect(await SuiteReadCache.read(listCacheKey), isNull);
    expect(await SuiteReadCache.read(alternate), isNull);
    expect(await SuiteReadCache.read(otherBranch), isNotNull);
  }, variant: engagementKinds);

  final stockConnections = ValueVariant({
    'offline', 'interrupted', 'delivery', 'transfer', 'adjustment', 'opening',
    'stock-out', 'purchase-receipt', 'stock-in',
  });

  testWidgets('Android reopens outstanding collections offline', (
    tester,
  ) async {
    final scope = 'collections-${DateTime.now().microsecondsSinceEpoch}';
    const headers = {'X-Suite-Branch': '4'};
    final outstanding = <String, dynamic>{
      'id': 17,
      'invoice_number': 'GST-17',
      'document_status': 'issued',
      'currency': 'INR',
      'balance_amount': 240,
      'collection_hold': true,
      'branch_id': 4,
    };
    var requests = 0;
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests++;
          expectSync(request.headers['X-Suite-Branch'], '4');
          return switch (request.path) {
            GstCollectionsPage.endpoint => response({
              'can_record': true,
              'items': [
                outstanding,
                {
                  ...outstanding,
                  'id': 18,
                  'invoice_number': 'GST-18',
                  'balance_amount': 0,
                },
                {
                  ...outstanding,
                  'id': 19,
                  'invoice_number': 'GST-19',
                  'document_status': 'draft',
                },
              ],
            }),
            '/srm/invoices/17' => response(outstanding),
            '/srm/business/invoices/17' => response({
              'invoice_number': 'GST-17',
              'currency': 'INR',
              'deliveries': [
                {
                  'status': 'failed',
                  'request_id': 'send-17',
                  'error': 'Mailbox unavailable',
                },
              ],
              'history': [
                {
                  'from_status': 'draft',
                  'to_status': 'approved',
                  'notes': 'Approved by finance',
                },
              ],
              'payments': [
                {
                  'receipt_id': 43,
                  'amount': 40,
                  'allocated_at': '2026-11-28T10:00:00Z',
                },
                {
                  'receipt_id': 42,
                  'amount': 10,
                  'reversed_at': '2026-11-27T10:00:00Z',
                },
              ],
            }),
            '/srm/business/invoices/17/payments' => (() {
              expectSync(request.method, 'POST');
              expectSync(request.data['amount'], '40');
              outstanding['balance_amount'] = 200;
              return response({'receipt_id': 43, 'invoice': outstanding}, 201);
            })(),
            '/srm/collections/17/control' => (() {
              expectSync(request.method, 'PUT');
              final paused = request.data['hold'] as bool;
              final reason = paused ? 'Customer dispute' : 'Review finished';
              expectSync(request.data, {
                'hold': paused,
                'reason': reason,
                'resume_at': null,
              });
              outstanding['collection_hold'] = paused;
              outstanding['collection_hold_reason'] = reason;
              return response(outstanding);
            })(),
            _ => throw StateError('Unexpected request ${request.path}'),
          };
        }),
    );
    Future<void> open({required bool offline}) async {
      await tester.pumpWidget(
        _testApp(
          home: GstCollectionsPage(
            api: api,
            scopeHeaders: headers,
            cacheScope: scope,
            offline: offline,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await open(offline: false);
    expect(find.text('GST-17'), findsOneWidget);
    expect(find.text('GST-18'), findsNothing);
    await tester.tap(find.byTooltip('Record payment for GST-17'));
    await tester.pumpAndSettle();
    final submit = find.widgetWithText(FilledButton, 'Record received payment');
    final readyBy = DateTime.now().add(const Duration(seconds: 10));
    while (tester.widget<FilledButton>(submit).onPressed == null &&
        DateTime.now().isBefore(readyBy)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Received amount'),
      '40',
    );
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    final updatedBalance = find.textContaining('INR 200');
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (updatedBalance.evaluate().isEmpty &&
        DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      updatedBalance,
      findsOneWidget,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data)
          .join(' | '),
    );
    await tester.pumpAndSettle();
    for (final (action, reason) in [
      ('Resume', 'Review finished'),
      ('Pause', 'Customer dispute'),
    ]) {
      await tester.tap(find.byTooltip('$action collections for GST-17'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Reason'),
        reason,
      );
      await tester.tap(find.widgetWithText(FilledButton, action));
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('Customer dispute'), findsOneWidget);
    await tester.tap(find.text('Outstanding only'));
    await tester.pumpAndSettle();
    expect(find.text('GST-18'), findsOneWidget);
    expect(find.text('GST-19'), findsNothing);
    await tester.enterText(find.byType(TextField), 'GST-17');
    await tester.pumpAndSettle();
    expect(find.text('GST-18'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, 'GST-17'));
    await tester.pumpAndSettle();
    expect(find.byType(GstInvoicePage), findsOneWidget);
    await tester.tap(find.text('Invoice history'));
    await tester.pumpAndSettle();
    expect(find.text('Receipt #43'), findsOneWidget);
    expect(find.textContaining('Reversed'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Mailbox unavailable'),
      180,
    );
    expect(find.textContaining('Reference send-17'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Approved by finance'),
      180,
    );
    expect(find.text('draft → approved'), findsOneWidget);
    await flushCrmDetailWrite(
      '$scope:/srm/business/invoices/17:4:payment-history',
    );
    await flushCrmDetailWrite('$scope:${GstCollectionsPage.endpoint}:4');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await open(offline: true);
    expect(find.text('Saved collections'), findsOneWidget);
    expect(find.byTooltip('Record payment for GST-17'), findsNothing);
    expect(find.byTooltip('Resume collections for GST-17'), findsNothing);
    expect(find.textContaining('Collections on hold'), findsOneWidget);
    await tester.tap(find.text('GST-17'));
    await tester.pumpAndSettle();
    expect(find.byType(GstInvoicePage), findsOneWidget);
    expect(find.text('INR 200'), findsOneWidget);
    await tester.tap(find.text('Invoice history'));
    await tester.pumpAndSettle();
    expect(find.text('Saved invoice history'), findsOneWidget);
    expect(find.text('Receipt #42'), findsOneWidget);
    expect(find.textContaining('Reversed'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Mailbox unavailable'),
      180,
    );
    expect(find.textContaining('Reference send-17'), findsOneWidget);
    expect(requests, 9);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Android reads saved payment requests offline without actions', (
    tester,
  ) async {
    final scope = 'payments-${DateTime.now().microsecondsSinceEpoch}';
    var requests = 0;
    var accessRemoved = false;
    final listingFailure = Completer<ResponseBody>();
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests++;
          if (accessRemoved && request.path == '/payment-requests/context') {
            return response({'detail': 'Temporary failure'}, 503);
          }
          if (accessRemoved && request.path == '/payment-requests') {
            return listingFailure.future;
          }
          return switch (request.path) {
            '/srm/business/collection-invoices' => response({
              'items': [
                {
                  'id': 16,
                  'invoice_number': 'GST-16',
                  'document_status': 'issued',
                },
              ],
            }),
            '/payment-requests/context' => response({
              'reference': 'GST-16',
              'currency': 'INR',
              'available_amount': '200',
              'payable': true,
            }),
            '/payment-requests' => response({
              'items': [
                {
                  'id': 2,
                  'request_id': 'request-2',
                  'currency': 'INR',
                  'amount': '100',
                  'status': 'link_ready',
                  'payment_url': 'https://pay.example.test/2',
                  'instructions': 'Use reference 16',
                },
              ],
            }),
            _ => throw StateError('Unexpected request ${request.path}'),
          };
        }),
    );
    Future<void> openDirectory({required bool offline}) async {
      await tester.pumpWidget(
        _testApp(
          home: PaymentSourceDirectory(
            api: api,
            scopeHeaders: const {'X-Suite-Branch': '4'},
            cacheScope: scope,
            offline: offline,
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (offline) expect(find.text('Saved payment sources'), findsOneWidget);
      await tester.tap(find.text('GST-16'));
      await tester.pumpAndSettle();
    }

    await openDirectory(offline: false);
    expect(find.text('INR 100'), findsOneWidget);
    expect(find.text('Save payment request'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await openDirectory(offline: true);
    expect(
      find.text('Saved payment requests · Refresh to reconnect'),
      findsOneWidget,
    );
    expect(find.text('INR 100'), findsOneWidget);
    expect(find.textContaining('Use reference 16'), findsNothing);
    expect(find.text('Save payment request'), findsNothing);
    expect(find.text('Copy request text'), findsNothing);
    expect(requests, 3);
    accessRemoved = true;
    await tester.tap(find.byTooltip('Refresh payment requests'));
    final savedAmount = find.text('INR 100');
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    do {
      await tester.pump(const Duration(milliseconds: 100));
    } while (savedAmount.evaluate().isEmpty &&
        DateTime.now().isBefore(deadline));
    expect(savedAmount, findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Save payment request'), findsNothing);
    listingFailure.complete(
      response({'detail': 'Payment access removed'}, 403),
    );
    await tester.pumpAndSettle();
    expect(find.text('Payment access removed'), findsOneWidget);
    expect(find.text('INR 100'), findsNothing);
    expect(requests, 5);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await openDirectory(offline: true);
    expect(
      find.text('No payment information saved on this device.'),
      findsOneWidget,
    );
    expect(find.text('INR 100'), findsNothing);
    expect(requests, 5);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Android saves a milestone invoice when the connection drops', (
    tester,
  ) async {
    final scope = 'milestone-invoice-${DateTime.now().microsecondsSinceEpoch}';
    var draftCreated = false;
    var requests = 0;
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests++;
          if (draftCreated) {
            throw DioException(
              requestOptions: request,
              type: DioExceptionType.connectionError,
            );
          }
          if (request.path == '/srm/billing-plans/91') {
            return response({
              'name': 'Delivery billing',
              'milestones': [
                {
                  'id': 92,
                  'name': 'Delivery',
                  'status': 'approved',
                  'amount': 50,
                },
              ],
            });
          }
          expectSync(
            request.path,
            '/srm/invoices/draft-from-billing-milestone/92',
          );
          expectSync(request.method, 'POST');
          draftCreated = true;
          return response({
            'id': 93,
            'invoice_number': 'GST-093',
            'status': 'draft',
            'lines': [
              {'description': 'Saved delivery line'},
            ],
          }, 201);
        }),
    );
    await api.acceptTokens({'access_token': 'qa', 'refresh_token': 'qa'});
    Widget app({required bool offline}) => _testApp(
      home: SalesBillingPlanPage(
        api: api,
        summary: const {'id': 91},
        scopeHeaders: const {},
        cacheScope: scope,
        offline: offline,
        canEdit: false,
        canCreateInvoice: true,
      ),
    );
    await tester.pumpWidget(app(offline: false));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions for Delivery'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generate invoice draft'));
    await tester.pumpAndSettle();
    expect(find.text('Saved delivery line'), findsOneWidget);
    final afterDraft = requests;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(offline: true));
    await tester.pumpAndSettle();
    expect(find.text('invoiced · 50'), findsOneWidget);
    await tester.tap(find.text('GST-093'));
    await tester.pumpAndSettle();
    expect(find.text('Saved delivery line'), findsOneWidget);
    expect(requests, afterDraft);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Android reopens a new order invoice offline before viewing it', (
    tester,
  ) async {
    final scope = 'order-invoice-${DateTime.now().microsecondsSinceEpoch}';
    var requests = 0;
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests++;
          return switch ((request.method, request.path)) {
            ('GET', '/srm/sales-orders/84') => response({
              'id': 84,
              'order_number': 'SO-084',
              'status': 'confirmed',
            }),
            ('POST', '/srm/invoices/draft-from-sales-order/84') => response({
              'id': 85,
              'invoice_number': 'GST-085',
              'status': 'draft',
              'lines': [
                {'description': 'Saved consulting line', 'quantity': 1},
              ],
            }, 201),
            _ => throw StateError('Unexpected request ${request.path}'),
          };
        }),
    );
    await api.acceptTokens({'access_token': 'qa', 'refresh_token': 'qa'});
    Widget app({required bool offline}) => _testApp(
      home: SalesOrderPage(
        api: api,
        summary: const {'id': 84},
        cacheScope: scope,
        offline: offline,
        invoiceBuilder: (_) => const SizedBox.shrink(),
      ),
    );
    await tester.pumpWidget(app(offline: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create invoice draft'));
    await tester.pumpAndSettle();
    expect(find.text('Open invoice'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(offline: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GST-085'));
    await tester.pumpAndSettle();
    expect(find.text('Saved consulting line'), findsOneWidget);
    expect(requests, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Android opens shared billing plans and saves details offline', (
    tester,
  ) async {
    const base = 'https://example.test/api/v1';
    final id = DateTime.now().microsecondsSinceEpoch;
    var status = 'draft';
    var detailReads = 0;
    var eligibilityReads = 0;
    num milestoneAmount = 600;
    var milestoneStatus = 'approved';
    String? milestoneDue = '2026-12-15';
    const invoice = {
      'id': 61,
      'invoice_number': 'MS-061',
      'status': 'draft',
      'currency': 'INR',
      'total_amount': 725.5,
    };
    Json plan() => {
      'id': 32,
      'name': 'Support billing',
      'status': status,
      'total_amount': 1200,
      'currency': 'INR',
    };
    final api = ApiClient(
      baseUrl: base,
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          switch (request.path) {
            case '/access/me':
              return response({
                'companyId': 7,
                'grants': {
                  'srm': {'enabled': true},
                },
              });
            case '/access/launcher-preferences':
              return response({'favorites': []});
            case '/notifications/unread-count':
              return response({'unread': 0});
            case '/srm/sales-orders':
              return response([
                {'id': 41, 'order_number': 'SO-041'},
              ]);
            case '/srm/sales-orders/41':
              return response({
                'id': 41,
                'order_number': 'SO-041',
                'billing_plan': plan(),
                'contract': {'id': 42, 'contract_number': 'CT-042'},
                'pms_project': {'id': 43, 'name': 'Support rollout'},
                'invoices': [if (milestoneStatus == 'invoiced') invoice],
              });
            case '/srm/contracts/42':
              return response({
                'id': 42,
                'contract_number': 'CT-042',
                'title': 'Support agreement',
                'status': 'active',
              });
            case '/project-management/projects/43':
              return response({
                'name': 'Support rollout',
                'progress_percent': 65,
              });
            case '/srm/engagements':
              return response([
                {'id': 40, 'name': 'Support delivery'},
              ]);
            case '/srm/engagements/40':
              return response({
                'id': 40,
                'name': 'Support delivery',
                'billing_plan': plan(),
              });
            case '/srm/billing-plans':
              return response([plan()]);
            case '/srm/billing-plans/32':
              detailReads++;
              return response({
                ...plan(),
                'milestones': [
                  {
                    'id': 45,
                    'name': 'First delivery',
                    'amount': milestoneAmount,
                    'due_date': milestoneDue,
                    'status': milestoneStatus,
                    if (milestoneStatus == 'invoiced') 'invoice_draft_id': 72,
                  },
                ],
                'invoices': [if (milestoneStatus == 'invoiced') invoice],
              });
            case '/srm/billing-plans/32/activate':
              expectSync(request.method, 'POST');
              status = 'active';
              return response(plan());
            case '/srm/billing-milestones/45':
              expectSync(request.method, 'PATCH');
              expectSync(request.data, {
                'amount': '725.50',
                'due_date': null,
                'reason': 'Updated delivery scope',
                'expected_amount': '600',
                'expected_due_date': '2026-12-15',
              });
              milestoneAmount = 725.5;
              milestoneStatus = 'pending';
              milestoneDue = null;
              return response({'id': 45});
            case '/srm/billing-milestones/45/approve':
              expectSync(request.method, 'POST');
              expectSync(milestoneStatus, 'pending');
              milestoneStatus = 'approved';
              return response({'id': 45});
            case '/srm/invoices/draft-from-billing-milestone/45':
              expectSync(request.method, 'POST');
              expectSync(milestoneStatus, 'approved');
              milestoneStatus = 'invoiced';
              return response(invoice, 201);
            case '/srm/invoices/61':
              return response(invoice);
            case '/srm/billing-plans/32/eligibility':
              eligibilityReads++;
              expectSync(request.method, 'GET');
              final today = DateTime.now().toIso8601String().split('T').first;
              expectSync(request.queryParameters, {
                'date_from': today,
                'date_to': today,
              });
              return response({
                'milestones': [
                  {
                    'name': 'Eligible delivery',
                    'amount': 600,
                    'due_date': today,
                  },
                ],
              });
            default:
              throw StateError('Unexpected request ${request.path}');
          }
        }),
    );
    await api.acceptTokens({'access_token': 'qa', 'refresh_token': 'qa'});
    final controller = AppController(api, suiteLogin: true)
      ..loading = false
      ..user = SessionUser.fromJson({
        'id': id,
        'email': 'qa@example.test',
        'role': {
          'permissions': [
            {'name': 'srm_manage'},
            {'name': 'srm_invoice_approve'},
            {'name': 'srm_invoice_create'},
          ],
        },
      });
    await tester.pumpWidget(BusinessSuiteApp(controller: controller));
    await tester.pumpAndSettle();
    Future<void> openPlan({bool fromEngagement = false}) async {
      for (final target in [
        find.text('Sales & POS'),
        find.byTooltip('Engagements'),
        if (fromEngagement) ...[
          find.text('Support delivery'),
          find.text('Open billing plan'),
        ] else ...[
          find.byTooltip('Billing plans'),
          find.text('Support billing'),
        ],
      ]) {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
    }

    await openPlan();
    expect(find.text('First delivery'), findsOneWidget);
    await tester.tap(find.text('Activate billing plan'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Activate'));
    await tester.pumpAndSettle();
    expect(find.text('Pause billing plan'), findsOneWidget);
    expect(detailReads, 2);
    final checkEligibility = find.text('Check billing eligibility');
    await tester.ensureVisible(checkEligibility);
    await tester.tap(checkEligibility);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check eligibility'));
    await tester.pumpAndSettle();
    expect(find.text('1 eligible milestone'), findsOneWidget);
    expect(find.text('Eligible delivery'), findsOneWidget);
    expect(eligibilityReads, 1);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    final milestoneActions = find.byTooltip('Actions for First delivery');
    Future<void> selectAction(String label) async {
      await tester.ensureVisible(milestoneActions);
      await tester.tap(milestoneActions);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await selectAction('Amend milestone');
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, '725.50');
    await tester.tap(find.byTooltip('Clear due date'));
    await tester.enterText(fields.last, 'Updated delivery scope');
    await tester.tap(find.text('Save amendment'));
    await tester.pumpAndSettle();
    expect(find.text('pending · 725.5'), findsOneWidget);
    await selectAction('Approve milestone');
    expect(find.text('approved · 725.5'), findsOneWidget);
    await selectAction('Generate invoice draft');
    expect(find.byType(GstInvoicePage), findsOneWidget);
    expect(find.text('MS-061'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('invoiced · 725.5'), findsOneWidget);
    expect(milestoneActions, findsNothing);
    await flushCrmDetailWrite('["$base",$id,7]:/srm/billing-plans/32:');
    for (var index = 0; index < 4; index++) {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await openPlan(fromEngagement: true);
    expect(find.text('invoiced · 725.5'), findsOneWidget);
    await flushCrmDetailWrite('["$base",$id,7]:/srm/engagements/40:');
    for (var index = 0; index < 4; index++) {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    Future<void> openOrder() async {
      for (final target in [find.text('Sales & POS'), find.text('SO-041')]) {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
    }

    Future<void> openLinkedRecord(String label) async {
      final link = find.widgetWithText(ListTile, label);
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();
    }

    Future<void> checkContractAndProject({required bool offline}) async {
      await openLinkedRecord('Contract');
      expect(find.text('Support agreement'), findsOneWidget);
      if (offline) expect(find.text('Saved contract'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await openLinkedRecord('Project');
      expect(find.text('65%'), findsOneWidget);
      if (offline) expect(find.text('Saved project overview'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    await openOrder();
    await checkContractAndProject(offline: false);
    await openLinkedRecord('Billing plan');
    expect(find.text('invoiced · 725.5'), findsOneWidget);
    await flushCrmDetailWrite('["$base",$id,7]:/srm/sales-orders/41');
    await flushCrmDetailWrite('["$base",$id,7]:/srm/contracts/42:');
    await flushCrmDetailWrite(
      '["$base",$id,7]:/project-management/projects/43:',
    );
    for (var index = 0; index < 3; index++) {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    controller.offline = true;
    await openPlan(fromEngagement: true);
    expect(find.text('Saved billing plan'), findsOneWidget);
    expect(find.text('First delivery'), findsOneWidget);
    expect(find.text('Pause billing plan'), findsNothing);
    expect(checkEligibility, findsNothing);
    expect(milestoneActions, findsNothing);
    expect(find.text('invoiced · 725.5'), findsOneWidget);
    for (var index = 0; index < 4; index++) {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await openOrder();
    await checkContractAndProject(offline: true);
    await openLinkedRecord('MS-061');
    expect(find.byType(GstInvoicePage), findsOneWidget);
    expect(find.text('MS-061'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await openLinkedRecord('Billing plan');
    expect(find.text('Saved billing plan'), findsOneWidget);
    expect(find.text('invoiced · 725.5'), findsOneWidget);
    expect(detailReads, 7);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Android GST retries a saved invoice draft with its original request ID',
    (tester) async {
      const base = 'https://example.test/api/v1';
      final id = DateTime.now().microsecondsSinceEpoch;
      final drafts = SalesOrderDrafts.gstInvoices('["$base",$id,7]');
      const branch = {'X-Suite-Branch': '6'};
      const operation = 'android-gst-draft';
      const payload = {
        'customer_id': 5,
        'lines': [
          {'description': 'Saved GST test item', 'quantity': '2'},
        ],
      };
      await drafts.save(
        operation,
        payload,
        scopeHeaders: branch,
        customerName: 'Android QA customer',
      );
      final attempts = <RequestOptions>[];
      final api = ApiClient(
        baseUrl: base,
        store: MemoryStore(),
        transport: Dio()
          ..httpClientAdapter = FakeAdapter((request) async {
            attempts.add(request);
            if (attempts.length == 1) {
              throw DioException(
                requestOptions: request,
                type: DioExceptionType.connectionError,
              );
            }
            return response({'id': 24, 'status': 'draft'}, 201);
          }),
      );
      await api.acceptTokens({
        'access_token': 'device-qa',
        'refresh_token': 'device-qa',
      });
      await tester.pumpWidget(
        _testApp(
          home: SalesOrderDraftsPage(api: api, drafts: drafts),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Awaiting sync'), findsOneWidget);
      await tester.tap(find.text('Sync GST drafts').hitTestable());
      await tester.pumpAndSettle();
      expect(attempts, hasLength(1));
      expect((await drafts.entries()).single['operation'], operation);
      await tester.tap(find.text('Sync GST drafts').hitTestable());
      await tester.pumpAndSettle();
      expect(attempts, hasLength(2));
      for (final request in attempts) {
        expect(request.path, '/srm/invoices/manual');
        expect(request.method, 'POST');
        expect(request.headers['X-Suite-Organization'], '7');
        expect(request.headers['X-Suite-Branch'], '6');
        expect(request.data, {...payload, 'request_id': operation});
      }
      expect(find.text('No saved GST drafts'), findsOneWidget);
      expect(await drafts.entries(), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Android creates and syncs a purchase draft from saved choices', (
    tester,
  ) async {
    const base = 'https://example.test/api/v1';
    final scope = '["$base",${DateTime.now().microsecondsSinceEpoch},7]';
    const branch = '6';
    final choices = '$scope:purchase-choices:$branch';
    await SuiteReadCache.write('$choices:vendor', [
      {'id': 22, 'name': 'Saved supplier'},
    ]);
    await SuiteReadCache.write('$choices:product', [
      {'id': 3, 'item_name': 'Saved paper', 'sku': 'PAPER-3', 'barcode': '0004819'},
    ]);
    await SuiteReadCache.write('$choices:warehouses', [
      {'id': 6, 'warehouse_name': 'Saved warehouse'},
    ]);
    final writes = <RequestOptions>[];
    final api = ApiClient(
      baseUrl: base,
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          writes.add(request);
          return writes.length == 1
              ? response({'detail': 'Temporarily unavailable'}, 503)
              : response({'id': 9, 'status': 'draft'}, 201);
        }),
    );
    await api.acceptTokens({'access_token': 'qa', 'refresh_token': 'qa'});
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      _testApp(navigatorKey: navigator, home: const Scaffold()),
    );
    final result = navigator.currentState!.push<Json>(
      MaterialPageRoute(
        builder: (_) => InventoryPurchaseOrderForm(
          api: api,
          scopeHeaders: const {'X-Suite-Branch': branch},
          cacheScope: scope,
          offline: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final finder = find.text(label).last;
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (find.text(label).evaluate().isEmpty &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
      expect(find.text(label), findsWidgets);
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap('Choose vendor');
    await tap('Saved supplier');
    await tap('Choose product');
    await tester.enterText(find.byType(TextField).last, '0004819');
    await tester.tap(find.byTooltip('Search products'));
    await tester.pumpAndSettle();
    await tap('Saved paper');
    await tap('Warehouse');
    await tap('Saved warehouse');
    await tap('Save draft offline');
    expect(await result.timeout(const Duration(seconds: 30)), {'local': true});
    expect(writes, isEmpty);
    final drafts = SalesOrderDrafts.purchaseOrders(scope);
    final saved = (await drafts.entries()).single;
    expect(saved['branch'], branch);
    expect(saved['payload']['vendor_id'], 22);
    await drafts.sync(api);
    expect((await drafts.entries()).single['operation'], saved['operation']);
    await drafts.sync(api);
    expect(await drafts.entries(), isEmpty);
    expect(writes, hasLength(2));
    for (final request in writes) {
      expect(
        request.path,
        '/srm/procurement/purchase-orders/drafts/offline-create',
      );
      expect(request.headers['X-Suite-Organization'], '7');
      expect(request.headers['X-Suite-Branch'], branch);
      expect(request.headers['X-Offline-Operation'], saved['operation']);
      expect(request.data, saved['payload']);
    }
  });

  testWidgets('Android pipeline renders saved deals during refresh', (
    tester,
  ) async {
    final scope = 'pipeline-${DateTime.now().microsecondsSinceEpoch}';
    const pipelines = '/crm/pipelines?per_page=100';
    const stages =
        '/crm/pipeline-stages?pipeline_id=2&sort_by=position&sort_order=asc&per_page=100';
    const deals = '/crm/deals?pipeline_id=2&page=1&per_page=25';
    final cached = {
      pipelines: [
        {'id': 2, 'name': 'Saved sales pipeline', 'is_default': true},
      ],
      stages: [
        {'id': 4, 'name': 'Qualified'},
      ],
      deals: [
        {'id': 83, 'name': 'Saved pipeline deal'},
      ],
    };
    for (final entry in cached.entries) {
      await SuiteReadCache.write('$scope:${entry.key}:', [
        {'items': entry.value, 'total': entry.value.length},
      ]);
    }
    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final requests = <String>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests.add(request.path);
          await gate.future;
          return response({
            'items': request.path == deals
                ? [
                    {'id': 83, 'name': 'Refreshed pipeline deal'},
                  ]
                : cached[request.path],
            'total': 1,
          });
        }),
    );
    await tester.pumpWidget(
      _testApp(
        home: CrmPipelinePage(
          api: api,
          scopeHeaders: const {},
          cacheScope: scope,
          offline: false,
          canMove: true,
          dealBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    );
    Future<void> waitFor(String label) async {
      final finder = find.text(label);
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
      expect(finder, findsOneWidget, reason: 'Requested: $requests');
    }

    await waitFor('Saved pipeline deal');
    await waitFor('Qualified');
    expect(requests.toSet(), containsAll(cached.keys));
    expect(find.byTooltip('Move Saved pipeline deal'), findsNothing);
    gate.complete();
    await waitFor('Refreshed pipeline deal');
    expect(find.byTooltip('Move Refreshed pipeline deal'), findsOneWidget);
    await Future.wait(
      cached.keys.map((path) => flushCrmDetailWrite('$scope:$path:')),
    );
    final saved = await SuiteReadCache.read('$scope:$deals:');
    expect(
      (saved?.single['items'] as List).single['name'],
      'Refreshed pipeline deal',
    );
  });

  testWidgets('Android shows a saved CRM contact while refresh is pending', (
    tester,
  ) async {
    const path = '/crm/contacts/33';
    final scope = 'crm-cache-first-${DateTime.now().microsecondsSinceEpoch}';
    await SuiteReadCache.write('$scope:$path:', [
      {'full_name': 'Saved contact from SQLite'},
    ]);
    final responseReady = Completer<void>();
    String? requestedPath;
    String? transportError;
    int? responseStatus;
    addTearDown(() {
      if (!responseReady.isCompleted) responseReady.complete();
    });
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requestedPath = request.path;
          await responseReady.future;
          return response({'id': 33, 'full_name': 'Live contact from API'});
        })
        ..interceptors.add(
          InterceptorsWrapper(
            onError: (error, handler) {
              transportError = '${error.type}: ${error.error}';
              handler.next(error);
            },
          ),
        ),
    )..onResponse = (_, _, status) => responseStatus = status;
    await tester.pumpWidget(
      _testApp(
        home: CrmContactPage(
          api: api,
          summary: const {'id': 33, 'full_name': 'List summary'},
          offline: false,
          scopeHeaders: const {},
          cacheScope: scope,
          canEdit: true,
        ),
      ),
    );
    final saved = find.text('Saved contact from SQLite');
    Future<void> waitForContact(Finder finder) async {
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while ((requestedPath == null || finder.evaluate().isEmpty) &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
      expect(
        finder,
        findsOneWidget,
        reason:
            'Request: $requestedPath, HTTP status: $responseStatus. '
            'Transport error: $transportError. '
            'Visible text: ${tester.widgetList<Text>(find.byType(Text)).map((widget) => widget.data).join(', ')}',
      );
    }

    await waitForContact(saved);
    expect(requestedPath, path);
    expect(find.text('Edit contact'), findsNothing);
    responseReady.complete();
    await waitForContact(find.text('Live contact from API'));
    expect(find.text('Edit contact'), findsOneWidget);
  });

  testWidgets('Android saves and syncs a CRM task status from offline', (
    tester,
  ) async {
    const base = 'https://example.test/api/v1';
    const taskPath = '/project-management/tasks/21';
    const stamp = '2026-11-27T09:00:00Z';
    final scope = '["$base",${DateTime.now().microsecondsSinceEpoch},7]';
    final queue = CrmOfflineEdits.withTaskSnapshots(scope);
    final requests = <RequestOptions>[];
    var connected = false;
    var status = 'To Do';
    final api = ApiClient(
      baseUrl: base,
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests.add(request);
          expect(connected, isTrue);
          expect(request.path, taskPath);
          if (request.method == 'PATCH') status = 'Done';
          return response({
            'id': 21,
            'title': 'CRM follow-up',
            'status': status,
            'updated_at': stamp,
          });
        }),
    );
    await api.acceptTokens({
      'access_token': 'device-qa',
      'refresh_token': 'device-qa',
    });
    await SuiteReadCache.write('$scope:$taskPath:3', [
      {
        'id': 21,
        'title': 'CRM follow-up',
        'status': 'To Do',
        'updated_at': stamp,
      },
    ]);
    final listScope = '$scope:/project-management/tasks';
    await SuiteReadCache.writePage(listScope, 2, [
      {
        'id': 21,
        'title': 'CRM follow-up',
        'status': 'To Do',
        'updated_at': stamp,
      },
    ]);
    Future<void> open(bool offline) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _testApp(
          home: CrmTaskPage(
            api: api,
            summary: const {'id': 21},
            offline: offline,
            scopeHeaders: const {'X-Suite-Branch': '3'},
            cacheScope: scope,
            canEdit: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> waitFor(Finder finder) async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(finder, findsOneWidget);
    }

    await open(true);
    final change = find.text('Change status');
    await waitFor(change);
    await tester.tap(change);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await waitFor(find.text('Waiting to sync'));
    final receipt = (await queue.pendingTask(21))?['operation'];
    expect(receipt, isNotNull);
    expect(requests, isEmpty);

    await open(true);
    await waitFor(find.text('Saved status Done'));
    expect(requests, isEmpty);

    connected = true;
    await queue.sync(api);
    final sent = requests.singleWhere((request) => request.method == 'PATCH');
    expect(sent.headers['X-Offline-Operation'], receipt);
    expect(sent.headers['X-Suite-Branch'], '3');
    expect(sent.headers['X-Suite-Organization'], '7');
    expect(sent.data, {'status': 'Done', 'expected_updated_at': stamp});
    expect(await queue.pendingTask(21), isNull);
    expect(
      (await SuiteReadCache.readPages(listScope))?.single['status'],
      'Done',
    );
    expect(
      (await SuiteReadCache.read('$scope:$taskPath:3'))?.single['status'],
      'Done',
    );
    await waitFor(find.text('Done'));
    expect(find.text('Waiting to sync'), findsNothing);
    expect(requests, hasLength(1));
  });

  final customerConflict = ValueVariant<bool>({false, true});
  testWidgets('Android retains CRM contact, deal, and customer details offline', (
    tester,
  ) async {
    final scope =
        '["https://example.test/api/v1",${DateTime.now().microsecondsSinceEpoch},7]';
    var connected = true;
    final conflict = customerConflict.currentValue!;
    var customerName = 'Cached customer';
    var version = 'customer-v1';
    final edits = <RequestOptions>[];

    Map<String, dynamic>? receipt;
    final requests = <String>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests.add(request.path);
          if (!connected) throw StateError('Offline request ${request.path}');
          if (request.method == 'PATCH') {
            edits.add(request);
            if (receipt != null) return response(receipt!);
            if (version != 'customer-v1') {
              return response({
                'detail': 'Customer changed on the server',
              }, 409);
            }
            customerName = 'Offline customer edit';
            version = 'customer-v2';
            receipt = {'id': 7, 'name': customerName, 'version': version};
            return response({'detail': 'Response lost after saving'}, 503);
          }
          return switch (request.path) {
            '/crm/contacts/4' => response({
              'id': 4,
              'full_name': 'Cached contact',
              'timeline': [
                {'title': 'Requested a quote', 'occurredAt': '2026-11-27'},
              ],
            }),
            '/crm/deal-workspace/9/record' => response({
              'id': 9,
              'name': 'Cached deal',
              'description': 'Annual support renewal',
            }),
            '/master-data/companies/7' => response({
              'id': 7,
              'name': customerName,
              'version': version,
              'canEdit': true,
              'contacts': [
                {'name': 'Customer representative'},
              ],
            }),
            _ => throw StateError('Unexpected request ${request.path}'),
          };
        }),
    );
    await api.acceptTokens({'access_token': 'qa', 'refresh_token': 'qa'});

    Future<void> open(Widget page) async {
      await tester.pumpWidget(_testApp(home: page));
      await tester.pumpAndSettle();
    }

    for (final offline in [false, true]) {
      connected = !offline;
      await open(
        CrmContactPage(
          api: api,
          summary: const {'id': 4},
          offline: offline,
          cacheScope: scope,
          canEdit: true,
          scopeHeaders: const {},
        ),
      );
      expect(find.text('Requested a quote'), findsOneWidget);
      expect(
        find.text('Edit contact'),
        offline ? findsNothing : findsOneWidget,
      );
      await open(
        CrmDealPage(
          api: api,
          summary: const {'id': 9},
          offline: offline,
          cacheScope: scope,
          canMove: true,
          scopeHeaders: const {},
        ),
      );
      expect(find.text('Annual support renewal'), findsOneWidget);
      expect(
        find.text('Review stage move'),
        offline ? findsNothing : findsOneWidget,
      );
      await open(
        CrmCustomerPage(
          api: api,
          summary: const {'id': 7},
          offline: offline,
          cacheScope: scope,
          scopeHeaders: const {'X-Suite-Branch': '3'},
        ),
      );
      expect(find.text('Customer representative'), findsOneWidget);
    }
    expect(requests, [
      '/crm/contacts/4',
      '/crm/deal-workspace/9/record',
      '/master-data/companies/7',
    ]);
    await tester.tap(find.text('Edit customer').hitTestable());
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Customer name'),
      'Offline customer edit',
    );
    final save = find.text('Save edit offline');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Customer edit saved · awaiting sync'), findsOneWidget);
    expect(customerName, 'Cached customer');
    expect(requests, hasLength(3));
    if (conflict) {
      customerName = 'Customer edited in web';
      version = 'customer-web-v2';
    }
    connected = true;
    await tester.tap(find.text('Sync now').hitTestable());
    await tester.pumpAndSettle();
    if (!conflict) {
      expect(find.text('Customer edit saved · awaiting sync'), findsOneWidget);
      expect(customerName, 'Offline customer edit');
      customerName = 'Customer edited in web after sync';
      version = 'customer-web-v3';
      await tester.tap(find.text('Sync now').hitTestable());
      await tester.pumpAndSettle();
    }
    expect(edits, hasLength(conflict ? 1 : 2));
    final operationId = edits.first.headers['X-Offline-Operation'];
    expect(operationId, isA<String>().having((id) => id.isNotEmpty, 'nonempty', true));
    for (final request in edits) {
      expect(request.path, '/master-data/companies/7');
      expect(request.headers['X-Suite-Branch'], '3');
      expect(request.headers['X-Suite-Organization'], '7');
      expect(request.headers['X-Offline-Operation'], operationId);
      expect(request.queryParameters['source'], 'crm');
      expect(request.data, {
        'name': 'Offline customer edit',
        'version': 'customer-v1',
      });
    }
    expect(
      customerName,
      conflict ? 'Customer edited in web' : 'Customer edited in web after sync',
    );
    expect(find.text(customerName), findsOneWidget);
    if (conflict) {
      expect(find.text('Saved customer edit needs review'), findsOneWidget);
      expect(
        (await CrmOfflineEdits(scope).pendingCustomer(7))?['body']['name'],
        'Offline customer edit',
      );
      await tester.tap(find.text('Discard').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Customer edited in web'), findsOneWidget);
      expect(find.text('Saved customer edit needs review'), findsNothing);
    }
    expect(find.text('Customer edit saved · awaiting sync'), findsNothing);
    expect(await CrmOfflineEdits(scope).pendingCustomer(7), isNull);
    connected = false;
    await open(
      CrmCustomerPage(
        api: api,
        summary: const {'id': 7},
        offline: true,
        cacheScope: scope,
        scopeHeaders: const {'X-Suite-Branch': '3'},
      ),
    );
    expect(find.text(customerName), findsOneWidget);
  }, variant: customerConflict);

  testWidgets('Android opens and activates a contract from Sales & POS', (
    tester,
  ) async {
    var status = 'draft';
    var engagementStatus = 'active';
    var activations = 0;
    var historyRequests = 0;
    var projectRequests = 0;
    var handoffs = 0;
    final transportErrors = <String>[];
    Json engagement() => {
      'id': 22,
      'name': 'Site deployment',
      'engagement_number': 'ENG-022',
      if (handoffs > 0) 'pms_project_id': 47,
      'customer_id': 18,
      'status': engagementStatus,
      'billing_type': 'fixed_fee',
    };
    Json contract() => {
      'id': 4,
      'title': 'Support renewal',
      'contract_number': 'CTR-004',
      'status': status,
      'terms': 'Annual maintenance',
      'customer_id': 18,
      'sales_order': {'id': 9, 'order_number': 'SO-009'},
      'engagement': engagement(),
      'invoices': [
        {'id': 12, 'invoice_number': 'INV-012'},
      ],
    };
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onError: (error, handler) {
              transportErrors.add(
                '${error.requestOptions.uri}: ${error.error}',
              );
              handler.next(error);
            },
          ),
        )
        ..httpClientAdapter = FakeAdapter((request) async {
          if (request.path == '/srm/engagements/22/timeline') {
            historyRequests++;
          }
          if (request.path == '/project-management/projects/47') {
            projectRequests++;
          }
          if (request.path == '/srm/engagements/22/create-pms-project') {
            expectSync(request.method, 'POST');
            handoffs++;
            return response({
              'project': {'id': 47},
            });
          }
          if (request.path == '/srm/engagements/22/lifecycle/close') {
            expectSync(request.method, 'POST');
            expectSync(request.data, {'reason': 'Work accepted'});
            engagementStatus = 'closed';
            return response(engagement());
          }
          if (request.path == '/srm/contracts/4/activate') {
            expectSync(request.method, 'POST');
            activations++;
            status = 'active';
            return response(contract());
          }
          if (request.path == '/master-data/companies/18') {
            expectSync(request.queryParameters['source'], 'srm');
          }
          return switch (request.path) {
            '/access/me' => response({
              'companyId': 7,
              'grants': {
                'srm': {
                  'enabled': true,
                  'actions': ['view', 'edit'],
                },
              },
            }),
            '/notifications/unread-count' => response({'unread': 0}),
            '/access/launcher-preferences' => response({
              'favorites': ['srm'],
            }),
            '/srm/sales-orders' => response({'items': []}),
            '/srm/contracts' => response([contract()]),
            '/srm/contracts/4' => response(contract()),
            '/srm/engagements' => response([engagement()]),
            '/srm/engagements/22' => response(engagement()),
            '/project-management/projects/47' => response({
              'id': 47,
              'name': 'Delivery rollout',
              'project_key': 'DEPLOY',
              'progress_percent': 65,
            }),
            '/srm/engagements/22/timeline' => response({
              'audit': [
                {
                  'entity_type': 'sales_order',
                  'action': 'close',
                  'after_json': {'reason': 'Order-only event'},
                },
                {
                  'entity_type': 'engagement',
                  'action': 'close',
                  'actor_user_id': 7,
                  'after_json': {'reason': 'Work accepted'},
                },
              ],
            }),
            '/master-data/companies/18' => response({
              'id': 18,
              'name': 'Shared contract customer',
              'version': 'customer-v1',
              'canEdit': true,
              'industry': 'Property services',
            }),
            '/srm/sales-orders/9' => response({
              'order_number': 'SO-009',
              'terms': 'Linked order terms',
              'engagement': engagement(),
            }),
            '/srm/invoices/12' => response({
              'invoice_number': 'INV-012',
              'lines': [
                {'description': 'Linked invoice service'},
              ],
            }),
            _ => throw StateError('Unexpected request ${request.path}'),
          };
        }),
    );
    await api.acceptTokens({'access_token': 'qa', 'refresh_token': 'qa'});
    final controller = AppController(api, suiteLogin: true)
      ..loading = false
      ..user = SessionUser.fromJson({
        'id': DateTime.now().microsecondsSinceEpoch,
        'email': 'qa@example.test',
        'role': {
          'permissions': [
            {'name': 'srm_manage'},
          ],
        },
      });
    await tester.pumpWidget(BusinessSuiteApp(controller: controller));
    await tester.pumpAndSettle();
    for (final target in [
      find.text('Favorites (1)'),
      find.text('Sales & POS'),
      find.byTooltip('Contracts'),
      find.text('Support renewal'),
    ]) {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (target.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    expect(find.text('Annual maintenance', findRichText: true), findsOneWidget);
    await tester.tap(find.text('Activate contract'));
    await tester.pumpAndSettle();
    expect(activations, 1);
    expect(find.text('active', findRichText: true), findsOneWidget);
    expect(find.text('Activate contract'), findsNothing);
    for (final (link, detail) in const [
      ('Open customer', 'Shared contract customer'),
      ('SO-009', 'Linked order terms'),
      ('ENG-022', 'Site deployment'),
      ('INV-012', 'Linked invoice service'),
    ]) {
      final tile = find.widgetWithText(ListTile, link);
      await tester.scrollUntilVisible(
        tile,
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();
      final expected = find.text(detail, findRichText: true);
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (expected.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        expected,
        findsOneWidget,
        reason:
            '$transportErrors | ${tester.widgetList<Text>(find.byType(Text)).map((value) => value.data).join(' | ')}',
      );
      expect(find.text('Edit customer'), findsNothing);
      if (link == 'SO-009') {
        final engagementLink = find.text('Engagement');
        await tester.scrollUntilVisible(engagementLink, 200);
        await tester.tap(engagementLink);
        await tester.pumpAndSettle();
        expect(find.text('Site deployment'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    final live = tester.widget<SalesContractPage>(
      find.byType(SalesContractPage),
    );
    await flushCrmDetailWrite(
      "${live.cacheScope}:/srm/contracts/4:${live.scopeHeaders['X-Suite-Branch'] ?? ''}",
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('CTR-004 · active'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Engagements'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Site deployment'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Create delivery project'), 200);
    await tester.tap(find.text('Create delivery project'));
    await tester.pumpAndSettle();
    expect(find.text('Delivery rollout'), findsOneWidget);
    expect(find.text('65%'), findsOneWidget);
    expect(handoffs, 1);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Open customer'), 200);
    await tester.tap(find.text('Open customer'));
    await tester.pumpAndSettle();
    expect(find.text('Shared contract customer'), findsOneWidget);
    expect(find.text('Edit customer'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    final close = find.text('Close engagement');
    await tester.scrollUntilVisible(close, 200);
    await tester.tap(close);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Work accepted');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(engagementStatus, 'closed', reason: '$transportErrors');
    await tester.scrollUntilVisible(find.text('Reopen engagement'), 200);
    await tester.ensureVisible(find.text('Lifecycle history'));
    await tester.tap(find.text('Lifecycle history'));
    await tester.pumpAndSettle();
    expect(find.text('Engagement closed'), findsOneWidget);
    expect(find.textContaining('Work accepted'), findsOneWidget);
    expect(find.textContaining('Order-only event'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('ENG-022 · closed'), findsOneWidget);
    await tester.pumpWidget(
      _testApp(
        home: SalesContractPage(
          api: api,
          summary: const {'id': 4},
          scopeHeaders: live.scopeHeaders,
          cacheScope: live.cacheScope,
          offline: true,
          canEdit: true,
          onChanged: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Saved contract'), findsOneWidget);
    expect(find.text('Annual maintenance', findRichText: true), findsOneWidget);
    expect(find.text('Activate contract'), findsNothing);
    final engagementTile = find.widgetWithText(ListTile, 'ENG-022');
    await tester.scrollUntilVisible(
      engagementTile,
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(engagementTile);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Lifecycle history'), 200);
    await tester.tap(find.text('Lifecycle history'));
    await tester.pumpAndSettle();
    expect(find.text('Saved lifecycle history'), findsOneWidget);
    expect(find.textContaining('Work accepted'), findsOneWidget);
    expect(historyRequests, 1);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Open delivery project'));
    await tester.tap(find.text('Open delivery project'));
    await tester.pumpAndSettle();
    expect(find.text('Saved project overview'), findsOneWidget);
    expect(find.text('Delivery rollout'), findsOneWidget);
    expect(projectRequests, 1);
  });

  testWidgets('Android reopens stock activity reports offline', (tester) async {
    var connected = true;
    var priceListSaved = false;
    var bomRefreshFailed = false;
    var productionRefreshFailed = false;
    final priceWrites = <RequestOptions>[];
    final productionWrites = <RequestOptions>[];
    final productionPosts = <RequestOptions>[];
    final bomWrites = <RequestOptions>[];
    final requests = <String>[];
    final transport = Dio()
      ..httpClientAdapter = FakeAdapter((request) async {
        requests.add(request.path);
        if (!connected) throw StateError('Offline request ${request.path}');
        if (request.method == 'POST' &&
            request.path == '/srm/inventory/manufacturing/bom') {
          bomWrites.add(request);
          if (bomWrites.length == 1) return response({'detail': 'Confirmation unavailable'}, 503);
          if (request.data['bom_name'] == 'Queued carton kit') {
            return response({
              'id': 55,
              'bom_number': 'BOM-55',
              'bom_name': 'Queued carton kit',
            }, 201);
          }
          return response({
            'id': 54,
            'bom_number': 'BOM-54',
            'bom_name': 'Carton kit',
          }, 201);
        }
        if (request.method == 'POST' &&
            request.path == '/srm/inventory/manufacturing/orders') {
          productionWrites.add(request);
          if (productionWrites.length == 1) return response({'detail': 'Confirmation unavailable'}, 503);
          if (request.data['planned_quantity'] == '5') {
            return response({
              'id': 56,
              'production_number': 'MFG-56',
              'status': 'planned',
              'planned_quantity': 5,
            }, 201);
          }
          return response({
            'id': 53,
            'production_number': 'MFG-53',
            'status': 'planned',
            'planned_quantity': 4,
          }, 201);
        }
        if (request.method == 'POST' &&
            request.path == '/srm/inventory/manufacturing/orders/53/post') {
          productionPosts.add(request);
          if (productionPosts.length == 1) {
            return response({'detail': 'Confirmation unavailable'}, 503);
          }
          return response({
            'production_order': {
              'id': 53,
              'status': 'completed',
              'completed_quantity': 4,
            },
            'movements': [{'product_id': 11}],
          });
        }
        if (request.method == 'GET' &&
            request.path == '/srm/inventory/manufacturing/bom' &&
            bomWrites.length == 2 &&
            !bomRefreshFailed) {
          bomRefreshFailed = true;
          return response({'detail': 'Refresh unavailable after BOM save'}, 503);
        }
        if (request.method == 'GET' &&
            request.path == '/srm/inventory/manufacturing/orders' &&
            productionWrites.length == 2 &&
            !productionRefreshFailed) {
          productionRefreshFailed = true;
          return response({'detail': 'Refresh unavailable after order save'}, 503);
        }
        if (request.method == 'GET' &&
            request.path == '/srm/inventory/manufacturing/orders' &&
            productionPosts.isNotEmpty) {
          return response({'detail': 'Refresh unavailable after posting'}, 503);
        }
        if (request.path == '/srm/pricing/price-lists') {
          if (request.method == 'POST') {
            priceWrites.add(request);
            final name = (request.data as Json)['price_list_name'];
            priceListSaved = true;
            return response({
              'id': name == 'Queued Android prices' ? 33 : 32,
              'price_list_name': name,
              'price_list_code': name == 'Queued Android prices' ? 'PL-33' : 'PL-32',
              'active': true,
            }, 201);
          }
          if (priceListSaved) return response({'detail': 'Unavailable'}, 503);
        }
        return switch (request.path) {
          '/access/me' => response({
            'companyId': 7,
            'grants': {
              'srm': {
                'enabled': true,
                'permissions': ['srm_manage'],
                'actions': ['create'],
              },
            },
          }),
          '/notifications/unread-count' => response({'unread': 0}),
          '/access/launcher-preferences' => response({
            'favorites': ['srm'],
          }),
          '/branches/context' => response({
            'branches': [
              {'id': 21, 'name': 'North', 'is_active': true},
              {'id': 22, 'name': 'South', 'is_active': true},
            ],
          }),
          InventoryStockReceipts.reorderEndpoint => response({
            'items': [
              {
                'id': 4,
                'item_name': switch (request.headers['X-Suite-Branch']) {
                  '21' => 'North alert',
                  '22' => 'South alert',
                  _ => 'Company alert',
                },
                'current_quantity': 1,
                'reorder_threshold': 3,
              },
            ],
          }),
          '/srm/pricing/price-lists' => response({
            'items': [
              {
                'id': 31,
                'price_list_name': 'Wholesale rates',
                'price_list_code': 'PL-31',
                'channel': 'dealer',
                'customer_type': 'business',
                'currency': 'INR',
                'priority': 10,
                'active': true,
                'effective_from': '2026-11-01',
                'lines': [
                  {
                    'item_name': 'Wholesale carton',
                    'sku': 'CT-10',
                    'min_quantity': 12,
                    'price': 24,
                    'discount_percent': 5,
                    'tax_inclusive': true,
                  },
                ],
              },
            ],
          }),
          '/srm/inventory/manufacturing/bom' => response({
            'items': [
              if (bomWrites.isNotEmpty)
                {'id': 54, 'bom_number': 'BOM-54', 'bom_name': 'Carton kit'},
              {
                'id': 51,
                'bom_number': 'BOM-51',
                'bom_name': 'Carton assembly',
                'finished_product_id': 11,
                'finished_product': {'item_name': 'Assembled carton'},
                'components': [
                  {
                    'component_product_id': 4,
                    'component_product': {'item_name': 'Packaging board'},
                    'warehouse': {'warehouse_name': 'Component store'},
                    'quantity': 12,
                    'scrap_percent': 2,
                  },
                ],
                'output_quantity': 6,
                'status': 'active',
              },
            ],
          }),
          '/srm/inventory/manufacturing/orders' => response({
            'items': [
              if (productionWrites.isNotEmpty)
                {
                  'id': 53,
                  'production_number': 'MFG-53',
                  'bom_id': 51,
                  'bom': {'bom_name': 'Carton assembly'},
                  'finished_product': {'item_name': 'Assembled carton'},
                  'warehouse': {'warehouse_name': 'Finished goods store'},
                  'order_date': '2026-12-02',
                  'planned_quantity': 4,
                  'status': 'planned',
                  'completed_quantity': 0,
                },
              {
                'id': 52,
                'production_number': 'MFG-52',
                'bom_id': 51,
                'planned_quantity': 12,
                'completed_quantity': 3,
                'status': 'partially_completed',
              },
            ],
          }),
          '/srm/inventory/reports/stock-summary' => response({
            'items': [
              {
                'id': 4,
                'item_name': switch (request.headers['X-Suite-Branch']) {
                  '21' => 'North stock',
                  '22' => 'South stock',
                  _ => 'Sample inventory item',
                },
              },
            ],
          }),
          InventoryStockReceipts.warehouseStockEndpoint ||
          InventoryStockReceipts.valuationEndpoint => response({
            'items': [
              {
                'id': 4,
                'item_name': switch (request.headers['X-Suite-Branch']) {
                  '21' => 'North warehouse item',
                  '22' => 'South warehouse item',
                  _ => 'Company warehouse item',
                },
                'stock_value':
                    request.headers['X-Suite-Branch'] == '21' ? 120 : 240,
                'currency': 'INR',
              },
            ],
          }),
          '/srm/inventory/warehouses' => response({
            'items': [
              {'id': 5, 'warehouse_name': 'Sample warehouse'},
            ],
          }),
          '/srm/sales-orders' ||
          '/srm/inventory/items' => response({
            'items': [
              {'id': 4, 'item_name': 'Sample inventory item'},
              {'id': 11, 'item_name': 'Carton component'},
              {'id': 12, 'item_name': 'Retired carton', 'active': false},
            ],
          }),
          final path
              when InventoryStockReceipts.activityReports.containsKey(path) =>
            response({
              'items': [
                {
                  'id': 4,
                  'item_name': switch (request.headers['X-Suite-Branch']) {
                    '21' => 'North activity item',
                    '22' => 'South activity item',
                    _ => 'Cached activity item',
                  },
                  'last_movement_date': '2026-01-05',
                  'age_days': 101,
                  'quantity_out': 4,
                  'movement_class': 'slow',
                },
              ],
            }),
          _ => throw StateError('Unexpected request ${request.path}'),
        };
      });
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: transport,
    );
    await api.acceptTokens({
      'access_token': 'device-qa',
      'refresh_token': 'device-qa',
    });
    final user = SessionUser.fromJson({
      'id': DateTime.now().microsecondsSinceEpoch,
      'email': 'qa@example.test',
      'role': {
        'permissions': [{'name': 'srm_manage'}],
      },
    });

    Future<void> tap(Finder finder) async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(finder, findsOneWidget);
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> checkReports(bool offline) async {
      Future<void> back() async {
        final navigator = tester.state<NavigatorState>(find.byType(Navigator).last);
        expect(await navigator.maybePop(), isTrue);
        await tester.pumpAndSettle();
      }

      final controller = AppController(api, suiteLogin: true)
        ..loading = false
        ..user = user
        ..offline = offline;
      await tester.pumpWidget(BusinessSuiteApp(controller: controller));
      await tester.pumpAndSettle();
      await tap(find.text('Favorites (1)'));
      await tap(find.text('Sales & POS'));
      await tap(find.byTooltip('Inventory'));
      for (final (screen, record, detail) in [
        ('Bills of Materials', 'Carton assembly', 'Output quantity 6'),
        ('Production Orders', 'MFG-52', 'Completed quantity 3'),
      ]) {
        await tap(find.byTooltip('Manufacturing'));
        await tap(find.text(screen));
        expect(find.text(record), findsOneWidget);
        expect(find.textContaining(detail), findsOneWidget);
        if (screen == 'Bills of Materials') {
          await tap(find.text(record));
          expect(find.textContaining('Finished product Assembled carton'), findsOneWidget);
          expect(find.text('Packaging board'), findsOneWidget);
          expect(find.textContaining('Warehouse Component store'), findsOneWidget);
          expect(find.textContaining('Quantity 12'), findsOneWidget);
          await back();
        }
        if (screen == 'Bills of Materials' && !offline) {
          await tap(find.byTooltip('Create BOM'));
          await tester.enterText(
            find.widgetWithText(TextFormField, 'BOM name'), 'Carton kit',
          );
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          await tap(find.text('Finished product'));
          await tap(find.text('Sample inventory item'));
          await tap(find.text('Component product'));
          await tap(find.text('Carton component'));
          await tap(find.text('Save BOM'));
          await tap(find.text('Retry save'));
          expect(bomWrites, hasLength(2));
          expect(bomWrites.last.headers['X-Offline-Operation'], isNotEmpty);
          expect(bomWrites.last.headers['X-Offline-Operation'],
              bomWrites.first.headers['X-Offline-Operation']);
          expect(bomWrites.last.data, bomWrites.first.data);
          expect(bomWrites.last.data['finished_product_id'], 4);
          expect(bomWrites.last.data['components'].single['component_product_id'], 11);
          expect(find.text('Carton kit'), findsOneWidget);
          expect(bomRefreshFailed, isTrue);
          await tap(find.byTooltip('Refresh'));
          await tap(find.byTooltip('Plan production for Carton assembly'));
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Planned quantity'),
            '4',
          );
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          await tap(find.text('Create order'));
          await tap(find.text('Retry create'));
          expect(find.text('MFG-53'), findsOneWidget);
          expect(productionRefreshFailed, isTrue);
          await tap(find.byTooltip('Refresh'));
          expect(productionWrites, hasLength(2));
          expect(productionWrites.last.headers['X-Offline-Operation'], isNotEmpty);
          expect(productionWrites.last.headers['X-Offline-Operation'],
              productionWrites.first.headers['X-Offline-Operation']);
          expect(productionWrites.last.data, productionWrites.first.data);
          expect(productionWrites.last.data['bom_id'], 51);
          expect(productionWrites.last.data['planned_quantity'], '4');
          await tap(find.byTooltip('Post production for MFG-53'));
          expect(find.text('Remaining quantity 4'), findsOneWidget);
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Completed quantity'),
            '4',
          );
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          await tap(find.text('Post stock'));
          await tap(find.text('Retry posting'));
          expect(productionPosts, hasLength(2));
          expect(productionPosts.last.headers['X-Offline-Operation'], isNotEmpty);
          expect(
            productionPosts.last.headers['X-Offline-Operation'],
            productionPosts.first.headers['X-Offline-Operation'],
          );
          expect(productionPosts.last.data, productionPosts.first.data);
          expect(productionPosts.last.data['completed_quantity'], '4');
          expect(find.byTooltip('Post production for MFG-53'), findsNothing);
          await back();
        }
        if (screen == 'Bills of Materials') {
          expect(find.text('Carton kit'), findsOneWidget);
          if (offline) {
            await tap(find.byTooltip('Create BOM'));
            await tester.enterText(
              find.widgetWithText(TextFormField, 'BOM name'),
              'Queued carton kit',
            );
            FocusManager.instance.primaryFocus?.unfocus();
            await tester.pumpAndSettle();
            await tap(find.text('Finished product'));
            expect(find.text('Retired carton'), findsNothing);
            await tap(find.text('Sample inventory item'));
            await tap(find.text('Component product'));
            await tap(find.text('Carton component'));
            await tap(find.text('Save BOM for sync'));
            await tap(find.byTooltip('Saved BOM drafts'));
            expect(find.text('Queued carton kit'), findsOneWidget);
            await tester.tap(find.text('Close'));
            await tester.pumpAndSettle();
            await tap(find.byTooltip('Plan production for Carton assembly'));
            await tester.enterText(
              find.widgetWithText(TextFormField, 'Planned quantity'),
              '5',
            );
            FocusManager.instance.primaryFocus?.unfocus();
            await tester.pumpAndSettle();
            await tap(find.text('Save for sync'));
          }
        }
        if (screen == 'Production Orders') {
          if (offline) {
            await tap(find.byTooltip('Saved production drafts'));
            expect(find.text('BOM #51 · Quantity 5'), findsOneWidget);
            await tester.tap(find.text('Close'));
            await tester.pumpAndSettle();
          }
          await tap(find.text('MFG-53'));
          expect(find.text('Finished goods store'), findsOneWidget);
          expect(find.text('Assembled carton'), findsOneWidget);
          expect(find.text('Carton assembly'), findsOneWidget);
          expect(find.text('2026-12-02'), findsOneWidget);
          expect(find.widgetWithText(ListTile, 'Completed quantity'), findsOneWidget);
          expect(find.text('completed'), findsOneWidget);
          await back();
        }
        await back();
      }
      await tap(find.byTooltip('Price Lists'));
      expect(find.text('Wholesale rates'), findsOneWidget);
      expect(find.textContaining('PL-31'), findsOneWidget);
      expect(find.textContaining('Priority 10 · Active'), findsOneWidget);
      await tap(find.text('Wholesale rates'));
      expect(find.text('Wholesale carton'), findsOneWidget);
      expect(find.text('Effective from 2026-11-01'), findsOneWidget);
      expect(find.textContaining('Minimum quantity: 12'), findsOneWidget);
      expect(find.textContaining('Tax inclusive'), findsOneWidget);
      await tap(find.byTooltip('Create price list'));
      await tap(find.text('Choose product'));
      await tap(find.text('Sample inventory item'));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Price list name'),
        offline ? 'Queued Android prices' : 'Just saved on Android',
      );
      final price = find.widgetWithText(TextFormField, 'Price');
      await tester.ensureVisible(price);
      await tester.enterText(price, '24');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tap(find.text(offline ? 'Save for sync' : 'Save price list'));
      if (offline) {
        await tap(find.byTooltip('Saved price list drafts'));
        expect(find.text('Queued Android prices'), findsOneWidget);
        expect(find.text('Awaiting sync'), findsOneWidget);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
      }
      final savedPriceList = find.text('Just saved on Android');
      final cacheDeadline = DateTime.now().add(const Duration(seconds: 15));
      while (savedPriceList.evaluate().isEmpty &&
          DateTime.now().isBefore(cacheDeadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(savedPriceList, findsOneWidget);
      await back();
      await tap(find.byTooltip('Warehouses'));
      await tap(find.byTooltip('Warehouse Stock'));
      for (final (branch, other, value) in [
        ('North', 'South', 120),
        ('South', 'North', 240),
      ]) {
        await tap(find.byTooltip('Choose inventory branch'));
        await tap(find.text(branch));
        expect(find.text('$branch warehouse item'), findsOneWidget);
        expect(find.text('$other warehouse item'), findsNothing);
        await tap(find.byTooltip('Inventory Valuation'));
        expect(find.text('Inventory Valuation · $branch'), findsOneWidget);
        expect(find.textContaining('Stock value $value INR'), findsOneWidget);
        expect(find.text('$other warehouse item'), findsNothing);
        await back();
        await back();
      }
      await back();
      await back();
      await tap(find.byTooltip('Low stock alerts'));
      for (final (branch, other) in [('North', 'South'), ('South', 'North')]) {
        await tap(find.byTooltip('Choose inventory branch'));
        await tap(find.text(branch));
        expect(find.text('$branch alert'), findsOneWidget);
        expect(find.text('$other alert'), findsNothing);
        await back();
      }
      await back();
      await tap(find.byTooltip('Stock Summary'));
      for (final (branch, other) in [('North', 'South'), ('South', 'North')]) {
        await tap(find.byTooltip('Choose inventory branch'));
        await tap(find.text(branch));
        expect(find.text('$branch stock'), findsOneWidget);
        expect(find.text('$other stock'), findsNothing);
        for (final report in InventoryStockReceipts.activityReports.values) {
          await tap(find.byTooltip('Stock activity reports'));
          await tap(find.text(report));
          expect(find.text('$report · $branch'), findsOneWidget);
          expect(find.text('$branch activity item'), findsOneWidget);
          expect(find.text('$other activity item'), findsNothing);
          await back();
        }
        await back();
      }
      for (final report in InventoryStockReceipts.activityReports.values) {
        await tap(find.byTooltip('Stock activity reports'));
        await tap(find.text(report));
        expect(find.text('Cached activity item'), findsOneWidget);
        expect(
          find.textContaining(
            report == 'Fast and Slow Moving Stock'
                ? 'Quantity issued 4'
                : 'Days since last movement 101',
          ),
          findsOneWidget,
        );
        await back();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }

    await checkReports(false);
    for (final path in InventoryStockReceipts.activityReports.keys) {
      expect(requests.where((request) => request == path), hasLength(3));
    }
    final beforeOffline = requests.length;
    connected = false;
    await checkReports(true);
    expect(
      requests.skip(beforeOffline),
      everyElement(isIn([
        SalesOrderDrafts.priceListsEndpoint,
        SalesOrderDrafts.productionOrdersEndpoint,
        SalesOrderDrafts.bomsEndpoint,
      ])),
    );
    expect(priceWrites, hasLength(1));
    final scope = '["https://example.test/api/v1",${user.id},7]';
    final drafts = SalesOrderDrafts.priceLists(scope);
    final queued = (await drafts.entries()).single;
    final production = SalesOrderDrafts.productionOrders(scope);
    final planned = (await production.entries()).single;
    final boms = SalesOrderDrafts.boms(scope);
    final queuedBom = (await boms.entries()).single;
    expect(bomWrites, hasLength(2));
    expect(productionWrites, hasLength(2));
    connected = true;
    // Full-suite runs can reset the binding's lifecycle between cases.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final reconnected = AppController(api, suiteLogin: true)
      ..loading = false
      ..user = user;
    await tester.pumpWidget(BusinessSuiteApp(controller: reconnected));
    // The initial attempt may wait for resume. Allow one full sync interval.
    final syncDeadline = DateTime.now().add(const Duration(seconds: 35));
    while (DateTime.now().isBefore(syncDeadline) &&
        ((await drafts.entries()).isNotEmpty ||
            (await boms.entries()).isNotEmpty ||
            (await production.entries()).isNotEmpty)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      await drafts.entries(),
      isEmpty,
      reason: 'Lifecycle ${tester.binding.lifecycleState}, '
          'requests after reconnect: ${requests.skip(beforeOffline).toList()}',
    );
    expect(priceWrites, hasLength(2));
    expect(priceWrites.last.headers['X-Offline-Operation'], queued['operation']);
    expect(priceWrites.last.data, queued['payload']);
    expect(await production.entries(), isEmpty);
    expect(productionWrites, hasLength(3));
    expect(
      productionWrites.last.headers['X-Offline-Operation'],
      planned['operation'],
    );
    expect(productionWrites.last.data, planned['payload']);
    expect(await boms.entries(), isEmpty);
    expect(bomWrites, hasLength(3));
    expect(bomWrites.last.headers['X-Offline-Operation'], queuedBom['operation']);
    expect(bomWrites.last.data, queuedBom['payload']);
    final savedBoms = await SuiteReadCache.read(
      '$scope:${SalesOrderDrafts.bomsEndpoint}',
    );
    expect(savedBoms!.map((row) => row['bom_number']), contains('BOM-55'));
    final savedProduction = await SuiteReadCache.read(
      '$scope:${SalesOrderDrafts.productionOrdersEndpoint}',
    );
    expect(
      savedProduction!.map((row) => row['production_number']),
      containsAll(['MFG-53', 'MFG-56']),
    );
    final cached = await SuiteReadCache.read(
      '$scope:${SalesOrderDrafts.priceListsEndpoint}',
    );
    expect(
      cached!.map((row) => row['price_list_code']),
      containsAll(['PL-31', 'PL-32', 'PL-33']),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('Android saves a stock movement offline and sends it later', (
    tester,
  ) async {
    final scope =
        '["https://example.test/api/v1",${DateTime.now().microsecondsSinceEpoch},7]';
    await SuiteReadCache.write('$scope:/srm/inventory/warehouses:3', [
      {'id': 4, 'warehouse_name': 'Offline QA warehouse'},
      {'id': 8, 'warehouse_name': 'Reserve QA warehouse'},
    ]);
    final calls = <RequestOptions>[];
    final transfer = stockConnections.currentValue == 'transfer';
    final adjustment = stockConnections.currentValue == 'adjustment';
    final opening = stockConnections.currentValue == 'opening';
    final mode = switch (stockConnections.currentValue) {
      'delivery' => InventoryMovementMode.delivery,
      'transfer' => InventoryMovementMode.transfer,
      'adjustment' => InventoryMovementMode.adjustment,
      'opening' => InventoryMovementMode.opening,
      'stock-out' => InventoryMovementMode.stockOut,
      'purchase-receipt' => InventoryMovementMode.purchaseReceipt,
      'stock-in' => InventoryMovementMode.stockIn,
      _ => InventoryMovementMode.standard,
    };
    final document = mode != InventoryMovementMode.standard;
    final startsOffline = stockConnections.currentValue != 'interrupted';
    final date = DateTime.now().toIso8601String().split('T').first;
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          if (request.method == 'GET') {
            return response({
              'items': [
                {'id': 4, 'warehouse_name': 'Offline QA warehouse'},
              ],
            });
          }
          calls.add(request);
          if (!startsOffline && calls.length == 1) {
            return response({'detail': 'Unavailable'}, 503);
          }
          return response({}, 201);
        }),
    );
    await api.acceptTokens({
      'access_token': 'qa-access',
      'refresh_token': 'qa-refresh',
    });
    Widget page(bool offline) => _testApp(
      home: InventoryStockMovementPage(
        api: api,
        productId: 12,
        scopeHeaders: const {'X-Suite-Branch': '3'},
        cacheScope: scope,
        offline: offline,
        mode: mode,
      ),
    );
    Future<void> waitFor(Finder finder) async {
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(finder, findsOneWidget);
    }

    final save = find.text(startsOffline ? 'Save for later' : 'Save movement');
    await tester.pumpWidget(page(startsOffline));
    await waitFor(save);
    if (adjustment) {
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Adjustment reason'), 'Cycle count',
      );
    }
    await tester.tap(find.byType(DropdownButtonFormField<int>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Offline QA warehouse').last);
    await tester.pumpAndSettle();
    if (transfer) {
      await tester.tap(find.byType(DropdownButtonFormField<int>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reserve QA warehouse').last);
      await tester.pumpAndSettle();
    }
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantity'),
      '2.5',
    );
    if (document) {
      final notes = find.widgetWithText(TextFormField, 'Notes (optional)');
      await tester.scrollUntilVisible(
        notes, 150, scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(notes, 'Dispatched to customer');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Reference (optional)'), 'DEL-101',
      );
      await tester.scrollUntilVisible(
        save, 150, scrollable: find.byType(Scrollable).first,
      );
    }
    await tester.tap(save);
    await waitFor(find.text('Pending stock movement'));
    expect(calls, hasLength(startsOffline ? 0 : 1));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(page(false));
    await waitFor(find.text('Retry same movement'));
    final receipts = InventoryStockReceipts(scope);
    await Future.wait([receipts.sync(api), receipts.sync(api)]);
    await tester.tap(find.text('Retry same movement'));
    await tester.pumpAndSettle();
    expect(calls, hasLength(startsOffline ? 1 : 2));
    final sent = calls.last;
    expect(sent.path, switch (stockConnections.currentValue) {
      'transfer' => '/srm/inventory/stock-transfers/offline-create',
      'adjustment' => '/srm/inventory/stock-adjustments/offline-create',
      'opening' => '/srm/inventory/opening-stock/offline-create',
      _ => '/srm/inventory/stock-movements/offline-create',
    });
    expect(sent.headers['X-Suite-Branch'], '3');
    expect(sent.headers['X-Suite-Organization'], '7');
    expect(sent.headers['X-Offline-Operation'], isNotNull);
    expect(
      sent.headers['X-Offline-Operation'],
      calls.first.headers['X-Offline-Operation'],
    );
    expect(sent.data, {
      'product_id': 12,
      if (transfer) ...{
        'from_warehouse_id': 4,
        'to_warehouse_id': 8,
      } else if (adjustment) ...{
        'warehouse_id': 4,
        'quantity_in': '2.5',
        'quantity_out': '0',
        'reason': 'Cycle count',
      } else ...{
        'warehouse_id': 4,
        if (!opening) 'movement_type': switch (mode) {
          InventoryMovementMode.delivery => 'delivery_note',
          InventoryMovementMode.stockOut => 'stock_out',
          InventoryMovementMode.purchaseReceipt => 'purchase_receipt',
          _ => 'stock_in',
        },
      },
      if (!adjustment) 'quantity': '2.5',
      if (document) ...{
        'movement_date': date,
        'reference_number': 'DEL-101',
        'notes': 'Dispatched to customer',
      },
    });
  }, variant: stockConnections);

  const notesQaUrl = String.fromEnvironment('NOTES_QA_API_URL');
  const browserRun = String.fromEnvironment('NOTES_BROWSER_RUN');
  testWidgets('Android Notes sees edits from another authenticated session', (
    tester,
  ) async {
    expect(Uri.parse(notesQaUrl).host, anyOf('127.0.0.1', '10.0.2.2'));
    const path = '/project-management/notes';
    final mobile = ApiClient(baseUrl: notesQaUrl, store: MemoryStore());
    final other = ApiClient(baseUrl: notesQaUrl, store: MemoryStore());
    for (final api in [mobile, other]) {
      await api.acceptTokens(
        await api.login('notes-admin@example.com', 'NotesQA@123'),
      );
    }
    final title = browserRun.isEmpty
        ? 'Android QA ${DateTime.now().microsecondsSinceEpoch}'
        : 'Android browser QA $browserRun';
    const body = 'Created from native Notes';
    await tester.pumpWidget(_testApp(home: NotesPage(api: mobile)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New note'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Title'), title);
    await tester.enterText(find.widgetWithText(TextField, 'Note'), body);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('New note'),
      findsOneWidget,
      reason: 'The editor should close after saving.',
    );
    final results =
        await other.request('GET', path, query: {'q': title}) as List;
    expect(
      results,
      hasLength(1),
      reason: 'The note should exist on the shared backend.',
    );
    final note = results.whereType<Json>().single;
    final notePath = '$path/${note['id']}';
    final created = await other.request('GET', notePath) as Json;
    expect(created['content'], body);
    if (browserRun.isNotEmpty) {
      final expectedTitle = '$title edited on web';
      final deadline = DateTime.now().add(const Duration(minutes: 3));
      var webTitle = '';
      while (DateTime.now().isBefore(deadline)) {
        final current = await other.request('GET', notePath) as Json;
        webTitle = current['title'] as String? ?? '';
        if (webTitle == expectedTitle) break;
        await tester.pump(const Duration(seconds: 1));
      }
      expect(webTitle, expectedTitle);
      await tester.pumpWidget(
        _testApp(
          home: NotesPage(key: UniqueKey(), api: mobile),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, title);
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      expect(find.widgetWithText(ListTile, expectedTitle), findsOneWidget);
      return;
    }
    const updatedBody = 'Updated in a second session';
    await other.request(
      'PUT',
      notePath,
      data: {
        for (final key in [
          'version',
          'title',
          'tags',
          'project_id',
          'folder_id',
          'task_id',
          'archived',
          'pinned',
          'favorite',
        ])
          key: created[key],
        'content': updatedBody,
      },
    );
    await tester.tap(find.byTooltip('Refresh notes'));
    await tester.pumpAndSettle();
    expect(find.text(updatedBody), findsOneWidget);
  }, skip: notesQaUrl.isEmpty);

  testWidgets('Android Sales keeps products viewed in the picker offline', (
    tester,
  ) async {
    const base = 'https://example.test/api/v1';
    final scope = '["$base",${DateTime.now().microsecondsSinceEpoch},7]';
    await SuiteReadCache.write('$scope:${SalesOrderDrafts.productsEndpoint}', [
      {
        'id': 4,
        'item_name': 'Inventory cable',
        'sku': 'SKU-4',
        'sales_rate': 12,
      },
    ]);
    var requests = 0;
    final dio = Dio()
      ..httpClientAdapter = FakeAdapter((request) async {
        requests++;
        expectSync(request.path, SalesOrderDrafts.productsEndpoint);
        expectSync(request.queryParameters['for_sales_order'], true);
        if (request.headers['X-Suite-Branch'] == '7') {
          return response({'order_branch_id': 7, 'items': [
            {'id': 10, 'item_name': 'Branch seven cable', 'sku': 'SKU-10'},
          ]});
        }
        return response({
          'order_branch_id': 6,
          'items': [
            {
              'id': 9,
              'item_name': 'Picker cable',
              'sku': 'SKU-9',
              'barcode': '000819',
              'sales_rate': 19,
            },
          ],
        });
      });
    final api = ApiClient(baseUrl: base, store: MemoryStore(), transport: dio);
    await api.acceptTokens({
      'access_token': 'device-qa',
      'refresh_token': 'device-qa',
    });
    await SalesOrderDrafts(scope).products(api, 'cable', offline: false);
    final reopened = SalesOrderDrafts(scope);
    expect(
      (await reopened.products(
        api,
        'cable',
        offline: true,
      )).map((row) => row['id']),
      [9],
    );
    expect(
      (await reopened.products(
        api,
        'SKU-9',
        offline: true,
      )).single['sales_rate'],
      19,
    );
    expect(requests, 1);
    expect((await reopened.products(api, '000819', offline: true)).single['id'], 9);
    expect(await reopened.products(api, 'cable', offline: true, branch: '7'), isEmpty);
    await reopened.products(api, 'cable', offline: false, branch: '7');
    expect((await reopened.products(api, 'cable', offline: true, branch: '7')).single['id'], 10);
    expect((await reopened.products(api, 'cable', offline: true)).single['id'], 9);
  });

  testWidgets('Android creates an offline sales order from saved inventory', (
    tester,
  ) async {
    const base = 'https://example.test/api/v1';
    final id = DateTime.now().microsecondsSinceEpoch;
    final scope = '["$base",$id,7]';
    final drafts = SalesOrderDrafts(scope);
    final pickerCache = SalesOrderDrafts.productPickerCacheKey(scope);
    await SuiteReadCache.write(pickerCache, [
      {
        'id': 8,
        'item_name': 'Saved inventory cable',
        'sku': 'SKU-8',
        'sales_rate': 75,
        'order_branch_id': 6,
      },
    ]);
    await SuiteReadCache.write('$pickerCache:8', [
      {
        'id': 18,
        'item_name': 'East branch carton',
        'sku': 'SKU-18',
        'sales_rate': 25,
        'order_branch_id': 8,
      },
    ]);
    final submitted = <RequestOptions>[];
    var connected = false;
    final dio = Dio()
      ..httpClientAdapter = FakeAdapter((request) async {
        if (request.path == '/branches/context') {
          return response({'branches': [
            {'id': 6, 'name': 'West branch', 'is_active': true, 'can_write': true},
            {'id': 8, 'name': 'East branch', 'is_active': true, 'can_write': true},
          ]});
        }
        if (!connected) {
          throw DioException(
            requestOptions: request,
            type: DioExceptionType.connectionError,
          );
        }
        if (request.path != SalesOrderDrafts.endpoint) {
          throw StateError('Unexpected request ${request.path}');
        }
        if (request.method == 'GET') {
          return response([
            if (submitted.isNotEmpty)
              {
                'id': 19,
                'title': 'Android offline order',
                'order_number': 'SO-19',
              },
          ]);
        }
        submitted.add(request);
        return response({'id': 19, 'order_number': 'SO-19'}, 201);
      });
    final api = ApiClient(baseUrl: base, store: MemoryStore(), transport: dio);
    await api.acceptTokens({
      'access_token': 'device-qa',
      'refresh_token': 'device-qa',
    });
    final identity = {'id': id, 'email': 'qa@example.test'};
    await drafts.writableBranches(api, offline: false);
    await api.rememberSuite(identity, {
      'companyId': 7,
      'canCreateOrder': true,
      'grants': {
        'srm': {'enabled': true},
      },
    });
    final controller = AppController(api, suiteLogin: true)
      ..loading = false
      ..user = SessionUser.fromJson(identity)
      ..offline = true;
    Future<void> waitFor(Finder finder) async {
      final deadline = DateTime.now().add(const Duration(seconds: 20));
      while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(finder, findsOneWidget);
    }

    await tester.pumpWidget(BusinessSuiteApp(controller: controller));
    await waitFor(find.text('Sales & POS'));
    await tester.ensureVisible(find.text('Sales & POS'));
    await tester.tap(find.text('Sales & POS'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Sales order actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New sales order'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'Android offline order',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final picker = find.text('Choose product').hitTestable();
    await tester.scrollUntilVisible(
      picker,
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(picker);
    await waitFor(find.text('Saved inventory cable'));
    await tester.tap(find.text('Saved inventory cable'));
    await tester.pumpAndSettle();
    final destination = find.text('Destination branch').hitTestable();
    await tester.scrollUntilVisible(
      destination,
      -120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(destination);
    await tester.pumpAndSettle();
    await tester.tap(find.text('East branch'));
    await tester.pumpAndSettle();
    expect(find.text('Saved inventory cable'), findsNothing);
    await tester.scrollUntilVisible(picker, 120, scrollable: find.byType(Scrollable).first);
    await tester.tap(picker);
    await waitFor(find.text('East branch carton'));
    expect(find.text('Saved inventory cable'), findsNothing);
    await tester.tap(find.text('East branch carton'));
    await tester.pumpAndSettle();
    final save = find.text('Save order draft').hitTestable();
    await tester.scrollUntilVisible(
      save,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    final orderActions = find.byTooltip('Sales order actions').hitTestable();
    await waitFor(orderActions);
    final saved = (await drafts.entries()).single;
    expect(saved['payload']['lines'][0]['product_id'], 18);
    expect(submitted, isEmpty);
    await tester.tap(orderActions);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Order drafts'));
    await waitFor(find.text('Awaiting sync'));
    connected = true;
    await tester.tap(find.text('Sync order drafts').hitTestable());
    await waitFor(find.text('No saved order drafts'));
    expect(submitted, hasLength(1));
    expect(submitted.single.headers['X-Offline-Operation'], saved['operation']);
    expect(submitted.single.headers['X-Suite-Branch'], '8');
    expect(submitted.single.data, saved['payload']);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await waitFor(find.text('Android offline order'));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'Android creates a CRM lead from the offline dashboard and syncs it',
    (tester) async {
      const base = 'https://example.test/api/v1';
      final id = DateTime.now().microsecondsSinceEpoch;
      final queue = CrmOfflineEdits('["$base",$id,7]');
      final submitted = <RequestOptions>[];
      var connected = false;
      final dio = Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          if (!connected) {
            throw DioException(
              requestOptions: request,
              type: DioExceptionType.connectionError,
            );
          }
          if (request.path == CrmLeadPage.endpoint && request.method == 'GET') {
            return response({
              'items': [
                if (submitted.isNotEmpty)
                  {'id': 19, 'full_name': 'Android field lead'},
              ],
            });
          }
          if (request.path != CrmLeadPage.endpoint ||
              request.method != 'POST') {
            throw StateError('Unexpected request ${request.path}');
          }
          submitted.add(request);
          return response({'id': 19}, 201);
        });
      final api = ApiClient(
        baseUrl: base,
        store: MemoryStore(),
        transport: dio,
      );
      await api.acceptTokens({
        'access_token': 'device-qa',
        'refresh_token': 'device-qa',
      });
      final identity = {'id': id, 'email': 'qa@example.test'};
      await api.rememberSuite(identity, {
        'companyId': 7,
        'canCreateLead': true,
        'grants': {
          'crm': {'enabled': true},
        },
      });
      final controller = AppController(api, suiteLogin: true)
        ..loading = false
        ..user = SessionUser.fromJson(identity)
        ..offline = true;
      Future<void> waitFor(Finder finder) async {
        final deadline = DateTime.now().add(const Duration(seconds: 15));
        while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(finder, findsOneWidget);
      }

      await tester.pumpWidget(BusinessSuiteApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('VyaparaCRM'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('VyaparaCRM'));
      await tester.tap(find.text('VyaparaCRM'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('New lead'));
      await tester.tap(find.byTooltip('New lead'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).first,
        'Android field lead',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final save = find.text('Save lead draft');
      await tester.scrollUntilVisible(
        save,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(save);
      await waitFor(find.byTooltip('Lead drafts'));
      final saved = (await queue.creations()).single;
      expect(saved['values']['full_name'], 'Android field lead');
      expect(submitted, isEmpty);
      await tester.ensureVisible(find.byTooltip('Lead drafts'));
      await tester.tap(find.byTooltip('Lead drafts'));
      await waitFor(find.text('Awaiting sync').hitTestable());
      expect(
        find.widgetWithText(ListTile, 'Android field lead').hitTestable(),
        findsOneWidget,
      );
      connected = true;
      await tester.tap(find.text('Sync lead drafts').hitTestable());
      await waitFor(find.text('No saved lead drafts'));
      expect(submitted, hasLength(1));
      expect(submitted.single.data, {
        'values': {'full_name': 'Android field lead'},
      });
      expect(
        'create:${submitted.single.headers['X-Offline-Operation']}',
        saved['key'],
      );
      expect(await queue.creations(), isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await waitFor(find.text('Android field lead'));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Android CRM combines saved pages without duplicate leads', (
    tester,
  ) async {
    final scope = 'crm-pages-${DateTime.now().microsecondsSinceEpoch}';
    final neighboringScope = '$scope:page;2';
    await SuiteReadCache.write(neighboringScope, [
      {'id': 99, 'first_name': 'Lead from a different scope'},
    ]);
    await SuiteReadCache.writePage(scope, 1, [
      {'id': 3, 'first_name': 'Newest lead'},
      {'id': 2, 'first_name': 'Current duplicate', 'version': 2},
    ]);
    await SuiteReadCache.writePage(scope, 2, [
      {'id': 2, 'first_name': 'Older duplicate', 'version': 1},
      {'id': 1, 'first_name': 'Saved from page two'},
    ]);
    final rows = await SuiteReadCache.readPages(scope);
    expect(rows?.map((row) => row['id']), [3, 2, 1]);
    expect(rows?[1]['version'], 2);
    await SuiteReadCache.clearPages(scope);
    expect(await SuiteReadCache.readPages(scope), isNull);
    expect((await SuiteReadCache.read(neighboringScope))?.single['id'], 99);
    await SuiteReadCache.clear(neighboringScope);
  });

  testWidgets(
    'Android reopens a cached Finance party from the offline dashboard',
    (tester) async {
      var connected = true;
      final requests = <String>[];
      final writes = <RequestOptions>[];
      final group = <String, dynamic>{
        'id': 8,
        'group_code': 'PACK',
        'group_name': 'Packaging',
        'parent_group_id': 7,
        'active': true,
      };
      final units = <Json>[
        {
          'id': 9,
          'unit_code': 'KG',
          'unit_name': 'Kilogram',
          'symbol': 'kg',
          'decimal_allowed': true,
          'active': true,
        },
      ];
      final dio = Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests.add(request.path);
          if (!connected) throw StateError('Offline request ${request.path}');
          if (request.method == 'PUT' &&
              request.path == '/fam/inventory/stock-groups/8') {
            writes.add(request);
            group.addAll(request.data as Json);
            return response(group);
          }
          if (request.method == 'POST' && request.path == '/fam/inventory/units') {
            writes.add(request);
            final unit = {'id': 10, ...request.data as Json};
            units.add(unit);
            return response(unit, 201);
          }
          if (request.method == 'DELETE' &&
              request.path == '/fam/inventory/units/9') {
            writes.add(request);
            units.removeWhere((unit) => unit['id'] == 9);
            return ResponseBody.fromString('', 204);
          }
          if (request.path == '/fam/parties') {
            expectSync(request.queryParameters['summary_only'], isTrue);
          }
          return switch (request.path) {
            '/access/me' => response({
              'companyId': 7,
              'grants': {
                'fam': {'enabled': true},
              },
            }),
            '/notifications/unread-count' => response({'unread': 0}),
            '/access/launcher-preferences' => response({
              'favorites': ['fam'],
            }),
            '/fam/parties' => response({
              'items': [
                {
                  'id': 4,
                  'legal_name': 'Saved Android Supplier',
                  'party_code': 'ANDROID-4',
                },
              ],
              'total': 1,
            }),
            '/fam/inventory/audit' => response({
              'items': [
                {
                  'action': 'STOCK_OUT',
                  'record_type': 'inventory_movement',
                  'record_id': 44,
                  'performed_at': '2026-11-28T10:00:00Z',
                },
              ],
              'total': 1,
            }),
            '/fam/inventory/stock-groups' => response({
              'items': [
                group,
                {'id': 7, 'group_name': 'Supplies', 'group_code': 'SUP'},
              ],
              'total': 2,
            }),
            '/fam/inventory/units' => response({
              'items': units,
              'total': units.length,
            }),
            _ => throw StateError('Unexpected request ${request.path}'),
          };
        });
      final api = ApiClient(
        baseUrl: 'https://example.test/api/v1',
        store: MemoryStore(),
        transport: dio,
      );
      await api.acceptTokens({
        'access_token': 'device-qa',
        'refresh_token': 'device-qa',
      });
      final user = SessionUser.fromJson({
        'id': DateTime.now().microsecondsSinceEpoch,
        'email': 'qa@example.test',
        'role': {
          'permissions': [{'name': 'fam_inventory_manage'}],
        },
      });
      Future<void> openFinance(bool offline) async {
        final controller = AppController(api, suiteLogin: true)
          ..loading = false
          ..user = user
          ..offline = offline;
        await tester.pumpWidget(BusinessSuiteApp(controller: controller));
        await tester.pumpAndSettle();
        final finance = find.text('Finance & Accounting');
        final deadline = DateTime.now().add(const Duration(seconds: 15));
        while (finance.evaluate().isEmpty &&
            DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(
          finance,
          findsOneWidget,
          reason: 'offline=$offline, requests=$requests',
        );
        final favorites = find.text('Favorites (1)');
        while (favorites.evaluate().isEmpty &&
            DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(favorites, findsOneWidget, reason: 'offline=$offline');
        await tester.tap(favorites);
        await tester.pumpAndSettle();
        await tester.ensureVisible(finance);
        await tester.tap(finance);
        await tester.pumpAndSettle();
      }

      Future<void> checkInventoryReports({bool offline = false}) async {
        for (final (title, name, detail) in [
          ('Stock Movement Audit', 'STOCK_OUT', 'Record ID: 44'),
          ('Stock Groups', 'Packaging', 'Parent group: Supplies'),
          ('Units', 'Kilogram', 'Unit code: KG'),
        ]) {
          await tester.tap(find.byTooltip('Inventory financial reports'));
          await tester.pumpAndSettle();
          final report = find.text(title);
          await tester.ensureVisible(report);
          await tester.tap(report);
          await tester.pumpAndSettle();
          if (offline && title == 'Units') {
            expect(find.text(name), findsNothing);
          } else {
            expect(find.text(name), findsOneWidget);
            expect(find.textContaining(detail), findsOneWidget);
          }
          final action = title == 'Stock Groups' ? 'Edit Packaging' : 'New unit';
          if (title != 'Stock Movement Audit' && !offline) {
            await tester.tap(find.byTooltip(action));
            await tester.pumpAndSettle();
            await tester.enterText(
              find.widgetWithText(TextFormField, 'Code'),
              title == 'Stock Groups' ? 'PACK-NEW' : 'BOX',
            );
            if (title == 'Units') {
              await tester.enterText(
                find.widgetWithText(TextFormField, 'Name'),
                'Box',
              );
              final symbol = find.widgetWithText(TextFormField, 'Symbol');
              await tester.enterText(symbol, '123456789012345678901');
              FocusManager.instance.primaryFocus?.unfocus();
              await tester.pumpAndSettle();
              await tester.tap(find.text('Save'));
              await tester.pumpAndSettle();
              expect(find.text('Use 20 characters or fewer'), findsOneWidget);
              expect(find.text('New unit'), findsOneWidget);
              expect(writes.where((request) => request.method == 'POST'), isEmpty);
              await tester.tap(find.text('Cancel'));
              await tester.pumpAndSettle();
              await tester.tap(find.byTooltip(action));
              await tester.pumpAndSettle();
              await tester.enterText(find.widgetWithText(TextFormField, 'Code'), 'BOX');
              await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Box');
            }
            FocusManager.instance.primaryFocus?.unfocus();
            await tester.pumpAndSettle();
            await tester.tap(find.text('Save'));
            await tester.pumpAndSettle();
          } else if (offline) {
            expect(find.byTooltip(action), findsNothing);
          }
          if (title == 'Stock Groups') {
            expect(find.textContaining('Group code: PACK-NEW'), findsOneWidget);
          } else if (title == 'Units') {
            expect(find.text('Box'), findsOneWidget);
            if (!offline) {
              await tester.tap(find.byTooltip('Retire Kilogram'));
              await tester.pumpAndSettle();
              expect(find.text('Retire Kilogram?'), findsOneWidget);
              await tester.tap(find.text('Cancel'));
              await tester.pumpAndSettle();
              expect(find.text('Kilogram'), findsOneWidget);
              await tester.tap(find.byTooltip('Retire Kilogram'));
              await tester.pumpAndSettle();
              await tester.tap(find.text('Retire'));
              await tester.pumpAndSettle();
              expect(find.text('Kilogram'), findsNothing);
            }
          }
          await tester.pageBack();
          await tester.pumpAndSettle();
        }
      }

      final supplier = find.text('Saved Android Supplier');
      await openFinance(false);
      expect(supplier, findsOneWidget);
      await checkInventoryReports();
      expect(writes.map((request) => request.method), ['PUT', 'POST', 'DELETE']);
      expect(
        requests.where((path) => path == '/fam/inventory/audit'),
        hasLength(1),
      );
      expect(requests.where((path) => path == '/fam/parties'), hasLength(1));
      expect(api.offlineSuite?['access']['grants']['fam']['enabled'], isTrue);
      final onlineRequests = requests.length;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      connected = false;
      await openFinance(true);
      await checkInventoryReports(offline: true);
      await tester.tap(supplier);
      await tester.pumpAndSettle();
      expect(find.text('Saved party summary'), findsOneWidget);
      expect(find.text('ANDROID-4'), findsOneWidget);
      expect(requests, hasLength(onlineRequests));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  final commercialSearch = ValueVariant<String>({
    'sales',
    'invoice',
    'inventory',
    'crm',
    'customer',
    'contact',
    'deal',
    'task',
    'quotation',
  });
  testWidgets('Android reopens voucher accounting details from SQLite', (
    tester,
  ) async {
    final requests = <String>[];
    Completer<void>? refresh;
    Future<void> waitFor(Finder finder) async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(finder, findsOneWidget, reason: 'Requests: $requests. Visible text: '
          '${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data)}');
    }

    const path = '/fam/vouchers';
    const detailPath = '$path/7';
    const branch = '6';
    final scope = 'voucher-qa-${DateTime.now().microsecondsSinceEpoch}';
    const summary = {'id': 7, 'voucher_number': 'V-007', 'status': 'posted'};
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()..httpClientAdapter = FakeAdapter((request) async {
        requests.add(request.path);
        expectSync(request.headers['X-Suite-Branch'], branch);
        if (request.path == path) await refresh?.future;
        return switch (request.path) {
          path => response({'items': [summary]}),
          detailPath => response({
            ...summary,
            'voucher_type_name': 'Journal',
            'narration_text': 'Month-end accrual',
            'lines': [
              {
                'ledger_id': 8,
                'ledger_name': 'Rent expense',
                'debit_amount': '250.00',
                'credit_amount': '0.00',
                'cost_center_id': 2,
                'narration': 'Office rent',
              },
            ],
          }),
          _ => throw StateError(request.path),
        };
      }),
    );
    for (final (offline, delayed) in [(false, false), (false, true), (true, false)]) {
      refresh = delayed ? Completer<void>() : null;
      await tester.pumpWidget(
        _testApp(
          home: FinanceVouchersPage(
            api: api,
            cacheScope: scope,
            offline: offline,
            canCreate: true,
            scopeHeaders: const {'X-Suite-Branch': branch},
          ),
        ),
      );
      final voucher = find.text('V-007');
      await waitFor(voucher);
      if (delayed) {
        expect(find.text('Saved vouchers'), findsOneWidget);
        expect(find.text('New voucher'), findsNothing);
        refresh!.complete();
        await waitFor(find.text('New voucher'));
        expect(find.text('Saved vouchers'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        continue;
      }
      await tester.tap(voucher);
      await waitFor(find.text('Journal'));
      await tester.pumpAndSettle();
      expect(find.text('Month-end accrual'), findsOneWidget);
      expect(find.text('Clone voucher'), offline ? findsNothing : findsOneWidget);
      final ledger = find.text('Rent expense');
      await tester.scrollUntilVisible(
        ledger,
        150,
        scrollable: find.descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('Cost center #2\nOffice rent'), findsOneWidget);
      expect(find.text('Debit 250.00\nCredit 0.00'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await flushCrmDetailWrite('$scope:$path:$branch');
      await flushCrmDetailWrite('$scope:$detailPath:$branch');
    }
    expect(requests, [path, detailPath, path]);
  });

  testWidgets('Android keeps business record search results offline', (
    tester,
  ) async {
    final kind = commercialSearch.currentValue!;
    final usesTimestamp = const {
      'sales',
      'invoice',
      'inventory',
    }.contains(kind);
    final crm = const {
      'crm',
      'customer',
      'contact',
      'deal',
      'task',
      'quotation',
    }.contains(kind);
    final (endpoint, numberField, menu, offlineLabel) = switch (kind) {
      'invoice' => (
        '/srm/invoices',
        'invoice_number',
        'GST Billing',
        'Search saved invoices',
      ),
      'inventory' => (
        '/srm/inventory/items',
        'item_name',
        'Inventory',
        'Search saved products',
      ),
      'crm' => (CrmLeadPage.endpoint, 'first_name', null, 'Search saved leads'),
      'customer' => (
        CrmCustomerPage.endpoint,
        'name',
        'Customers',
        'Search saved customers',
      ),
      'contact' => (
        CrmContactPage.endpoint,
        'full_name',
        'Contacts',
        'Search saved contacts',
      ),
      'deal' => (CrmDealPage.endpoint, 'name', 'Deals', 'Search saved deals'),
      'task' => (
        CrmTaskPage.endpoint,
        'title',
        'CRM tasks',
        'Search saved tasks',
      ),
      'quotation' => (
        CrmQuotationPage.endpoint,
        'quote_number',
        'Quotations',
        'Search saved quotations',
      ),
      _ => ('/srm/sales-orders', 'order_number', null, 'Search saved orders'),
    };
    final id = DateTime.now().microsecondsSinceEpoch;
    var requests = 0;
    final searches = <Object?>[];
    var lostConnection = false;
    var denied = false;
    final dio = Dio()
      ..httpClientAdapter = FakeAdapter((request) async {
        switch (request.path) {
          case '/access/me':
            return response({
              'companyId': 7,
              'grants': {
                (crm ? 'crm' : 'srm'): {'enabled': true},
              },
            });
          case '/notifications/unread-count':
            return response({'unread': 0});
          case '/srm/sales-orders' when menu != null:
          case CrmLeadPage.endpoint when crm && menu != null:
          case CrmDealPage.endpoint when kind == 'quotation':
            return response([]);
          case final path when path == endpoint:
            if (denied) return response({'detail': 'Access removed'}, 403);
            final query = kind == 'customer'
                ? (jsonDecode(request.queryParameters['state'] as String)
                      as Json)['search']
                : request.queryParameters['search'];
            if (query case final String term when term.isNotEmpty) {
              searches.add(term);
              if (lostConnection) {
                throw DioException(
                  requestOptions: request,
                  type: DioExceptionType.connectionError,
                );
              }
              return response([
                {
                  'id': 2,
                  numberField: 'ARCHIVED-RECORD',
                  if (kind == 'crm') 'version': 2,
                  if (usesTimestamp) 'updated_at': '2026-11-28T10:00:00Z',
                },
              ]);
            }
            requests++;
            return response([
              {'id': 1, numberField: 'QA-SALE-$requests'},
              if (kind == 'crm')
                {'id': 2, numberField: 'Older lead title', 'version': 1},
              if (usesTimestamp)
                {
                  'id': 2,
                  numberField: 'Older record label',
                  'updated_at': '2026-11-28T09:00:00Z',
                },
            ]);
          default:
            throw StateError('Unexpected request ${request.path}');
        }
      });
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: dio,
    );
    await api.acceptTokens({
      'access_token': 'device-qa',
      'refresh_token': 'device-qa',
    });
    final controller = AppController(api, suiteLogin: true)
      ..loading = false
      ..user = SessionUser.fromJson({'id': id, 'email': 'qa@example.test'});
    await tester.pumpWidget(BusinessSuiteApp(controller: controller));
    await tester.pumpAndSettle();
    Future<void> openModule() async {
      final module = find.text(crm ? 'VyaparaCRM' : 'Sales & POS');
      await tester.ensureVisible(module);
      await tester.pumpAndSettle();
      await tester.tap(module);
      await tester.pumpAndSettle();
    }

    await openModule();
    if (kind == 'quotation') {
      await tester.ensureVisible(find.byTooltip('Deals'));
      await tester.tap(find.byTooltip('Deals'));
      await tester.pumpAndSettle();
    }
    if (menu != null) {
      await tester.ensureVisible(find.byTooltip(menu));
      await tester.tap(find.byTooltip(menu));
      await tester.pumpAndSettle();
    }
    expect(find.text('QA-SALE-1'), findsOneWidget);
    expect(requests, 1);
    await tester.ensureVisible(find.byTooltip('Refresh'));
    await tester.tap(find.byTooltip('Refresh'));
    Future<void> waitForOrder(String number) async {
      final order = find.text(number);
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (order.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(order, findsOneWidget);
    }

    await waitForOrder('QA-SALE-2');
    expect(requests, 2);
    final search = find.byType(TextField);
    await tester.enterText(search, 'archived');
    await waitForOrder('ARCHIVED-RECORD');
    expect(searches, ['archived']);
    final snapshots = await SuiteReadCache.read(
      '["https://example.test/api/v1",$id,7]:$endpoint',
    );
    expect(
      snapshots?.singleWhere((row) => row['id'] == 1)[numberField],
      'QA-SALE-2',
    );
    lostConnection = true;
    await tester.enterText(search, 'QA-SALE');
    final savedSearch = find.text(offlineLabel);
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (savedSearch.evaluate().isEmpty &&
        DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(savedSearch, findsOneWidget);
    await tester.enterText(search, 'QA-SALE-2');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.widgetWithText(ListTile, 'QA-SALE-2'), findsOneWidget);
    await tester.enterText(search, 'archived');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.widgetWithText(ListTile, 'ARCHIVED-RECORD'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'QA-SALE-2'), findsNothing);
    expect(searches, ['archived', 'QA-SALE']);
    if (kind == 'crm') {
      await tester.pageBack();
      await tester.pumpAndSettle();
      controller.offline = true;
      await openModule();
      await tester.enterText(find.byType(TextField), 'archived');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'ARCHIVED-RECORD'), findsOneWidget);
      expect(searches, ['archived', 'QA-SALE']);
      expect(requests, 2);
    }
    if (kind == 'customer') {
      denied = true;
      await tester.ensureVisible(find.byTooltip('Refresh'));
      await tester.tap(find.byTooltip('Refresh'));
      await waitForOrder('Access removed');
      await tester.pumpAndSettle();
      final key = '["https://example.test/api/v1",$id,7]:$endpoint';
      final purgeDeadline = DateTime.now().add(const Duration(seconds: 5));
      while (await SuiteReadCache.read('$key:recent-search-results') != null &&
          DateTime.now().isBefore(purgeDeadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(await SuiteReadCache.readPages(key), isNull);
      expect(await SuiteReadCache.read('$key:recent-search-results'), isNull);
      expect(find.text('ARCHIVED-RECORD'), findsNothing);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: commercialSearch);

  testWidgets(
    'Android Notes reopens a durable draft and syncs it after reconnect',
    (tester) async {
      const server = 'https://example.test/api/v1';
      final scope = '["$server",${DateTime.now().microsecondsSinceEpoch},7]';
      final cache = NotesOfflineCache(scope);
      final operations = <Object?>[];
      final dio = Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          if (request.method == 'GET') {
            expectSync(request.path, '/project-management/notes');
            return response([
              if (operations.length == 2)
                {
                  'id': 10,
                  'title': 'Android offline note',
                  'preview': 'QA body',
                },
            ]);
          }
          expectSync(request.path, '/project-management/notes/offline-create');
          expectSync(request.data, {
            'title': 'Android offline note',
            'content': 'QA body',
          });
          operations.add(request.headers['X-Offline-Operation']);
          if (operations.length == 1) {
            return response({'detail': 'Unavailable'}, 503);
          }
          return response({
            'id': 10,
            'title': 'Android offline note',
            'content': 'QA body',
          }, 201);
        });
      final api = ApiClient(
        baseUrl: server,
        store: MemoryStore(),
        transport: dio,
      );
      await api.acceptTokens({
        'access_token': 'device-qa',
        'refresh_token': 'device-qa',
      });
      Future<void> waitFor(Finder finder) async {
        final deadline = DateTime.now().add(const Duration(seconds: 15));
        while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(finder, findsOneWidget);
      }

      await tester.pumpWidget(
        _testApp(
          home: NotesPage(api: api, cache: cache, offline: true),
        ),
      );
      await tester.tap(find.text('New note'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'Android offline note',
      );
      await tester.enterText(find.byType(TextField).last, 'QA body');
      await tester.tap(find.text('Save'));
      await waitFor(find.text('Saved · Awaiting sync'));
      expect(operations, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      final reopened = NotesOfflineCache(scope);
      await tester.pumpWidget(
        _testApp(
          home: NotesPage(api: api, cache: reopened, offline: true),
        ),
      );
      await waitFor(find.text('Saved · Awaiting sync'));
      expect(await reopened.creations(), hasLength(1));
      await reopened.sync(api);
      expect(await reopened.creations(), hasLength(1));
      await tester.tap(find.byTooltip('Refresh notes'));
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      final pendingBadge = find.text('Saved · Awaiting sync');
      while (((await reopened.creations()).isNotEmpty ||
              pendingBadge.evaluate().isNotEmpty) &&
          DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(await reopened.creations(), isEmpty);
      await waitFor(find.text('QA body'));
      expect(pendingBadge, findsNothing);
      expect(operations, hasLength(2));
      expect(operations.first, isNotNull);
      expect(operations.first, operations.last);
    },
  );

  testWidgets('Android HRMS shows attendance and leave from the shared API', (
    tester,
  ) async {
    var checkedIn = false;
    var checkedOut = false;
    final dio = Dio()
      ..httpClientAdapter = FakeAdapter((request) async {
        switch (request.path) {
          case '/attendance/today':
            return response({
              'attendance': {
                if (checkedIn) 'check_in': '2026-11-27T08:00:00Z',
                if (checkedOut) ...{
                  'check_out': '2026-11-27T16:00:00Z',
                  'total_hours': '8.00',
                },
              },
            });
          case '/attendance/check-in':
            expectSync(request.method, 'POST');
            expectSync(request.data, {'source': 'Mobile'});
            checkedIn = true;
            return response({});
          case '/attendance/check-out':
            expectSync(request.method, 'POST');
            checkedOut = true;
            return response({});
          case '/attendance/my':
          case '/leave/my-requests':
            return response([]);
          case '/attendance/summary/monthly':
            return response({'present': 1});
          case '/leave/balance':
            return response([
              {
                'leave_type': {'name': 'QA Annual leave'},
                'available': 8,
                'used': 2,
                'pending': 0,
              },
            ]);
          default:
            throw StateError('Unexpected request ${request.path}');
        }
      });
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: dio,
    );
    Future<void> waitFor(Finder element) async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (element.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(element, findsOneWidget);
    }

    await tester.pumpWidget(_testApp(home: MyAttendancePage(api: api)));
    final checkIn = find.text('Check In');
    await waitFor(checkIn);
    await tester.tap(checkIn);
    final checkOut = find.text('Check Out');
    await waitFor(checkOut);
    expect(checkedIn, isTrue);
    await tester.tap(checkOut);
    await waitFor(find.text('8.00 hours'));
    expect(checkedOut, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(_testApp(home: MyLeavePage(api: api)));
    await waitFor(find.text('QA Annual leave'));
    expect(find.text('8 days available'), findsOneWidget);
  });

  testWidgets(
    'Android reopens cashier closing evidence offline',
    (tester) async {
      final scope = 'cashier-sessions-${DateTime.now().microsecondsSinceEpoch}';
      var requests = 0;
      final api = ApiClient(
        baseUrl: 'https://example.test/api/v1',
        store: MemoryStore(),
        transport: Dio()
          ..httpClientAdapter = FakeAdapter((request) async {
            requests++;
            expectSync(request.headers['X-Suite-Branch'], '4');
            if (request.path == '/srm/pos/sessions/active') {
              return response({'session': null});
            }
            expectSync(request.path, '/srm/pos/sessions');
            return response([
              {
                'session': {
                  'id': 17,
                  'session_number': 'POS-17',
                  'register_name': 'Warehouse register',
                  'status': 'closed',
                  'opening_cash': 100,
                },
                'cash_currency': 'INR',
                'closing': {'expected_cash': 110, 'counted_cash': 108, 'variance': -2},
              },
            ]);
          }),
      );
      Future<void> open({required bool offline}) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          _testApp(
            home: PosSessionsPage(
              api: api,
              canManage: true,
              cacheScope: scope,
              headers: const {'X-Suite-Branch': '4'},
              offline: offline,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open(offline: false);
      expect(find.text('POS-17'), findsOneWidget);
      await open(offline: true);
      expect(find.text('Saved register sessions · offline'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Open Session')).onPressed, isNull);
      await tester.tap(find.text('POS-17'));
      await tester.pumpAndSettle();
      expect(find.text('INR -2.00'), findsOneWidget);
      expect(requests, 2);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await SuiteReadCache.clear('$scope:pos-sessions:4');
    },
  );

  testWidgets(
    'Android reopens saved POS return details offline',
    (tester) async {
      final scope = 'pos-returns-${DateTime.now().microsecondsSinceEpoch}';
      const path = '/srm/pos/returns';
      var requests = 0;
      final api = ApiClient(
        baseUrl: 'https://example.test/api/v1',
        store: MemoryStore(),
        transport: Dio()
          ..httpClientAdapter = FakeAdapter((request) async {
            requests++;
            expectSync(request.path, path);
            return response({
              'items': [
                {
                  'id': 18,
                  'return_number': 'RET-18',
                  'refund_amount': 25,
                  'status': 'completed',
                  'lines': [
                    {'description': 'Paper', 'quantity': 1, 'condition': 'sellable'},
                  ],
                },
              ],
            });
          }),
      );
      Future<void> open({required bool offline}) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          _testApp(
            home: PosReturnsPage(api: api, canCreate: true, scope: scope, offline: offline),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open(offline: false);
      await flushCrmDetailWrite('$scope:$path:');
      await open(offline: true);
      expect(find.text('Saved POS returns · offline'), findsOneWidget);
      expect(find.text('Create return'), findsNothing);
      await tester.tap(find.text('RET-18'));
      await tester.pumpAndSettle();
      expect(find.text('Paper'), findsOneWidget);
      expect(requests, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await SuiteReadCache.clear('$scope:$path:');
    },
  );

  testWidgets(
    'Android searches saved people and clears them when directory access ends',
    (tester) async {
      final scope = 'people-directory-${DateTime.now().microsecondsSinceEpoch}';
      var requests = 0;
      var denied = false;
      final api = ApiClient(
        baseUrl: 'https://example.test/api/v1',
        store: MemoryStore(),
        transport: Dio()
          ..httpClientAdapter = FakeAdapter((request) async {
            requests++;
            expectSync(request.path, '/users/directory');
            if (denied) return response({'detail': 'Directory access ended'}, 403);
            return response({
              'total': 2,
              'items': [
                {'id': 8, 'name': 'Asha Rao', 'email': 'asha@example.test', 'role': 'Manager'},
                {'id': 9, 'name': 'Rahul Rao', 'email': 'rahul@example.test', 'role': 'Employee'},
              ],
              'workspaces': [],
              'teams': [],
            });
          }),
      );
      Future<void> open({required bool offline}) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          _testApp(
            home: PeopleDirectoryPage(api: api, cacheScope: scope, offline: offline),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open(offline: false);
      expect(find.text('2 of 2 users'), findsOneWidget);
      await open(offline: true);
      expect(find.text('Saved people directory · offline'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'asha');
      await tester.pumpAndSettle();
      expect(find.text('Asha Rao'), findsOneWidget);
      expect(find.text('Rahul Rao'), findsNothing);
      expect(requests, 1);

      denied = true;
      await tester.tap(find.byTooltip('Refresh people'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Directory access ended'), findsOneWidget);
      expect(find.text('Asha Rao'), findsNothing);
      expect(await SuiteReadCache.read('$scope:/users/directory'), isNull);
      expect(requests, 2);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Android reopens a locked payslip offline for its employee only',
    (tester) async {
      final scope = 'employee-payslip-${DateTime.now().microsecondsSinceEpoch}';
      final period = DateTime.now();
      var requests = 0;
      final api = ApiClient(
        baseUrl: 'https://example.test/api/v1',
        store: MemoryStore(),
        transport: Dio()
          ..httpClientAdapter = FakeAdapter((request) async {
            requests++;
            if (request.path == '/payroll/my-payslips') {
              return response([
                {'month': period.month, 'year': period.year, 'net_salary': 4200},
              ]);
            }
            expectSync(request.path, '/payroll/payslip');
            return response({
              'payroll_record_id': 7,
              'payroll_status': 'Locked',
              'net_salary': 4200,
              'currency': 'INR',
            });
          }),
      );
      Future<void> open(String cacheScope, {required bool offline}) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          _testApp(
            home: MyPayslipsPage(api: api, cacheScope: cacheScope, offline: offline),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open(scope, offline: false);
      expect(find.text('INR 4200.00'), findsOneWidget);
      await open(scope, offline: true);
      expect(find.text('Saved payslip · offline'), findsOneWidget);
      expect(find.text('INR 4200.00'), findsOneWidget);
      expect(find.text('Download PDF'), findsNothing);
      await open('$scope-other', offline: true);
      expect(find.text('INR 4200.00'), findsNothing);
      expect(requests, 2);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      const storage = FlutterSecureStorage();
      final prefix = 'payslips_${Uri.encodeComponent(scope)}:';
      await storage.delete(key: '${prefix}history');
      await storage.delete(key: '$prefix${period.year}-${period.month}');
    },
  );

  testWidgets(
    'Android keeps assignment drafts and syncs progress after reconnect',
    (tester) async {
      const base = 'https://example.test/api/v1';
      final scope = jsonEncode([base, DateTime.now().microsecondsSinceEpoch, 7]);
      final key = '$scope:/project-management/work/assignments:1';
      var requests = 0;
      var connected = false;
      var synced = false;
      final version = List.filled(64, 'a').join();
      Json assignments() => {
        'total': 1,
        'items': [
          {
            'id': 7,
            'title': 'Count warehouse stock',
            'status': 'In Progress',
            'progress': 10,
            'progress_version': version,
            if (synced) 'notes': 'Counted the first aisle.',
          },
        ],
      };
      await SuiteReadCache.write(key, [assignments()]);
      final api = ApiClient(
        baseUrl: base,
        store: MemoryStore(),
        transport: Dio()
          ..httpClientAdapter = FakeAdapter((request) async {
            requests++;
            expectSync(connected, true);
            if (request.method == 'POST') {
              expectSync(request.path, '/project-management/work/tasks/7/progress');
              expectSync(request.headers['X-Suite-Organization'], '7');
              expectSync(request.headers['X-Offline-Operation'], isNotEmpty);
              expectSync(request.data, {
                'progress_percent': 10,
                'notes': 'Counted the first aisle.',
                'expected_progress_version': version,
              });
              synced = true;
              return response({});
            }
            return response(assignments());
          }),
      );
      Future<void> open() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          _testApp(
            home: MyAssignmentsPage(
              api: api,
              cacheScope: scope,
              canExecute: true,
              offline: !connected,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Count warehouse stock'));
        await tester.pumpAndSettle();
      }

      await open();
      await tester.enterText(
        find.widgetWithText(TextField, 'Work notes'),
        'Counted the first aisle.',
      );
      final links = find.widgetWithText(TextField, 'Evidence links (one per line)');
      await tester.scrollUntilVisible(links, 140, scrollable: find.byType(Scrollable).first);
      await tester.enterText(links, 'https://example.test/evidence');
      final save = find.text('Save on device');
      await tester.scrollUntilVisible(save, 140, scrollable: find.byType(Scrollable).first);
      await tester.tap(save);
      await tester.pumpAndSettle();
      await open();
      expect(find.text('Local draft saved on this device.'), findsOneWidget);
      expect(find.text('Counted the first aisle.'), findsOneWidget);
      await tester.scrollUntilVisible(links, 140, scrollable: find.byType(Scrollable).first);
      expect(find.text('https://example.test/evidence'), findsOneWidget);
      final submit = find.widgetWithText(FilledButton, 'Submit for Review');
      await tester.scrollUntilVisible(submit, 140, scrollable: find.byType(Scrollable).first);
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      final queue = find.text('Queue progress');
      await tester.scrollUntilVisible(queue, -140, scrollable: find.byType(Scrollable).first);
      await tester.tap(queue);
      await tester.pumpAndSettle();
      expect(find.text('Progress queued for sync.'), findsOneWidget);
      expect(requests, 0);
      connected = true;
      await open();
      expect(synced, isTrue);
      expect(requests, 2);
      expect(find.text('Progress queued for sync.'), findsNothing);
      final remove = find.text('Remove local draft');
      await tester.scrollUntilVisible(remove, 100, scrollable: find.byType(Scrollable).first);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await SuiteReadCache.clear(key);
    },
  );

  testWidgets(
    'Android saves HRMS service eligibility and reopens categories offline',
    (tester) async {
      final scope = 'hrms-categories-${DateTime.now().microsecondsSinceEpoch}';
      const path = '/access/services/employee-categories';
      var requests = 0;
      var saved = false;
      final api = ApiClient(
        baseUrl: 'https://example.test/api/v1',
        store: MemoryStore(),
        transport: Dio()
          ..httpClientAdapter = FakeAdapter((request) async {
            requests++;
            if (request.path == '/branches/context') {
              return response({
                'branches': [
                  {
                    'id': 4,
                    'name': 'Main branch',
                    'is_active': true,
                    'can_write': true,
                  },
                ],
              });
            }
            if (request.path == '/access/services/employee-category-services') {
              expectSync(request.headers['X-Suite-Branch'], '4');
              return response({
                'pages': 1,
                'items': [
                  {
                    'id': 16,
                    'name': 'Stock audit',
                    'code': 'AUDIT',
                    'category_ids': [],
                    'revision': 9,
                  },
                ],
              });
            }
            expectSync(request.path, path);
            if (request.method == 'PUT') {
              expectSync(request.headers['X-Suite-Branch'], '4');
              expectSync(request.data['version'], 4);
              expectSync(request.data['service_links'], [
                {
                  'service_id': 16,
                  'category_ids': ['warehouse'],
                  'expected_revision': 9,
                },
              ]);
              saved = true;
            }
            return response({
              'version': saved ? 5 : 4,
              'can_manage': true,
              'categories': [
                {
                  'id': 'warehouse',
                  'name': 'Warehouse',
                  'active': true,
                  'children': [],
                },
              ],
            });
          }),
      );
      Future<void> open({required bool offline}) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          _testApp(
            home: EmployeeCategoriesPage(
              api: api,
              cacheScope: scope,
              offline: offline,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open(offline: false);
      await tester.tap(find.text('Warehouse'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Services for this category'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Main branch'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stock audit'));
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save HRMS categories'));
      await tester.pumpAndSettle();
      expect(find.text('Employee categories saved.'), findsOneWidget);
      expect(saved, isTrue);
      expect((await SuiteReadCache.read('$scope:$path'))?.single['version'], 5);
      expect(requests, 4);

      await open(offline: true);
      expect(find.text('Warehouse'), findsOneWidget);
      expect(find.text('Saved employee categories · offline'), findsOneWidget);
      expect(find.text('Add category'), findsNothing);
      expect(requests, 4);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await SuiteReadCache.clear('$scope:$path');
    },
  );

  testWidgets(
    'Android queues and retries an offline product in its selected branch',
    (tester) async {
      const base = 'https://example.test/api/v1';
      final user = DateTime.now().microsecondsSinceEpoch;
      final scope = '["$base",$user,7]';
      final drafts = InventoryOfflineCreates(scope);
      final inventoryKey = '$scope:${InventoryOfflineCreates.itemsEndpoint}';
      await SuiteReadCache.write(inventoryKey, [
        {'id': 2, 'sku': 'PREVIOUS'},
      ]);
      final submissions = <RequestOptions>[];
      var branchRequests = 0;
      var connected = true;
      final dio = Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          expectSync(request.headers['X-Suite-Organization'], '7');
          if (request.method == 'GET') {
            branchRequests++;
            return response(
              connected
                  ? {
                      'branches': [
                        {
                          'id': 3,
                          'name': 'North warehouse',
                          'can_write': true,
                          'is_active': true,
                        },
                        {
                          'id': 4,
                          'name': 'Read-only warehouse',
                          'can_write': false,
                          'is_active': true,
                        },
                      ],
                    }
                  : {'detail': 'Unavailable'},
              connected ? 200 : 503,
            );
          }
          submissions.add(request);
          return connected
              ? response({'id': 1}, 201)
              : response({'detail': 'Unavailable'}, 503);
        });
      final api = ApiClient(
        baseUrl: base,
        store: MemoryStore(),
        transport: dio,
      );
      await api.acceptTokens({
        'access_token': 'device-qa',
        'refresh_token': 'device-qa',
      });
      expect(await drafts.writableBranches(api), hasLength(1));
      connected = false;
      await tester.pumpWidget(
        _testApp(
          home: InventoryDraftsPage(api: api, drafts: drafts, offline: true),
        ),
      );
      final branchPicker = find.byType(DropdownButtonFormField<int>);
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (branchPicker.evaluate().isEmpty &&
          DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(branchPicker);
      await tester.pumpAndSettle();
      expect(find.text('Read-only warehouse'), findsNothing);
      await tester.tap(find.text('North warehouse').last);
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      for (final (index, value) in [
        (0, 'QA Product'),
        (1, 'QA-SKU'),
        (2, 'INR'),
        (3, 'QA Accessories'),
      ]) {
        final field = fields.at(index);
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tester.pumpAndSettle();
      }
      for (final (label, value) in [('Barcode', '00012345'), ('HSN code', '4819')]) {
        final field = find.widgetWithText(TextFormField, label);
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tester.pumpAndSettle();
      }
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final save = find.text('Save product draft').hitTestable();
      await tester.scrollUntilVisible(
        save,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      final saved = (await drafts.entries()).single;
      expect(saved['branch'], 3);
      expect(saved['product']['code'], 'QA-SKU');
      expect(saved['product']['category'], 'QA Accessories');
      expect(saved['product']['barcode'], '00012345');
      expect(saved['product']['hsn_code'], '4819');
      expect(branchRequests, 1);
      expect(submissions, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      final reopened = InventoryOfflineCreates(
        scope,
        invalidate: SuiteReadCache.invalidate,
      );
      await reopened.sync(api);
      expect(
        (await SuiteReadCache.snapshot(inventoryKey))?.invalidated,
        isFalse,
      );
      expect(
        (await reopened.entries()).single['operation'],
        saved['operation'],
      );
      connected = true;
      await reopened.sync(api);
      expect(await reopened.entries(), isEmpty);
      final snapshot = await SuiteReadCache.snapshot(inventoryKey);
      expect(snapshot?.invalidated, isTrue);
      expect(snapshot?.rows.single['sku'], 'PREVIOUS');
      expect(submissions, hasLength(2));
      for (final request in submissions) {
        expect(request.path, '/catalog/items');
        expect(request.headers['X-Suite-Branch'], '3');
        expect(request.headers['X-Offline-Operation'], saved['operation']);
        expect(request.data['category'], 'QA Accessories');
        expect(request.data['barcode'], '00012345');
        expect(request.data['hsn_code'], '4819');
      }
    },
  );

  testWidgets('Android reopens Customer 360 from a saved sales order', (
    tester,
  ) async {
    const orderPath = '/srm/sales-orders/1';
    const customerPath = '/record-360/company/19';
    const headers = {'X-Suite-Branch': '6'};
    final scope = jsonEncode(['https://example.test/api/v1', DateTime.now().microsecondsSinceEpoch, 7]);
    final requests = <String>[];
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()..httpClientAdapter = FakeAdapter((request) async {
        requests.add(request.path);
        expectSync(request.headers['X-Suite-Branch'], '6');
        if (request.path.startsWith(customerPath)) {
          expectSync(request.queryParameters['source'], 'srm');
        }
        return switch (request.path) {
          orderPath => response({'order_number': 'QA-ORDER-1', 'customer_id': 19}),
          customerPath => response({
            'name': 'QA Customer 360',
            'fields': {'industry': 'Wholesale'},
            'can_schedule_follow_up': true,
            'relations': [{'id': 14, 'kind': 'contact', 'name': 'QA buyer'}],
          }),
          '/crm/contacts/14' => response({'full_name': 'QA buyer', 'job_title': 'Purchasing lead'}),
          '$customerPath/work' => response({'items': [{'title': 'QA customer follow-up', 'source': 'service_followup', 'source_id': 52}]}),
          '/follow-ups/52' => response({'title': 'QA customer follow-up', 'status': 'Due', 'customer_name': 'QA Customer 360', 'activities': [{'action': 'created', 'actor_name': 'Sales coordinator'}]}),
          '/follow-ups' => response({'id': 53}, 201),
          '$customerPath/events' => response({'items': [{'title': 'QA customer note', 'body': 'Confirmed delivery window', 'source': 'crm'}]}),
          _ => throw StateError(request.path),
        };
      }),
    );
    await api.acceptTokens({'access_token': 'device-qa', 'refresh_token': 'device-qa'});

    Future<Finder> visible(String text) async {
      final finder = find.text(text).hitTestable();
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(finder, findsOneWidget);
      return finder;
    }

    for (final offline in [false, true]) {
      await tester.pumpWidget(_testApp(home: SalesOrderPage(
        api: api, summary: const {'id': 1}, offline: offline,
        cacheScope: scope, scopeHeaders: headers,
      )));
      await tester.tap(await visible('Open customer 360'));
      await visible('Wholesale');
      expect(find.text('Schedule follow-up'), offline ? findsNothing : findsOneWidget);
      await tester.tap(await visible('QA buyer'));
      await visible('Purchasing lead');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(await visible('Focus'));
      await tester.tap(await visible('QA customer follow-up'));
      await visible('created');
      if (offline) await visible('Saved activity history');
      await tester.tap(await visible('Close'));
      await tester.pumpAndSettle();
      await tester.tap(await visible('History'));
      await tester.tap(await visible('QA customer note'));
      await visible('Confirmed delivery window');
      if (offline) {
        await tester.tap(await visible('Summary'));
        await tester.tap(await visible('Draft follow-up offline'));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Purpose / next action'), 'Offline delivery call');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        for (final label in ['Choose due date and time', 'OK', 'OK', 'Save draft']) {
          final target = find.text(label).last;
          await tester.ensureVisible(target);
          await tester.tap(target);
          await tester.pumpAndSettle();
        }
        await visible('Saved follow-ups (1)');
        expect(requests.where((path) => path == '/follow-ups'), isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(_testApp(home: SalesOrderPage(
          api: api, summary: const {'id': 1}, offline: true,
          cacheScope: scope, scopeHeaders: headers,
        )));
        await tester.tap(await visible('Open customer 360'));
        await visible('Saved follow-ups (1)');
        await tester.tap(find.byTooltip('Refresh customer'));
        await visible('Schedule follow-up');
        await tester.pumpAndSettle();
        expect(find.text('Saved follow-ups (1)'), findsNothing);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await flushCrmDetailWrite('$scope:$orderPath:6');
      await flushCrmDetailWrite('$scope:$customerPath:6');
      await flushCrmDetailWrite('$scope:/crm/contacts/14:6');
      await flushCrmDetailWrite('$scope:$customerPath/work:6:srm:all:');
      await flushCrmDetailWrite('$scope:/follow-ups/52:6');
      await flushCrmDetailWrite('$scope:$customerPath/events:6:srm:all:');
    }
    expect(requests, [orderPath, customerPath, '/crm/contacts/14', '$customerPath/work', '/follow-ups/52', '$customerPath/events', '/follow-ups', customerPath]);
  });

  testWidgets('Android saves and reopens stock, sales, and CRM details offline', (
    tester,
  ) async {
    final scope = 'device-qa-${DateTime.now().microsecondsSinceEpoch}';
    final fixtures = <String, Json>{
      '/srm/inventory/items/1': {
        'item_name': 'QA stock',
        'unit_code': 'EA',
        'average_cost': '12.50',
        'min_stock': '3.25',
        'stock_value': '62.50',
        'currency': 'USD',
        'balances': [
          {'warehouse_id': 41, 'warehouse_name': 'QA warehouse', 'quantity': 5},
        ],
        'ledger': [
          {
            'movement_number': 'QA movement',
            'warehouse_name': 'QA warehouse',
            'quantity_in': 5,
            'rate': '12.50',
            'value': '62.50',
          },
        ],
      },
      '/srm/sales-orders/1': {
        'order_number': 'QA order',
        'currency': 'INR',
        'terms': 'Payment due in 30 days',
        'engagement': {'engagement_number': 'QA-ENG-1', 'status': 'active'},
        'invoices': [
          {
            'id': 2,
            'invoice_number': 'QA linked invoice',
            'status': 'partially_paid',
            'currency': 'USD',
            'total_amount': 100,
            'due_date': '2026-12-31',
            'paid_amount': 40,
            'balance_amount': 60,
          },
        ],
        'lines': [
          {'description': 'QA order line', 'quantity': 2, 'tax_amount': 18},
        ],
      },
      '/crm/lead-management/leads/1': {
        'first_name': 'QA lead',
        'source': 'QA referral',
        'email': 'qa@example.test',
        'version': 2,
      },
      '/srm/invoices/1': {
        'invoice_number': 'QA invoice',
        'lines': [
          {'description': 'QA invoice line', 'quantity': 2},
        ],
      },
    };
    var requests = 0;
    final transportErrors = <String>[];
    final blockedRefreshes = <String, Completer<void>>{};
    final dio = Dio()
      ..httpClientAdapter = FakeAdapter((request) async {
        requests++;
        expectSync(request.method, 'GET');
        await blockedRefreshes[request.path]?.future;
        return response(fixtures[request.path]!);
      });
    dio.interceptors.add(
      InterceptorsWrapper(
        onError: (error, handler) {
          transportErrors.add('${error.requestOptions.path}: ${error.error}');
          handler.next(error);
        },
      ),
    );
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: dio,
    );
    final pages = <(Widget Function(bool), String)>[
      (
        (offline) => GstInvoicePage(
          api: api,
          id: 1,
          offline: offline,
          cacheScope: scope,
        ),
        'QA invoice line',
      ),
      (
        (offline) => InventoryProductPage(
          api: api,
          summary: const {'id': 1},
          offline: offline,
          cacheScope: scope,
        ),
        'QA movement',
      ),
      (
        (offline) => SalesOrderPage(
          api: api,
          summary: const {'id': 1},
          offline: offline,
          cacheScope: scope,
        ),
        'QA order line',
      ),
      (
        (offline) => CrmLeadPage(
          api: api,
          summary: const {'id': 1},
          offline: offline,
          cacheScope: scope,
        ),
        'QA referral',
      ),
    ];
    Future<void> findDetail(String expected) async {
      final detail = find.text(expected);
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
        if (detail.evaluate().isNotEmpty) return;
        final list = find.byType(ListView);
        if (list.evaluate().length == 1 &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty) {
          await tester.drag(list, const Offset(0, -180));
        }
      }
      expect(
        detail,
        findsOneWidget,
        reason:
            'requests=$requests; '
            'transportErrors=$transportErrors; '
            'rendered=${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).toList()}',
      );
    }

    for (final (page, expected) in pages) {
      await tester.pumpWidget(_testApp(home: page(false)));
      await findDetail(expected);
      if (expected == 'QA invoice line') {
        final cached = await SuiteReadCache.read('$scope:/srm/invoices/1');
        expect(cached?.single['invoice_number'], 'QA invoice');
      }
      final requestsBeforeOffline = requests;
      if (const {
        'QA movement',
        'QA order line',
        'QA invoice line',
      }.contains(expected)) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(_testApp(home: page(false)));
        await findDetail(expected);
        expect(requests, requestsBeforeOffline);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(_testApp(home: page(true)));
      if (expected == 'QA order line') {
        await findDetail('partially paid · Total USD 100 · Due 2026-12-31 · Paid USD 40 · Balance USD 60');
        await findDetail('Payment due in 30 days');
      }
      if (expected == 'QA movement') {
        await findDetail('12.50');
        await findDetail('3.25');
        await findDetail('USD 62.50');
        await findDetail('QA warehouse');
        await findDetail('5 EA');
        await findDetail('QA warehouse · In 5 · Out 0 · Rate 12.50 · Value 62.50');
      }
      await findDetail(expected);
      if (expected == 'QA order line') {
        expect(find.textContaining('Tax INR 18'), findsOneWidget);
        await findDetail('QA-ENG-1 · active');
      }
      expect(find.text('qa@example.test'), findsNothing);
      expect(requests, requestsBeforeOffline);
      await tester.pumpWidget(const SizedBox.shrink());
    }
    expect(requests, 4);

    await tester.pumpWidget(
      _testApp(
        home: InventoryProductPage(
          api: api,
          summary: const {
            'id': 2,
            'item_name': 'Unopened catalogue product',
            'category_name': 'Accessories',
            'hsn_code': '8471',
            'sales_rate': 125.5,
            'gst_rate': 18,
          },
          offline: true,
          cacheScope: scope,
        ),
      ),
    );
    await findDetail('125.5');
    expect(find.text('Accessories'), findsOneWidget);
    expect(find.text('8471'), findsOneWidget);
    expect(find.text('18'), findsOneWidget);
    expect(requests, 4);

    await tester.pumpWidget(const SizedBox.shrink());
    await SuiteReadCache.invalidateInventoryItem(scope, 1);
    final productRefresh = blockedRefreshes['/srm/inventory/items/1'] =
        Completer<void>();
    fixtures['/srm/inventory/items/1']!['item_name'] = 'Updated QA stock';
    await tester.pumpWidget(_testApp(home: pages[1].$1(false)));
    await findDetail('QA stock');
    expect(requests, 5);
    expect(find.text('Updated QA stock'), findsNothing);
    productRefresh.complete();
    await findDetail('Updated QA stock');

    await tester.pumpWidget(const SizedBox.shrink());
    await SuiteReadCache.invalidate('$scope:/srm/sales-orders/1');
    final orderRefresh = blockedRefreshes['/srm/sales-orders/1'] =
        Completer<void>();
    fixtures['/srm/sales-orders/1']!['terms'] = 'Payment due in 45 days';
    await tester.pumpWidget(_testApp(home: pages[2].$1(false)));
    await findDetail('Payment due in 30 days');
    expect(requests, 6);
    expect(find.text('Payment due in 45 days'), findsNothing);
    orderRefresh.complete();
    await findDetail('Payment due in 45 days');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(_testApp(home: pages[0].$1(false)));
    await findDetail('QA invoice line');
    expect(requests, 6);
    fixtures['/srm/invoices/1']!['lines'] = [
      {'description': 'Updated invoice line', 'quantity': 3},
    ];
    await tester.tap(find.text('Refresh').hitTestable());
    await findDetail('Updated invoice line');
    expect(requests, 7);
  });
}
