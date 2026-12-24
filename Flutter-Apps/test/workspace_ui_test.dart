import 'package:business_suite_mobile/workspace_ui.dart';
import 'package:business_suite_mobile/suite_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Copy an email directly from a contact without copying the label',
    (tester) async {
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: suiteTheme(),
          home: const Scaffold(body: RecordField('Email', 'team@example.test')),
        ),
      );
      await tester.tap(find.byTooltip('Copy Email'));
      await tester.pumpAndSettle();
      expect(copied, 'team@example.test');
      expect(find.text('Email copied'), findsOneWidget);
    },
  );
  testWidgets('Compact records support enlarged text and reduced motion', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: suiteTheme(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            textScaler: TextScaler.linear(1.6),
            disableAnimations: true,
          ),
          child: Scaffold(
            appBar: workspaceBar(
              SuiteArea.crm,
              title: const Text('Customer details'),
            ),
            body: ListView(
              children: const [
                RecordField('Phone', '+91 555 0100'),
                RecordField('Status', 'Awaiting confirmation'),
                SuiteNotice(
                  'No matching records',
                  hint: 'Try a different filter.',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Awaiting confirmation'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
