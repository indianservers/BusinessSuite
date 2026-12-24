import 'package:business_suite_mobile/app_controller.dart';
import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/core/models.dart';
import 'package:business_suite_mobile/core/crm_offline_edits.dart';
import 'package:business_suite_mobile/core/inventory_offline_creates.dart';
import 'package:business_suite_mobile/core/inventory_stock_receipts.dart';
import 'package:business_suite_mobile/core/sales_order_drafts.dart';
import 'package:business_suite_mobile/features/pms_catalog.dart';
import 'package:business_suite_mobile/suite_theme.dart';
import 'package:business_suite_mobile/features/appointment_booking_page.dart';
import 'package:business_suite_mobile/features/assignment_review_history_page.dart';
import 'package:business_suite_mobile/features/branch_membership_page.dart';
import 'package:business_suite_mobile/features/commercial_document_history_page.dart';
import 'package:business_suite_mobile/features/crm_calendar_integrations_page.dart';
import 'package:business_suite_mobile/features/crm_calendar_page.dart';
import 'package:business_suite_mobile/features/crm_contact_page.dart';
import 'package:business_suite_mobile/features/crm_customer_page.dart';
import 'package:business_suite_mobile/features/crm_deal_page.dart';
import 'package:business_suite_mobile/features/crm_deal_stage_page.dart';
import 'package:business_suite_mobile/features/crm_engagements_page.dart';
import 'package:business_suite_mobile/features/crm_follow_ups_page.dart';
import 'package:business_suite_mobile/features/crm_forecast_page.dart';
import 'package:business_suite_mobile/features/crm_lead_page.dart';
import 'package:business_suite_mobile/features/crm_lost_analysis_page.dart';
import 'package:business_suite_mobile/features/crm_new_lead_page.dart';
import 'package:business_suite_mobile/features/crm_pipeline_page.dart';
import 'package:business_suite_mobile/features/crm_quotation_catalog_page.dart';
import 'package:business_suite_mobile/features/crm_quotation_draft_page.dart';
import 'package:business_suite_mobile/features/crm_quotation_line_page.dart';
import 'package:business_suite_mobile/features/crm_quotation_page.dart';
import 'package:business_suite_mobile/features/crm_sales_funnel_page.dart';
import 'package:business_suite_mobile/features/crm_sales_performance_page.dart';
import 'package:business_suite_mobile/features/crm_sales_targets_page.dart';
import 'package:business_suite_mobile/features/crm_statistics_page.dart';
import 'package:business_suite_mobile/features/crm_task_page.dart';
import 'package:business_suite_mobile/features/crm_tickets_page.dart';
import 'package:business_suite_mobile/features/employee_categories_page.dart';
import 'package:business_suite_mobile/features/finance_chart_page.dart';
import 'package:business_suite_mobile/features/finance_party_page.dart';
import 'package:business_suite_mobile/features/finance_vouchers_page.dart';
import 'package:business_suite_mobile/features/gst_collections_page.dart';
import 'package:business_suite_mobile/features/gst_invoice_history_page.dart';
import 'package:business_suite_mobile/features/gst_invoice_page.dart';
import 'package:business_suite_mobile/features/inventory_batch_page.dart';
import 'package:business_suite_mobile/features/inventory_drafts_page.dart';
import 'package:business_suite_mobile/features/inventory_finance_report_page.dart';
import 'package:business_suite_mobile/features/inventory_movement_products_page.dart';
import 'package:business_suite_mobile/features/inventory_pending_movements_page.dart';
import 'package:business_suite_mobile/features/inventory_procurement_page.dart';
import 'package:business_suite_mobile/features/inventory_sales_product_links_page.dart';
import 'package:business_suite_mobile/features/inventory_stock_movement_page.dart';
import 'package:business_suite_mobile/features/login_page.dart';
import 'package:business_suite_mobile/features/my_assignments_page.dart';
import 'package:business_suite_mobile/features/my_attendance_page.dart';
import 'package:business_suite_mobile/features/my_leave_page.dart';
import 'package:business_suite_mobile/features/my_payslips_page.dart';
import 'package:business_suite_mobile/features/my_roster_page.dart';
import 'package:business_suite_mobile/features/my_timesheets_page.dart';
import 'package:business_suite_mobile/features/notes_page.dart';
import 'package:business_suite_mobile/features/payment_requests_page.dart';
import 'package:business_suite_mobile/features/people_directory_page.dart';
import 'package:business_suite_mobile/features/people_membership_page.dart';
import 'package:business_suite_mobile/features/people_membership_removal_page.dart';
import 'package:business_suite_mobile/features/people_page.dart';
import 'package:business_suite_mobile/features/pms_board_page.dart';
import 'package:business_suite_mobile/features/pms_feature_hub.dart';
import 'package:business_suite_mobile/features/pms_native_views.dart';
import 'package:business_suite_mobile/features/pms_planner_page.dart';
import 'package:business_suite_mobile/features/pms_project_overview_page.dart';
import 'package:business_suite_mobile/features/pos_returns_page.dart';
import 'package:business_suite_mobile/features/pos_sessions_page.dart';
import 'package:business_suite_mobile/features/power_environment_page.dart';
import 'package:business_suite_mobile/features/sales_billing_plan_page.dart';
import 'package:business_suite_mobile/features/sales_contract_page.dart';
import 'package:business_suite_mobile/features/sales_customer_360_page.dart';
import 'package:business_suite_mobile/features/sales_dashboard_page.dart';
import 'package:business_suite_mobile/features/sales_engagement_page.dart';
import 'package:business_suite_mobile/features/sales_offering_report_page.dart';
import 'package:business_suite_mobile/features/sales_order_drafts_page.dart';
import 'package:business_suite_mobile/features/sales_order_page.dart';
import 'package:business_suite_mobile/features/sales_plan_expiry_page.dart';
import 'package:business_suite_mobile/features/sales_profitability_page.dart';
import 'package:business_suite_mobile/features/sales_revenue_events_page.dart';
import 'package:business_suite_mobile/features/suite_dashboard.dart';
import 'package:business_suite_mobile/features/suite_notifications_page.dart';
import 'package:business_suite_mobile/features/workspace_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/api_client_test.dart' show FakeAdapter, MemoryStore, response;

// Render each page without a live server. Stateful workflows and successful
// responses are covered separately in suite_offline_details_test.dart.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const scope = '["https://layout.example.test/api/v1",1,1]';
  const sample = {
    'id': 1,
    'name': 'Meridian Trading',
    'title': 'Annual review',
    'full_name': 'Sample person',
    'email': 'demo@example.test',
    'role': 'member',
    'status': 'draft',
  };
  late ApiClient api;
  late AppController controller;
  late PmsCatalog catalog;
  setUpAll(() async {
    catalog = await PmsCatalog.load();
  });
  final pages = <String, Widget Function()>{
    'AppointmentBookingPage': () =>
        AppointmentBookingPage(api: api, headers: const {}),
    'AssignmentReviewHistoryPage': () => AssignmentReviewHistoryPage(
      api: api,
      taskId: 1,
      title: 'Quarterly review',
    ),
    'BranchMembershipPage': () =>
        BranchMembershipPage(api: api, branches: const [sample], actorId: 1),
    'CommercialDocumentHistoryPage': () => CommercialDocumentHistoryPage(
      api: api,
      path: '/documents/1/history',
      offline: false,
      scopeHeaders: const {},
      cacheScope: scope,
      onOpenDocument: (_, _) {},
      relatedDocumentTooltip: 'Related document',
    ),
    'CrmCalendarIntegrationsPage': () =>
        CrmCalendarIntegrationsPage(api: api, headers: const {}),
    'CrmCalendarPage': () => CrmCalendarPage(api: api, headers: const {}),
    'CrmContactPage': () => CrmContactPage(
      api: api,
      summary: sample,
      offline: false,
      scopeHeaders: const {},
    ),
    'CrmCustomerPage': () => CrmCustomerPage(
      api: api,
      summary: sample,
      offline: false,
      scopeHeaders: const {},
    ),
    'CrmDealPage': () => CrmDealPage(
      api: api,
      summary: sample,
      offline: false,
      scopeHeaders: const {},
    ),
    'CrmDealStagePage': () =>
        CrmDealStagePage(api: api, id: 1, scopeHeaders: const {}),
    'CrmEngagementsPage': () =>
        CrmEngagementsPage(api: api, kind: CrmEngagementKind.calls),
    'CrmFollowUpsPage': () => CrmFollowUpsPage(
      api: api,
      headers: const {},
      cacheScope: scope,
      offline: false,
      canEdit: true,
    ),
    'CrmForecastPage': () => CrmForecastPage(
      api: api,
      headers: const {},
      scope: scope,
      offline: false,
      canSnapshot: true,
    ),
    'CrmLeadPage': () => CrmLeadPage(api: api, summary: sample, offline: false),
    'CrmLostAnalysisPage': () => CrmLostAnalysisPage(
      api: api,
      headers: const {},
      scope: scope,
      offline: false,
    ),
    'CrmNewLeadPage': () => CrmNewLeadPage(api: api),
    'CrmLeadDraftsPage': () =>
        CrmLeadDraftsPage(queue: CrmOfflineEdits(scope), api: api),
    'CrmPipelinePage': () => CrmPipelinePage(
      api: api,
      scopeHeaders: const {},
      cacheScope: scope,
      offline: false,
      dealBuilder: (_, _, _) => const SizedBox.shrink(),
    ),
    'CrmQuotationCatalogPage': () => CrmQuotationCatalogPage(
      api: api,
      scopeHeaders: const {},
      currency: 'INR',
    ),
    'CrmQuotationDraftPage': () =>
        CrmQuotationDraftPage(api: api, scopeHeaders: const {}),
    'CrmQuotationLinePage': () =>
        CrmQuotationLinePage(api: api, quoteId: 1, scopeHeaders: const {}),
    'CrmQuotationPage': () => CrmQuotationPage(
      api: api,
      summary: sample,
      offline: false,
      scopeHeaders: const {},
    ),
    'CrmSalesFunnelPage': () => CrmSalesFunnelPage(
      api: api,
      headers: const {},
      scope: scope,
      offline: false,
    ),
    'CrmSalesPerformancePage': () => CrmSalesPerformancePage(
      api: api,
      headers: const {},
      scope: scope,
      offline: false,
    ),
    'CrmSalesTargetsPage': () => CrmSalesTargetsPage(
      api: api,
      headers: const {},
      scope: scope,
      offline: false,
      canCreate: true,
    ),
    'CrmStatisticsPage': () => CrmStatisticsPage(
      api: api,
      headers: const {},
      scope: scope,
      offline: false,
    ),
    'CrmTaskPage': () => CrmTaskPage(
      api: api,
      summary: sample,
      offline: false,
      scopeHeaders: const {},
    ),
    'CrmTicketsPage': () => CrmTicketsPage(
      api: api,
      headers: const {},
      cacheScope: scope,
      offline: false,
    ),
    'EmployeeCategoriesPage': () => EmployeeCategoriesPage(api: api),
    'FinanceChartPage': () => FinanceChartPage(api: api),
    'FinancePartyPage': () => FinancePartyPage(api: api, id: 1),
    'FinanceVouchersPage': () => FinanceVouchersPage(api: api),
    'GstCollectionsPage': () => GstCollectionsPage(
      api: api,
      scopeHeaders: const {},
      cacheScope: scope,
      offline: false,
    ),
    'GstInvoiceHistoryPage': () => GstInvoiceHistoryPage(
      api: api,
      invoiceId: 1,
      scopeHeaders: const {},
      cacheScope: scope,
      offline: false,
    ),
    'GstInvoicePage': () => GstInvoicePage(api: api, id: 1),
    'InventoryBatchPage': () => InventoryBatchPage(
      api: api,
      summary: sample,
      scopeHeaders: const {},
      cacheScope: scope,
      offline: false,
    ),
    'InventoryDraftsPage': () =>
        InventoryDraftsPage(api: api, drafts: InventoryOfflineCreates(scope)),
    'InventoryFinanceReportPage': () => InventoryFinanceReportPage(
      api: api,
      report: InventoryFinanceReport.overview,
      scopeHeaders: const {},
      cacheScope: scope,
      offline: false,
    ),
    'InventoryMovementProductsPage': () => InventoryMovementProductsPage(
      api: api,
      cacheScope: scope,
      headers: const {},
      mode: InventoryMovementMode.stockIn,
    ),
    'InventoryPendingMovementsPage': () => InventoryPendingMovementsPage(
      api: api,
      receipts: InventoryStockReceipts(scope),
    ),
    'InventoryProcurementPage': () => InventoryProcurementPage(
      api: api,
      kind: ProcurementRecord.values.first,
      summary: sample,
      scopeHeaders: const {},
      cacheScope: scope,
      offline: false,
    ),
    'InventorySalesProductLinksPage': () => InventorySalesProductLinksPage(
      api: api,
      headers: const {},
      cacheScope: scope,
      item: 1,
      itemName: 'Sample item',
      offline: false,
      canLink: true,
      canRemove: true,
    ),
    'InventoryStockMovementPage': () => InventoryStockMovementPage(
      api: api,
      productId: 1,
      scopeHeaders: const {},
    ),
    'LoginPage': () => LoginPage(onServerChanged: (_) async {}),
    'MyAssignmentsPage': () => MyAssignmentsPage(api: api, canExecute: true),
    'MyAttendancePage': () => MyAttendancePage(api: api),
    'MyLeavePage': () => MyLeavePage(api: api),
    'MyPayslipsPage': () => MyPayslipsPage(api: api),
    'MyRosterPage': () => MyRosterPage(api: api, employeeId: 1),
    'MyTimesheetsPage': () =>
        MyTimesheetsPage(api: api, employeeId: 1, canCreate: true),
    'NotesPage': () => NotesPage(api: api),
    'PaymentRequestsPage': () => PaymentRequestsPage(
      api: api,
      sourceType: 'sales_order',
      sourceId: 1,
      scopeHeaders: const {},
    ),
    'PeopleDirectoryPage': () => PeopleDirectoryPage(api: api),
    'PeopleMembershipPage': () =>
        PeopleMembershipPage(api: api, person: sample),
    'PeopleMembershipRemovalPage': () => PeopleMembershipRemovalPage(
      api: api,
      person: sample,
      membership: sample,
      isWorkspace: true,
    ),
    'PeoplePage': () => PeoplePage(
      controller: controller,
      workspace: const Workspace(1, 'Studio', 'admin'),
    ),
    'PmsBoardPage': () => PmsBoardPage(
      controller: controller,
      projectId: 1,
      catalog: catalog,
      openAction: (_, _, _) async {},
    ),
    'PmsOperationPage': () => PmsOperationPage(
      controller: controller,
      catalog: catalog,
      operation: catalog.operations.first,
      scope: const {},
    ),
    'PmsTimerPage': () => PmsTimerPage(controller: controller),
    'PmsMessagesPage': () => PmsMessagesPage(
      controller: controller,
      workspaceId: 1,
      catalog: catalog,
      openAction: (_, _, _) async {},
    ),
    'PmsPlannerPage': () => PmsPlannerPage(
      controller: controller,
      catalog: catalog,
      openAction: (_, _, _) async {},
    ),
    'PmsProjectOverviewPage': () => PmsProjectOverviewPage(
      api: api,
      projectId: 1,
      scopeHeaders: const {},
      cacheScope: scope,
      offline: false,
    ),
    'PosReturnsPage': () => PosReturnsPage(api: api, canCreate: true),
    'PosSessionsPage': () => PosSessionsPage(api: api, canManage: true),
    'PowerEnvironmentPage': () =>
        PowerEnvironmentPage(api: api, environment: 'demo'),
    'SalesBillingPlanPage': () => SalesBillingPlanPage(
      api: api,
      summary: sample,
      scopeHeaders: const {},
      cacheScope: scope,
      offline: false,
      canEdit: true,
    ),
    'SalesContractPage': () => SalesContractPage(
      api: api,
      summary: sample,
      scopeHeaders: const {},
      cacheScope: scope,
      offline: false,
      canEdit: true,
      onChanged: () {},
    ),
    'SalesCustomer360Page': () => SalesCustomer360Page(
      api: api,
      customerId: 1,
      scopeHeaders: const {},
      offline: false,
    ),
    'SalesDashboardPage': () => SalesDashboardPage(
      api: api,
      headers: const {},
      cacheScope: scope,
      offline: false,
    ),
    'SalesEngagementPage': () => SalesEngagementPage(
      api: api,
      summary: sample,
      scopeHeaders: const {},
      cacheScope: scope,
      offline: false,
    ),
    'SalesOfferingReportPage': () => SalesOfferingReportPage(
      api: api,
      headers: const {},
      scope: scope,
      offline: false,
    ),
    'NewSalesOrderPage': () => NewSalesOrderPage(api: api),
    'SalesOrderDraftsPage': () =>
        SalesOrderDraftsPage(api: api, drafts: SalesOrderDrafts(scope)),
    'SalesOrderPage': () =>
        SalesOrderPage(api: api, summary: sample, offline: false),
    'SalesPlanExpiryPage': () => SalesPlanExpiryPage(
      api: api,
      headers: const {},
      scope: scope,
      offline: false,
    ),
    'SalesProfitabilityPage': () => SalesProfitabilityPage(
      api: api,
      headers: const {},
      cacheScope: scope,
      offline: false,
    ),
    'SalesRevenueEventsPage': () => SalesRevenueEventsPage(
      api: api,
      headers: const {},
      cacheScope: scope,
      offline: false,
    ),
    'InventoryProductPage': () =>
        InventoryProductPage(api: api, summary: sample, offline: false),
    'SuiteNotificationsPage': () => SuiteNotificationsPage(api: api),
    'WorkspacePage': () => WorkspacePage(controller: controller),
  };
  for (final entry in pages.entries) {
    testWidgets('Layout without server · ${entry.key}', (tester) async {
      final transport = Dio()
        ..httpClientAdapter = FakeAdapter(
          (_) async =>
              response({'detail': 'Service temporarily unavailable'}, 503),
        );
      api = ApiClient(
        baseUrl: 'https://layout.example.test/api/v1',
        store: MemoryStore(),
        transport: transport,
      );
      await api.acceptTokens({'access_token': 'demo', 'refresh_token': 'demo'});
      controller = AppController(api, suiteLogin: true)
        ..loading = false
        ..user = SessionUser.fromJson({'id': 1, 'email': 'demo@example.test'});
      await tester.pumpWidget(
        MaterialApp(theme: suiteTheme(), home: entry.value()),
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byType(Scaffold), findsWidgets);
      if (entry.key == 'PmsPlannerPage') {
        for (final view in ['Week', 'Day', 'Agenda', 'Month']) {
          final choice = find.widgetWithText(ChoiceChip, view);
          await tester.ensureVisible(choice);
          await tester.pumpAndSettle();
          await tester.tap(choice);
          await tester.pumpAndSettle();
          expect(tester.widget<ChoiceChip>(choice).selected, isTrue);
        }
      }
      if (entry.key == 'LoginPage') {
        await tester.pumpAndSettle();
        final button = find.text('Continue');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.text('Enter your company server address.'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      controller.dispose();
      transport.close(force: true);
    });
  }
}
