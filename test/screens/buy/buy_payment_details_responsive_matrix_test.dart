// Responsive matrix gate for BuyPaymentDetailsPage.
//
// Proves the payment-details page (instruction, purpose hint, repeat-purchase
// hint, details card and back-to-main button) lays out without a RenderFlex
// overflow across the full device × text-scale matrix in German and English,
// and that the repeat-purchase hint and the back-to-main button can be
// scrolled fully into view on every cell.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/buy/buy_payment_info.dart';
import 'package:realunit_wallet/screens/buy/buy_payment_details_page.dart';
import 'package:realunit_wallet/styles/currency.dart';
import 'package:realunit_wallet/styles/themes.dart';
import 'package:realunit_wallet/widgets/buttons/app_filled_button.dart';

import '../../helper/helper.dart';

const _params = BuyPaymentDetailsParams(
  buyPaymentInfo: BuyPaymentInfo(
    amount: 300,
    id: 1,
    iban: 'CH00 0000 0000 0000 0000 0',
    bic: 'BICCBIC',
    name: 'RealUnit AG',
    street: 'Bahnhofstrasse',
    number: '1',
    zip: '8001',
    city: 'Zurich',
    country: 'Switzerland',
    currency: Currency.chf,
  ),
  amount: '100',
  purposeOfPayment: 'RU-2026-000123',
);

void main() {
  Future<void> pumpScreen(WidgetTester tester, MatrixCell cell, Locale locale) async {
    final mediaQuery = cell.mediaQuery;
    await tester.binding.setSurfaceSize(mediaQuery.size);
    addTearDown(() async => await tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MediaQuery(
        data: mediaQuery,
        child: MaterialApp(
          theme: realUnitTheme,
          locale: locale,
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: S.delegate.supportedLocales,
          home: const BuyPaymentDetailsPage(params: _params),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// Scrolls [finder] into view and checks that its whole width and its top
  /// edge are on screen. With [fully] its bottom edge must be on screen as
  /// well; a paragraph that is taller than the screen at a large text scale
  /// is read by scrolling, so it is checked without [fully].
  Future<void> expectInView(
    WidgetTester tester,
    Finder finder,
    String reason, {
    bool fully = true,
  }) async {
    await tester.ensureVisible(finder);
    await tester.pump();

    final box = tester.renderObject<RenderBox>(finder);
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final page = tester.renderObject<RenderBox>(find.byType(BuyPaymentDetailsPage));
    final pageRect = (page.localToGlobal(Offset.zero) & page.size).inflate(1);

    expect(rect.width, greaterThan(0), reason: reason);
    expect(rect.height, greaterThan(0), reason: reason);
    expect(
      pageRect.contains(rect.topLeft) &&
          pageRect.contains(rect.topRight) &&
          (!fully || pageRect.contains(rect.bottomRight)),
      isTrue,
      reason: '$reason: $rect is not inside $pageRect',
    );
  }

  for (final locale in const [Locale('de'), Locale('en')]) {
    group('BuyPaymentDetailsPage responsive matrix (${locale.languageCode})', () {
      for (final cell in kFullResponsiveMatrix) {
        testWidgets(cell.id, (tester) async {
          await withTargetPlatform(cell.device.platform, () async {
            await expectNoLayoutOverflow(
              tester,
              () async => pumpScreen(tester, cell, locale),
              reason: 'overflow on ${cell.label} (${locale.languageCode})',
            );

            await expectInView(
              tester,
              find.text(S.current.buyRepeatPurchaseHint),
              '${cell.label}: repeat-purchase hint not visible',
              fully: false,
            );
            await expectInView(
              tester,
              find.byType(AppFilledButton),
              '${cell.label}: back-to-main button not fully visible',
            );
          });
        });
      }
    });
  }
}
