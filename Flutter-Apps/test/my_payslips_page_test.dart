import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/features/my_payslips_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  testWidgets('Locked payslip reopens offline in the same employee scope', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    var requests = 0;
    var denied = false;
    final now = DateTime.now();
    final api = ApiClient(
      baseUrl: 'https://example.test/api/v1',
      store: MemoryStore(),
      transport: Dio()
        ..httpClientAdapter = FakeAdapter((request) async {
          requests++;
          if (denied) return response({'detail': 'Payroll access ended'}, 403);
          switch (request.path) {
            case '/payroll/my-payslips':
              return response([
                {'month': now.month, 'year': now.year, 'net_salary': 4200},
              ]);
            case '/payroll/payslip':
              return response({
                'payroll_record_id': 17,
                'payroll_status': 'Locked',
                'net_salary': 4200,
                'currency': 'INR',
                'employee': {
                  'first_name': 'QA Employee',
                  'bank_account': 'never cache this',
                },
                'earnings': [
                  {'component_name': 'Basic pay', 'amount': 4200},
                ],
              });
            default:
              fail('Unexpected request ${request.path}');
          }
        }),
    );
    Future<void> open(String scope, {required bool offline}) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          home: MyPayslipsPage(api: api, cacheScope: scope, offline: offline),
        ),
      );
      await tester.pumpAndSettle();
    }

    await open('employee-7', offline: false);
    expect(find.text('INR 4200.00'), findsOneWidget);
    expect(find.text('Download PDF'), findsOneWidget);
    expect(requests, 2);
    expect(
      (await const FlutterSecureStorage().readAll()).values.join(),
      isNot(contains('never cache this')),
    );

    await open('employee-7', offline: true);
    expect(find.text('Saved payslip · offline'), findsOneWidget);
    expect(find.text('INR 4200.00'), findsOneWidget);
    expect(find.text('Download PDF'), findsNothing);
    expect(find.text('Send query to Payroll'), findsNothing);
    expect(requests, 2);

    await open('employee-8', offline: true);
    expect(find.text('INR 4200.00'), findsNothing);
    expect(find.textContaining('Connect to load this payslip'), findsOneWidget);
    expect(requests, 2);

    denied = true;
    await open('employee-7', offline: false);
    expect(find.textContaining('Payroll access ended'), findsOneWidget);
    await open('employee-7', offline: true);
    expect(find.text('INR 4200.00'), findsNothing);
    expect((await const FlutterSecureStorage().readAll()).keys, isEmpty);
    expect(requests, 4);
  });
}
