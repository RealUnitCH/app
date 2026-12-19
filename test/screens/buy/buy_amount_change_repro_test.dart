import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:intl/intl.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/repository/cache_repository.dart';
import 'package:realunit_wallet/packages/repository/supported_fiat_repository.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_brokerbot_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_price_service.dart';
import 'package:realunit_wallet/packages/service/dfx/models/brokerbot/dfx_buy_price_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/brokerbot/dfx_buy_shares_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/buy/buy_payment_info.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_buy_payment_info_service.dart';
import 'package:realunit_wallet/packages/service/session_cache.dart';
import 'package:realunit_wallet/packages/utils/fiat_amount.dart';
import 'package:realunit_wallet/screens/buy/buy_page.dart';
import 'package:realunit_wallet/screens/buy/cubits/buy_converter/buy_converter_cubit.dart';
import 'package:realunit_wallet/screens/buy/cubits/buy_payment_info/buy_payment_info_cubit.dart';
import 'package:realunit_wallet/screens/buy/widgets/buy_confirm_button.dart';
import 'package:realunit_wallet/screens/buy/widgets/payment_action_required.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/styles/currency.dart';
import 'package:realunit_wallet/widgets/buttons/app_filled_button.dart';

import '../../helper/helper.dart';

class MockDfxBrokerbotService extends Mock implements DfxBrokerbotService {}

class MockRealUnitBuyPaymentInfoService extends Mock
    implements RealUnitBuyPaymentInfoService {}

class MockDfxPriceService extends Mock implements DFXPriceService {}

class MockApiConfig extends Mock implements ApiConfig {}

class MockCacheRepository extends Mock implements CacheRepository {}

class MockSupportedFiatRepository extends Mock implements SupportedFiatRepository {}

/// Matches [BuyConverterCubit]'s 100 ms debounce, plus a little slack so the
/// timer body (brokerbot call → loading:false → payment-info fetch) can finish.
const _afterDebounce = Duration(milliseconds: 150);

/// Price per share of the stubbed brokerbot, in francs.
const _pricePerShare = 1.43;

/// Production-like floor: quotes below this return `AmountTooLow`, and the
/// error payload reports the same value as `minVolume`.
const _minVolume = 50.0;

const _locales = [
  Locale('de', 'CH'),
  Locale('de', 'DE'),
  Locale('en', 'US'),
  Locale('en', 'GB'),
];

void main() {
  late MockDfxBrokerbotService brokerbotService;
  late MockRealUnitBuyPaymentInfoService paymentInfoService;
  late MockSettingsBloc settingsBloc;

  void setupDependencyInjection() {
    final getIt = GetIt.instance;
    brokerbotService = MockDfxBrokerbotService();
    paymentInfoService = MockRealUnitBuyPaymentInfoService();

    getIt.registerSingleton<AppStore>(
      AppStore(() => MockApiConfig(), SessionCache(MockCacheRepository())),
    );
    getIt.registerSingleton<DfxBrokerbotService>(brokerbotService);
    getIt.registerSingleton<RealUnitBuyPaymentInfoService>(paymentInfoService);
    getIt.registerSingleton<DFXPriceService>(MockDfxPriceService());
    final fiatRepo = MockSupportedFiatRepository();
    when(() => fiatRepo.getBuyable()).thenAnswer((_) async => const [Currency.chf, Currency.eur]);
    when(() => fiatRepo.getSellable()).thenAnswer((_) async => const [Currency.chf]);
    when(() => fiatRepo.getAll()).thenAnswer((_) async => const [Currency.chf, Currency.eur]);
    getIt.registerSingleton<SupportedFiatRepository>(fiatRepo);
  }

  setUpAll(() {
    registerFallbackValue(Currency.chf);
    setupDependencyInjection();
  });

  tearDownAll(() async => await GetIt.instance.reset());

  setUp(() {
    reset(brokerbotService);
    reset(paymentInfoService);
    _stubProductionLikeQuotes(brokerbotService, paymentInfoService);
    settingsBloc = MockSettingsBloc();
    when(() => settingsBloc.state).thenReturn(const SettingsState());
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: const SettingsState(),
    );
  });

  tearDown(() => Intl.defaultLocale = null);

  Future<void> pumpLoadedBuyPage(WidgetTester tester, {Locale? locale}) async {
    await tester.pumpApp(
      BlocProvider<SettingsBloc>.value(value: settingsBloc, child: const BuyPage()),
      locale: locale,
    );
    // BuyPage constructs BuyConverterCubit(..)..onFiatChanged('300').
    await tester.pump();
    await tester.pump(_afterDebounce);
    await tester.pump();

    expect(
      _amountText(tester),
      '300',
      reason: 'Precondition failed: default 300 did not land. ${_snapshot(tester)}',
    );
    expect(
      find.text(S.current.paymentInformationFailed),
      findsNothing,
      reason:
          'Precondition failed: support-contact error already visible on the '
          'default 300. ${_snapshot(tester)}',
    );
  }

  group('BuyPage amount change (customer reproduction)', () {
    testWidgets(
      'character-by-character replace of 300 with 100 does not show the support-contact error',
      (tester) async {
        await pumpLoadedBuyPage(tester);

        for (final value in ['30', '3', '', '1', '10', '100']) {
          await _enterAmount(tester, value);
        }

        _expectHealthyQuote(
          tester,
          typed: '100',
          reasonPrefix:
              'After deleting 300 digit-by-digit and typing 100, the screen must '
              'keep a valid quote. Intermediate amounts below the floor are '
              'AmountTooLow; 100 is a valid quote.',
        );
      },
    );

    testWidgets(
      'replacing 300 with 100 in one step does not show the support-contact error',
      (tester) async {
        await pumpLoadedBuyPage(tester);

        await _enterAmount(tester, '');
        await _enterAmount(tester, '100');

        _expectHealthyQuote(
          tester,
          typed: '100',
          reasonPrefix:
              'After clearing the default 300 and typing 100 in one step, the '
              'screen must keep a valid quote.',
        );
      },
    );

    testWidgets(
      'clearing the field asks for no quote and leaves nothing to confirm',
      (tester) async {
        await pumpLoadedBuyPage(tester);

        await _enterAmount(tester, '');

        expect(find.byType(BuyConfirmButton), findsNothing, reason: _snapshot(tester));
        expect(
          tester.element(find.byType(BuyView)).read<BuyPaymentInfoCubit>().state,
          isA<BuyPaymentInfoInitial>(),
          reason: _snapshot(tester),
        );
        verifyNever(() => paymentInfoService.getPaymentInfo(0, currency: any(named: 'currency')));
      },
    );
  });

  group('BuyPage grouped amounts: typing and paste agree, the field keeps the text', () {
    // Pasting is one enterText of the whole text; typing is one enterText per
    // character with the debounce running out in between, as a user pausing.
    const cases = <String, double>{
      '1.000': 1000,
      '1,000': 1000,
      "1'000": 1000,
      '1.000.000': 1000000,
      '1.000,50': 1000.5,
      '1,000.50': 1000.5,
    };

    for (final entry in cases.entries) {
      testWidgets('pasting ${entry.key} quotes ${entry.value} and keeps the text as typed', (
        tester,
      ) async {
        await pumpLoadedBuyPage(tester);

        await _enterAmount(tester, entry.key);

        _expectHealthyQuote(
          tester,
          typed: entry.key,
          reasonPrefix: 'Pasting ${entry.key}.',
        );
        expect(_resultText(tester), '${_sharesFor(entry.value)}', reason: _snapshot(tester));
      });

      testWidgets('typing ${entry.key} character by character ends at the same quote', (
        tester,
      ) async {
        await pumpLoadedBuyPage(tester);
        await _enterAmount(tester, '');

        final text = entry.key;
        for (var i = 1; i <= text.length; i++) {
          final prefix = text.substring(0, i);
          await _enterAmount(tester, prefix);
          expect(
            _amountText(tester),
            prefix,
            reason: 'The field must show "$prefix" as typed. ${_snapshot(tester)}',
          );
          final read = tryParseFiatAmount(prefix);
          if (read == null) {
            // A group still being completed (`1'0`, `1.000.0`) is not read
            // yet: no quote, the notice instead of a guessed amount.
            _expectUnreadableNotice(tester, reasonPrefix: 'Typing "$prefix".');
          } else {
            // The shares field shows what was understood at every step, so
            // a jump from 1 to 1000 is visible the moment it happens.
            expect(
              _resultText(tester),
              '${_sharesFor(read)}',
              reason: 'Typing "$prefix" reads $read. ${_snapshot(tester)}',
            );
          }
        }

        _expectHealthyQuote(tester, typed: text, reasonPrefix: 'Typing $text.');
      });
    }

    for (final locale in _locales) {
      testWidgets('$locale: 1.000 and 1,000 both quote one thousand', (tester) async {
        Intl.defaultLocale = locale.toString();
        await pumpLoadedBuyPage(tester, locale: locale);

        for (final text in ['1.000', '1,000']) {
          await _enterAmount(tester, text);
          _expectHealthyQuote(tester, typed: text, reasonPrefix: '$locale, $text.');
          expect(_resultText(tester), '${_sharesFor(1000)}', reason: _snapshot(tester));
        }

        await _enterAmount(tester, '1.000,000');
        _expectUnreadableNotice(tester, reasonPrefix: '$locale, 1.000,000.');
      });
    }
  });

  group('BuyPage unreadable input', () {
    for (final text in ['1.000,000', '1.000.50']) {
      testWidgets('pasting $text keeps the text, shows the notice and leaves nothing to confirm', (
        tester,
      ) async {
        await pumpLoadedBuyPage(tester);

        await _enterAmount(tester, text);

        expect(_amountText(tester), text, reason: _snapshot(tester));
        _expectUnreadableNotice(tester, reasonPrefix: 'Pasting $text.');
      });
    }

    testWidgets('correcting an unreadable amount removes the notice and quotes the new amount', (
      tester,
    ) async {
      await pumpLoadedBuyPage(tester);

      await _enterAmount(tester, '1.000,000');
      _expectUnreadableNotice(tester, reasonPrefix: 'Pasting 1.000,000.');

      await _enterAmount(tester, '1.000,00');

      expect(find.text(S.current.invalidAmountFormatTitle), findsNothing, reason: _snapshot(tester));
      _expectHealthyQuote(tester, typed: '1.000,00', reasonPrefix: 'After correcting to 1.000,00.');
    });

    testWidgets(
      'a failed shares-to-fiat conversion drops the leftover quote so it cannot be confirmed',
      (tester) async {
        await pumpLoadedBuyPage(tester);

        expect(
          find.byType(BuyConfirmButton),
          findsOneWidget,
          reason: 'Default 300 must already show the binding-buy button. ${_snapshot(tester)}',
        );

        when(() => brokerbotService.getBuyPrice(any(), any())).thenAnswer(
          (_) async => throw Exception('BuyPrice request failed: conversion failed'),
        );

        await tester.enterText(find.byType(TextField).last, '10');
        await tester.pump(_afterDebounce);
        await tester.pump();

        expect(
          find.byType(BuyConfirmButton),
          findsNothing,
          reason:
              'After getBuyPrice fails the leftover 300 quote must not stay '
              'confirmable. ${_snapshot(tester)}',
        );
        expect(
          tester.element(find.byType(BuyView)).read<BuyPaymentInfoCubit>().state,
          isNot(isA<BuyPaymentInfoSuccess>()),
          reason: 'The landed quote must be dropped. ${_snapshot(tester)}',
        );
        verifyNever(
          () => paymentInfoService.getPaymentInfo(0, currency: any(named: 'currency')),
        );
      },
    );
  });

  group('BuyPage stale quotes', () {
    testWidgets('a keystroke removes the landed quote at once, before the debounce runs out', (
      tester,
    ) async {
      await pumpLoadedBuyPage(tester);
      expect(find.byType(BuyConfirmButton), findsOneWidget, reason: _snapshot(tester));

      await tester.enterText(_amountField, '3000');
      await tester.pump();

      expect(
        find.byType(BuyConfirmButton),
        findsNothing,
        reason:
            'The 300 quote no longer belongs to the field and must not be '
            'confirmable while the 3000 conversion is still debounced. '
            '${_snapshot(tester)}',
      );

      await tester.pump(_afterDebounce);
      await tester.pump();
      _expectHealthyQuote(tester, typed: '3000', reasonPrefix: 'After typing 3000.');
    });

    testWidgets('a keystroke in the shares field removes the landed quote before the debounce', (
      tester,
    ) async {
      await pumpLoadedBuyPage(tester);
      expect(find.byType(BuyConfirmButton), findsOneWidget, reason: _snapshot(tester));

      await tester.enterText(find.byType(TextField).last, '500');
      await tester.pump();

      expect(
        find.byType(BuyConfirmButton),
        findsNothing,
        reason:
            'The 300 quote no longer belongs to 500 shares and must not be '
            'confirmable while the conversion is still debounced. '
            '${_snapshot(tester)}',
      );
      expect(
        tester.element(find.byType(BuyView)).read<BuyPaymentInfoCubit>().state,
        isA<BuyPaymentInfoInitial>(),
        reason: _snapshot(tester),
      );
    });

    testWidgets(
      'a quote that lands between the next keystroke and its debounce is never shown',
      (tester) async {
        await pumpLoadedBuyPage(tester);

        final slowQuote = Completer<BuyPaymentInfo>();
        final slowAmount = _payableFor(1000);
        when(
          () => paymentInfoService.getPaymentInfo(slowAmount, currency: any(named: 'currency')),
        ).thenAnswer((_) => slowQuote.future);

        // The 1000 conversion lands and its quote is requested.
        await _enterAmount(tester, '1000');
        verify(
          () => paymentInfoService.getPaymentInfo(slowAmount, currency: any(named: 'currency')),
        ).called(1);

        // 2000 is typed; its conversion has not started yet.
        await tester.enterText(_amountField, '2000');
        await tester.pump();

        slowQuote.complete(_quote(amount: slowAmount, currency: Currency.chf, isValid: true));
        await tester.pump();
        await tester.pump();

        expect(
          tester.element(find.byType(BuyView)).read<BuyPaymentInfoCubit>().state,
          isNot(isA<BuyPaymentInfoSuccess>()),
          reason: 'The 1000 quote belongs to an earlier amount. ${_snapshot(tester)}',
        );
        expect(find.byType(BuyConfirmButton), findsNothing, reason: _snapshot(tester));

        await tester.pump(_afterDebounce);
        await tester.pump();
        _expectHealthyQuote(tester, typed: '2000', reasonPrefix: 'After the 2000 debounce.');
      },
    );

    testWidgets('a quote still in flight when the amount changes is never shown', (tester) async {
      await pumpLoadedBuyPage(tester);

      final slowQuote = Completer<BuyPaymentInfo>();
      final slowAmount = _payableFor(1000);
      when(() => paymentInfoService.getPaymentInfo(slowAmount, currency: any(named: 'currency')))
          .thenAnswer((_) => slowQuote.future);

      await _enterAmount(tester, '1000');
      expect(
        tester.element(find.byType(BuyView)).read<BuyPaymentInfoCubit>().state,
        isNot(isA<BuyPaymentInfoSuccess>()),
        reason: 'The 1000 quote is still in flight. ${_snapshot(tester)}',
      );

      await _enterAmount(tester, '2000');
      _expectHealthyQuote(tester, typed: '2000', reasonPrefix: 'After typing 2000.');

      slowQuote.complete(
        _quote(amount: slowAmount, currency: Currency.chf, isValid: true),
      );
      await tester.pump();
      await tester.pump();

      _expectHealthyQuote(
        tester,
        typed: '2000',
        reasonPrefix: 'The late answer for 1000 must not replace the 2000 quote.',
      );
    });

    testWidgets('a conversion answered out of order never decides the quote', (tester) async {
      await pumpLoadedBuyPage(tester);

      final slowShares = Completer<BrokerbotBuySharesDto>();
      when(() => brokerbotService.getBuyShares('1000', any())).thenAnswer((_) => slowShares.future);

      await _enterAmount(tester, '1000');
      await _enterAmount(tester, '2000');
      _expectHealthyQuote(tester, typed: '2000', reasonPrefix: 'After typing 2000.');

      slowShares.complete(
        BrokerbotBuySharesDto(
          shares: _sharesFor(1000),
          pricePerShare: _pricePerShare,
          availableShares: 100000,
        ),
      );
      await tester.pump(_afterDebounce);
      await tester.pump();

      _expectHealthyQuote(
        tester,
        typed: '2000',
        reasonPrefix: 'The late conversion of 1000 must not replace the 2000 quote.',
      );
      expect(_resultText(tester), '${_sharesFor(2000)}', reason: _snapshot(tester));
      verifyNever(
        () => paymentInfoService.getPaymentInfo(_payableFor(1000), currency: any(named: 'currency')),
      );
    });

    testWidgets(
      'buying after replacing 300 with 100 confirms the 100 quote, not the leftover 300',
      (tester) async {
        await pumpLoadedBuyPage(tester);

        _expectHealthyQuote(
          tester,
          typed: '300',
          reasonPrefix: 'Default 300 must be a valid quote before the amount change.',
        );

        await _enterAmount(tester, '');
        await _enterAmount(tester, '100');

        _expectHealthyQuote(
          tester,
          typed: '100',
          reasonPrefix: 'After replacing 300 with 100 the screen must keep a valid quote.',
        );

        await _tapConfirmAndVerifyQuote(
          tester,
          paymentInfoService,
          typed: '100',
          currency: Currency.chf,
          leftoverQuoteIds: [_quoteId(_payableFor(300), Currency.chf)],
          reasonPrefix:
              'A buy after changing 300 to 100 must confirm the 100 quote, '
              'never the leftover default 300.',
        );
      },
    );

    testWidgets(
      'buying after CHF to EUR then replacing 300 with 100 confirms the 100 EUR quote, '
      'not a leftover 300',
      (tester) async {
        await pumpLoadedBuyPage(tester);

        await _selectBuyCurrency(tester, Currency.eur);

        _expectHealthyQuote(
          tester,
          typed: '300',
          expectedCurrency: Currency.eur,
          reasonPrefix: 'After switching to EUR at 300 the quote must stay valid.',
        );

        await _enterAmount(tester, '');
        await _enterAmount(tester, '100');

        _expectHealthyQuote(
          tester,
          typed: '100',
          expectedCurrency: Currency.eur,
          reasonPrefix:
              'After switching to EUR and replacing 300 with 100 the quote '
              'must stay valid.',
        );

        await _tapConfirmAndVerifyQuote(
          tester,
          paymentInfoService,
          typed: '100',
          currency: Currency.eur,
          leftoverQuoteIds: [
            _quoteId(_payableFor(300), Currency.chf),
            _quoteId(_payableFor(300), Currency.eur),
          ],
          reasonPrefix:
              'A buy after CHF to EUR and 300 to 100 must confirm the 100 EUR '
              'quote, never a leftover 300 CHF or 300 EUR quote.',
        );
      },
    );
  });
}

/// Shares the stubbed brokerbot returns for [fiat] (at least one).
int _sharesFor(double fiat) => fiat < _pricePerShare ? 1 : fiat ~/ _pricePerShare;

/// The Rappen-exact payable the page quotes for a typed [fiat]: shares times
/// the price in Rappen, as [BuyConverterCubit] computes it.
double _payableFor(double fiat) {
  final priceMinor = (_pricePerShare * 100).round();
  return chargedFiatAmount((_sharesFor(fiat) * priceMinor / 100).toStringAsFixed(2));
}

void _stubProductionLikeQuotes(
  MockDfxBrokerbotService brokerbot,
  MockRealUnitBuyPaymentInfoService paymentInfo,
) {
  // The real DfxBrokerbotService reads the text with tryParseFiatAmount and
  // rejects what it cannot read or what is not positive.
  when(() => brokerbot.getBuyShares(any(), any())).thenAnswer((invocation) async {
    final raw = invocation.positionalArguments[0] as String;
    final parsed = tryParseFiatAmount(raw);
    if (parsed == null || parsed <= 0) {
      throw Exception('Shares request failed: amountInput is not valid');
    }
    return BrokerbotBuySharesDto(
      shares: _sharesFor(parsed),
      pricePerShare: _pricePerShare,
      availableShares: 100000,
    );
  });

  when(() => brokerbot.getBuyPrice(any(), any())).thenAnswer((invocation) async {
    final raw = invocation.positionalArguments[0] as String;
    final shares = int.tryParse(raw);
    if (shares == null || shares <= 0) {
      throw Exception('BuyPrice request failed: sharesInput is not valid');
    }
    return BrokerbotBuyPriceDto(
      totalCost: shares * _pricePerShare,
      pricePerShare: _pricePerShare,
      availableShares: 100000,
    );
  });

  when(
    () => paymentInfo.getPaymentInfo(any(), currency: any(named: 'currency')),
  ).thenAnswer((invocation) async {
    final amount = (invocation.positionalArguments[0] as num).toDouble();
    final currency = invocation.namedArguments[#currency] as Currency? ?? Currency.chf;
    if (amount >= _minVolume) {
      return _quote(amount: amount, currency: currency, isValid: true);
    }
    return _quote(
      amount: amount,
      currency: currency,
      isValid: false,
      error: 'AmountTooLow',
      minVolume: _minVolume,
    );
  });
}

BuyPaymentInfo _quote({
  required double amount,
  required Currency currency,
  required bool isValid,
  String? error,
  double? minVolume,
}) {
  return BuyPaymentInfo(
    id: _quoteId(amount, currency),
    iban: 'CH56 0483 5012 3456 78',
    bic: 'CRESCHZZ80A',
    name: 'DFX AG',
    street: 'Bahnhofstrasse',
    number: '1',
    zip: '8000',
    city: 'Zurich',
    country: 'CH',
    currency: currency,
    amount: amount,
    isValid: isValid,
    error: error,
    minVolume: minVolume,
  );
}

/// Distinct per (amount, currency) so a leftover quote cannot masquerade as
/// the current one when [RealUnitBuyPaymentInfoService.confirmPayment] is
/// verified by id.
int _quoteId(double amount, Currency currency) {
  final rappen = (amount * 100).round();
  return switch (currency) {
    Currency.chf => rappen,
    Currency.eur => 1000000000 + rappen,
  };
}

Finder get _amountField => find.byType(TextField).first;

String _amountText(WidgetTester tester) =>
    tester.widget<TextField>(_amountField).controller!.text;

String _resultText(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField).last).controller!.text;

Future<void> _enterAmount(WidgetTester tester, String value) async {
  await tester.enterText(_amountField, value);
  await tester.pump(_afterDebounce);
  await tester.pump();
}

Future<void> _selectBuyCurrency(WidgetTester tester, Currency currency) async {
  await tester.tap(find.byKey(const Key('buy-currency-picker')));
  await tester.pumpAndSettle();

  await tester.tap(
    find.byWidgetPredicate(
      (widget) => widget is PopupMenuItem<Currency> && widget.value == currency,
    ),
  );
  await tester.pumpAndSettle();
}

/// Taps the binding-buy CTA and asserts the confirm call carries the current
/// quote, not a leftover one. Confirm is stubbed to throw so the page does
/// not try to `pushNamed` (this file hosts [BuyPage] via [pumpApp], not a
/// GoRouter). The call itself is what the production path charges.
Future<void> _tapConfirmAndVerifyQuote(
  WidgetTester tester,
  MockRealUnitBuyPaymentInfoService paymentInfo, {
  required String typed,
  required Currency currency,
  required List<int> leftoverQuoteIds,
  required String reasonPrefix,
}) async {
  final snapshot = _snapshot(tester);
  final amount = _payableFor(tryParseFiatAmount(typed)!);
  final currentId = _quoteId(amount, currency);

  final confirm = tester.widget<BuyConfirmButton>(find.byType(BuyConfirmButton));
  expect(confirm.buyPaymentInfo.amount, amount, reason: '$reasonPrefix $snapshot');
  expect(confirm.buyPaymentInfo.currency, currency, reason: '$reasonPrefix $snapshot');
  expect(confirm.buyPaymentInfo.id, currentId, reason: '$reasonPrefix $snapshot');

  when(() => paymentInfo.confirmPayment(any())).thenAnswer(
    (_) async => throw Exception('confirm outcome is not under test'),
  );

  await tester.tap(find.text(S.current.buyPaymentConfirm));
  await tester.pump();
  await tester.pump();

  final confirmedIds = verify(() => paymentInfo.confirmPayment(captureAny())).captured.cast<int>();
  expect(
    confirmedIds,
    [currentId],
    reason:
        '$reasonPrefix Confirm must be called with the current quote id '
        '$currentId ($amount ${currency.code}), not a leftover quote. '
        'Got $confirmedIds. ${_snapshot(tester)}',
  );
  for (final leftoverId in leftoverQuoteIds) {
    expect(confirmedIds, isNot(contains(leftoverId)), reason: '$reasonPrefix ${_snapshot(tester)}');
  }
}

void _expectUnreadableNotice(WidgetTester tester, {required String reasonPrefix}) {
  final snapshot = _snapshot(tester);
  expect(
    find.text(S.current.invalidAmountFormatTitle),
    findsOneWidget,
    reason: '$reasonPrefix The unreadable-amount notice is missing. $snapshot',
  );
  expect(
    find.text(S.current.invalidAmountFormatDescription),
    findsOneWidget,
    reason: '$reasonPrefix The accepted form is not named. $snapshot',
  );
  expect(
    find.byType(BuyConfirmButton),
    findsNothing,
    reason: '$reasonPrefix An unreadable amount must leave nothing to confirm. $snapshot',
  );
  expect(
    find.text(S.current.paymentInformationFailed),
    findsNothing,
    reason: '$reasonPrefix The support-contact error must not appear. $snapshot',
  );
  expect(_resultText(tester), '', reason: '$reasonPrefix No share count may stay. $snapshot');
}

void _expectHealthyQuote(
  WidgetTester tester, {
  required String typed,
  required String reasonPrefix,
  Currency expectedCurrency = Currency.chf,
}) {
  final snapshot = _snapshot(tester);
  final expectedAmount = _payableFor(tryParseFiatAmount(typed)!);

  expect(
    find.text(S.current.paymentInformationFailed),
    findsNothing,
    reason: '$reasonPrefix Support title is visible. $snapshot',
  );
  expect(
    find.text(S.current.invalidAmountFormatTitle),
    findsNothing,
    reason: '$reasonPrefix The unreadable-amount notice is visible. $snapshot',
  );
  expect(
    find.byType(CupertinoActivityIndicator),
    findsNothing,
    reason: '$reasonPrefix Payment info is still spinning. $snapshot',
  );
  expect(
    _amountText(tester),
    typed,
    reason: '$reasonPrefix The field must keep "$typed" as typed. $snapshot',
  );

  final paymentState = tester.element(find.byType(BuyView)).read<BuyPaymentInfoCubit>().state;
  expect(
    paymentState,
    isA<BuyPaymentInfoSuccess>(),
    reason: '$reasonPrefix Payment info is not a landed quote. $snapshot',
  );
  final success = paymentState as BuyPaymentInfoSuccess;
  expect(
    success.buyPaymentInfo.amount,
    expectedAmount,
    reason: '$reasonPrefix Quote amount is not $expectedAmount. $snapshot',
  );
  expect(
    success.buyPaymentInfo.currency,
    expectedCurrency,
    reason: '$reasonPrefix Quote currency is not ${expectedCurrency.code}. $snapshot',
  );
  expect(
    find.byType(BuyConfirmButton),
    findsOneWidget,
    reason: '$reasonPrefix Binding-buy button is missing. $snapshot',
  );
  final filled = tester.widget<AppFilledButton>(
    find.descendant(
      of: find.byType(BuyConfirmButton),
      matching: find.byType(AppFilledButton),
    ),
  );
  expect(
    filled.onPressed,
    isNotNull,
    reason: '$reasonPrefix Binding-buy button is not pressable. $snapshot',
  );
}

String _snapshot(WidgetTester tester) {
  final viewContext = tester.element(find.byType(BuyView));
  final paymentState = viewContext.read<BuyPaymentInfoCubit>().state;
  final converterState = viewContext.read<BuyConverterCubit>().state;
  final supportVisible = find.text(S.current.paymentInformationFailed).evaluate().isNotEmpty;
  final spinnerVisible = find.byType(CupertinoActivityIndicator).evaluate().isNotEmpty;
  final actionRequired = find.byType(PaymentActionRequired).evaluate().isNotEmpty;
  return 'amountField="${_amountText(tester)}" resultField="${_resultText(tester)}" '
      'converter(fiat=${converterState.fiatText}, shares=${converterState.sharesText}, '
      'payable=${converterState.payableText}, loading=${converterState.loading}, '
      'currency=${converterState.currency.code}) '
      'paymentInfo=${_describePayment(paymentState)} '
      'supportText=$supportVisible spinner=$spinnerVisible '
      'PaymentActionRequired=$actionRequired';
}

String _describePayment(BuyPaymentInfoState state) {
  if (state is BuyPaymentInfoSuccess) {
    return 'Success(id=${state.buyPaymentInfo.id}, '
        'amount=${state.buyPaymentInfo.amount}, '
        'currency=${state.buyPaymentInfo.currency.code}, '
        'isValid=${state.buyPaymentInfo.isValid})';
  }
  if (state is BuyPaymentInfoMinAmountNotMetFailure) {
    return 'MinAmountNotMet(minAmount=${state.minAmount})';
  }
  if (state is BuyPaymentInfoFailure) {
    return 'Failure(${state.error})';
  }
  if (state is BuyPaymentInfoLoading) return 'Loading';
  if (state is BuyPaymentInfoInitial) return 'Initial';
  return state.runtimeType.toString();
}
