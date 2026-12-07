import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/screens/dashboard/widgets/cancel_quote_confirm_sheet.dart';

import '../../../helper/helper.dart';

void main() {
  group('$CancelQuoteConfirmSheet', () {
    late Future<bool?> result;

    Future<void> open(WidgetTester tester) async {
      await tester.pumpApp(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => result = showCancelQuoteConfirmSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
        locale: const Locale('de'),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('asks the question and offers both answers', (tester) async {
      await open(tester);

      expect(find.text('Dieses ausstehende Kaufangebot stornieren?'), findsOneWidget);
      expect(find.text('Angebot stornieren'), findsOneWidget);
      expect(find.text('Angebot behalten'), findsOneWidget);
    });

    testWidgets('Angebot stornieren answers true', (tester) async {
      await open(tester);

      await tester.tap(find.text('Angebot stornieren'));
      await tester.pumpAndSettle();

      expect(await result, isTrue);
      expect(find.byType(CancelQuoteConfirmSheet), findsNothing);
    });

    testWidgets('Angebot behalten answers false', (tester) async {
      await open(tester);

      await tester.tap(find.text('Angebot behalten'));
      await tester.pumpAndSettle();

      expect(await result, isFalse);
      expect(find.byType(CancelQuoteConfirmSheet), findsNothing);
    });

    testWidgets('dismissing the sheet answers null', (tester) async {
      await open(tester);

      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      expect(await result, isNull);
    });
  });
}
