import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/models/dfx_transaction.dart';
import 'package:realunit_wallet/models/transaction.dart';
import 'package:realunit_wallet/packages/service/dfx/models/history/dto/pay_quote_dto.dart';
import 'package:realunit_wallet/packages/utils/default_assets.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/screens/transaction_history/cubits/receipt/transaction_history_receipt_cubit.dart';
import 'package:realunit_wallet/screens/transaction_history/transaction_detail_page.dart';
import 'package:realunit_wallet/styles/currency.dart';
import 'package:realunit_wallet/styles/language.dart';
import 'package:realunit_wallet/widgets/buttons/app_filled_button.dart';

import '../../../helper/helper.dart';

class _MockTransactionHistoryReceiptCubit extends MockCubit<TransactionHistoryReceiptState>
    implements TransactionHistoryReceiptCubit {}

void main() {
  // The timestamp is formatted in the runner's local zone, same as the other
  // transaction-history goldens. This test does not commit a PNG; the
  // regenerate workflow does.

  late MockSettingsBloc settingsBloc;
  late _MockTransactionHistoryReceiptCubit receiptCubit;

  // A real sale reaches DFX as ZCHF (the proceeds of the share sale) and leaves it as the payout
  // after the DFX fee.
  final sale = DfxTransaction(
    dfxId: 1,
    inputAmount: 2000,
    inputAsset: 'ZCHF',
    outputAmount: 1980.2,
    outputAsset: 'CHF',
    height: 0,
    txId: 'tx-sale-sheet',
    chainId: realUnitAsset.chainId,
    senderAddress: '0x1111111111111111111111111111111111111111',
    receiverAddress: '0x2222222222222222222222222222222222222222',
    amount: BigInt.from(20),
    asset: realUnitAsset,
    type: TransactionTypes.tokenTransfer,
    category: TransferCategory.sale,
    note: '',
    data: null,
    timestamp: DateTime.utc(2026, 8, 24, 10),
  );

  final purchase = DfxTransaction(
    dfxId: 2,
    inputAmount: 5000,
    inputAsset: 'CHF',
    outputAmount: 50,
    outputAsset: 'REALU',
    height: 0,
    txId: 'tx-purchase-detail',
    chainId: realUnitAsset.chainId,
    senderAddress: '0x2222222222222222222222222222222222222222',
    receiverAddress: '0x1111111111111111111111111111111111111111',
    amount: BigInt.from(50),
    asset: realUnitAsset,
    type: TransactionTypes.tokenTransfer,
    category: TransferCategory.purchase,
    note: '',
    data: null,
    timestamp: DateTime.utc(2026, 5, 20, 10),
  );

  final received = Transaction(
    height: 0,
    txId: 'tx-received-detail',
    chainId: realUnitAsset.chainId,
    senderAddress: '0x2222222222222222222222222222222222222222',
    receiverAddress: '0x1111111111111111111111111111111111111111',
    amount: BigInt.from(10),
    asset: realUnitAsset,
    type: TransactionTypes.tokenTransfer,
    category: TransferCategory.transferIn,
    note: null,
    data: null,
    timestamp: DateTime.utc(2026, 5, 19, 12),
  );

  // A payment: 3 whole shares sold by the DFX pay relay for a bill. On-chain it is a sale to the
  // Brokerbot; the API marks it as a payment, which has a sale receipt and a payment receipt.
  final paymentQuote = const PayQuoteDto(
    merchantName: 'Café Zürich',
    billChf: 2,
    shares: 3,
    proceedsChf: 3.6,
    feeChf: 0.05,
    feeRealu: 0.05 / 1.2,
  ).encode();

  final payment = Transaction(
    height: 0,
    txId: 'tx-payment-detail',
    chainId: realUnitAsset.chainId,
    senderAddress: '0x1111111111111111111111111111111111111111',
    receiverAddress: '0x3333333333333333333333333333333333333333',
    amount: BigInt.from(3),
    asset: realUnitAsset,
    type: TransactionTypes.tokenTransfer,
    category: TransferCategory.payment,
    note: '',
    data: paymentQuote,
    timestamp: DateTime.utc(2026, 5, 14, 11, 5),
  );

  final paymentWithoutQuote = Transaction(
    height: 0,
    txId: 'tx-payment-no-quote',
    chainId: realUnitAsset.chainId,
    senderAddress: '0x1111111111111111111111111111111111111111',
    receiverAddress: '0x3333333333333333333333333333333333333333',
    amount: BigInt.from(3),
    asset: realUnitAsset,
    type: TransactionTypes.tokenTransfer,
    category: TransferCategory.payment,
    note: '',
    data: null,
    timestamp: DateTime.utc(2026, 5, 14, 11, 5),
  );

  final paymentNoMerchant = Transaction(
    height: 0,
    txId: 'tx-payment-no-merchant',
    chainId: realUnitAsset.chainId,
    senderAddress: '0x1111111111111111111111111111111111111111',
    receiverAddress: '0x3333333333333333333333333333333333333333',
    amount: BigInt.from(3),
    asset: realUnitAsset,
    type: TransactionTypes.tokenTransfer,
    category: TransferCategory.payment,
    note: '',
    data: const PayQuoteDto(
      merchantName: null,
      billChf: 2,
      shares: 3,
      proceedsChf: 3.6,
      feeChf: 0.05,
      feeRealu: 0.05 / 1.2,
    ).encode(),
    timestamp: DateTime.utc(2026, 5, 14, 11, 5),
  );

  final paymentNoFee = Transaction(
    height: 0,
    txId: 'tx-payment-no-fee',
    chainId: realUnitAsset.chainId,
    senderAddress: '0x1111111111111111111111111111111111111111',
    receiverAddress: '0x3333333333333333333333333333333333333333',
    amount: BigInt.from(3),
    asset: realUnitAsset,
    type: TransactionTypes.tokenTransfer,
    category: TransferCategory.payment,
    note: '',
    data: const PayQuoteDto(
      merchantName: 'Café Zürich',
      billChf: 2,
      shares: 3,
      proceedsChf: 3.6,
      feeChf: null,
      feeRealu: null,
    ).encode(),
    timestamp: DateTime.utc(2026, 5, 14, 11, 5),
  );

  // The euro figures of the confirmation at a rate of 1.07 EUR per CHF.
  final paymentEur = Transaction(
    height: 0,
    txId: 'tx-payment-eur',
    chainId: realUnitAsset.chainId,
    senderAddress: '0x1111111111111111111111111111111111111111',
    receiverAddress: '0x3333333333333333333333333333333333333333',
    amount: BigInt.from(3),
    asset: realUnitAsset,
    type: TransactionTypes.tokenTransfer,
    category: TransferCategory.payment,
    note: '',
    data: const PayQuoteDto(
      merchantName: 'Café Zürich',
      billChf: 2,
      shares: 3,
      proceedsChf: 3.6,
      feeChf: 0.05,
      feeRealu: 0.05 / 1.2,
      billEur: 2.14,
      feeEur: 0.0535,
      roundingEur: 1.6585,
      totalEur: 3.852,
    ).encode(),
    timestamp: DateTime.utc(2026, 5, 14, 11, 5),
  );

  final paymentWithoutHash = Transaction(
    height: 0,
    txId: '',
    chainId: realUnitAsset.chainId,
    senderAddress: '0x1111111111111111111111111111111111111111',
    receiverAddress: '0x3333333333333333333333333333333333333333',
    amount: BigInt.from(3),
    asset: realUnitAsset,
    type: TransactionTypes.tokenTransfer,
    category: TransferCategory.payment,
    note: '',
    data: paymentQuote,
    timestamp: DateTime.utc(2026, 5, 14, 11, 5),
  );

  final sent = Transaction(
    height: 0,
    txId: 'tx-sent-detail',
    chainId: realUnitAsset.chainId,
    senderAddress: '0x1111111111111111111111111111111111111111',
    receiverAddress: '0x2222222222222222222222222222222222222222',
    amount: BigInt.from(10),
    asset: realUnitAsset,
    type: TransactionTypes.tokenTransfer,
    category: TransferCategory.transferOut,
    note: '',
    data: null,
    timestamp: DateTime.utc(2026, 5, 18, 14),
  );

  final sentWithoutHash = Transaction(
    height: 0,
    txId: '',
    chainId: realUnitAsset.chainId,
    senderAddress: '0x1111111111111111111111111111111111111111',
    receiverAddress: '0x2222222222222222222222222222222222222222',
    amount: BigInt.from(10),
    asset: realUnitAsset,
    type: TransactionTypes.tokenTransfer,
    category: TransferCategory.transferOut,
    note: '',
    data: null,
    timestamp: DateTime.utc(2026, 5, 18, 14),
  );

  final referral = Transaction(
    height: 0,
    txId: 'tx-referral-detail',
    chainId: realUnitAsset.chainId,
    senderAddress: kReferralPayoutSenderAddress,
    receiverAddress: '0x1111111111111111111111111111111111111111',
    amount: BigInt.from(20),
    asset: realUnitAsset,
    type: TransactionTypes.referralPayout,
    note: '',
    data: '246.50',
    timestamp: DateTime.utc(2026, 5, 20, 10),
  );

  setUpAll(() {
    registerFallbackValue(Currency.chf);
    registerFallbackValue(Language.en);
  });

  setUp(() {
    settingsBloc = MockSettingsBloc();
    when(
      () => settingsBloc.state,
    ).thenReturn(const SettingsState(language: Language.de));

    receiptCubit = _MockTransactionHistoryReceiptCubit();
    when(
      () => receiptCubit.state,
    ).thenReturn(const TransactionHistoryReceiptInitial());
    when(
      () => receiptCubit.generateReceipt(
        any(),
        currency: any(named: 'currency'),
        language: any(named: 'language'),
      ),
    ).thenAnswer((_) async {});
    when(
      () => receiptCubit.generateExchangeReceipt(any()),
    ).thenAnswer((_) async {});
  });

  group('$TransactionDetailView', () {
    goldenTest(
      'sale detail page with two receipt buttons',
      fileName: 'transaction_detail_sale',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Verkauf'), findsOneWidget);
        expect(find.text('Belege'), findsOneWidget);
        expect(find.text('RealUnit-Verkauf'), findsOneWidget);
        expect(find.text('Auszahlung (DFX AG)'), findsOneWidget);
        expect(find.text('Verkaufserlös in ZCHF'), findsOneWidget);
        expect(find.text('2000.00'), findsOneWidget);
        expect(find.text('Auszahlung in CHF'), findsOneWidget);
        expect(find.text('1980.20'), findsOneWidget);
        expect(find.textContaining('Betrag in'), findsNothing);
        expect(find.text('tx-sale-sheet'), findsNothing);
        expect(find.text('Absender'), findsNothing);
        expect(find.text('Empfänger'), findsNothing);
      },
      builder: () => wrapForGolden(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TransactionHistoryReceiptCubit>.value(
              value: receiptCubit,
            ),
          ],
          child: TransactionDetailView(
            args: TransactionDetailArgs(
              transaction: sale,
              walletAddress: '0x1111111111111111111111111111111111111111',
            ),
          ),
        ),
      ),
    );

    // This test does not commit a PNG; the regenerate workflow writes it.
    goldenTest(
      'purchase detail page',
      fileName: 'transaction_detail_purchase',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Kauf'), findsOneWidget);
        expect(find.text('+ 50 REALU'), findsOneWidget);
        expect(find.text('Belege'), findsOneWidget);
        expect(find.text('Beleg'), findsOneWidget);
        expect(find.text('Betrag in CHF'), findsOneWidget);
        expect(find.text('5000.00'), findsOneWidget);
        expect(find.text('RealUnit-Verkauf'), findsNothing);
        expect(find.text('Auszahlung (DFX AG)'), findsNothing);
        expect(
          find.text('0x1111111111111111111111111111111111111111'),
          findsNothing,
        );
        expect(find.text('tx-purchase-detail'), findsNothing);
        expect(
          find.text('Beleg konnte nicht erstellt werden.'),
          findsNothing,
        );
      },
      builder: () => wrapForGolden(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TransactionHistoryReceiptCubit>.value(
              value: receiptCubit,
            ),
          ],
          child: TransactionDetailView(
            args: TransactionDetailArgs(
              transaction: purchase,
              walletAddress: '0x1111111111111111111111111111111111111111',
            ),
          ),
        ),
      ),
    );

    // This test does not commit a PNG; the regenerate workflow writes it.
    goldenTest(
      'received transfer detail page',
      fileName: 'transaction_detail_received',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Empfangen'), findsOneWidget);
        expect(find.text('+ 10 REALU'), findsOneWidget);
        expect(find.text('Belege'), findsOneWidget);
        expect(find.text('Beleg'), findsOneWidget);
        expect(find.text('Betrag in CHF'), findsNothing);
        expect(find.text('RealUnit-Verkauf'), findsNothing);
        expect(
          find.text('0x1111111111111111111111111111111111111111'),
          findsNothing,
        );
        expect(find.text('tx-received-detail'), findsNothing);
      },
      builder: () => wrapForGolden(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TransactionHistoryReceiptCubit>.value(
              value: receiptCubit,
            ),
          ],
          child: TransactionDetailView(
            args: TransactionDetailArgs(
              transaction: received,
              walletAddress: '0x1111111111111111111111111111111111111111',
            ),
          ),
        ),
      ),
    );

    // This test does not commit a PNG; the regenerate workflow writes it.
    goldenTest(
      'sent transfer detail page',
      fileName: 'transaction_detail_sent',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Gesendet'), findsOneWidget);
        expect(find.text('- 10 REALU'), findsOneWidget);
        expect(find.text('Belege'), findsOneWidget);
        expect(find.text('Beleg'), findsOneWidget);
        expect(find.text('Betrag in CHF'), findsNothing);
        expect(find.text('RealUnit-Verkauf'), findsNothing);
        expect(
          find.text('0x1111111111111111111111111111111111111111'),
          findsNothing,
        );
        expect(find.text('tx-sent-detail'), findsNothing);
      },
      builder: () => wrapForGolden(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TransactionHistoryReceiptCubit>.value(
              value: receiptCubit,
            ),
          ],
          child: TransactionDetailView(
            args: TransactionDetailArgs(
              transaction: sent,
              walletAddress: '0x1111111111111111111111111111111111111111',
            ),
          ),
        ),
      ),
    );

    // This test does not commit a PNG; the regenerate workflow writes it.
    goldenTest(
      'payment detail page with the sale receipt and the payment receipt',
      fileName: 'transaction_detail_payment',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Verkauf und Zahlung'), findsOneWidget);
        expect(find.text('- 3 REALU'), findsOneWidget);
        expect(find.text('Belege'), findsOneWidget);
        expect(find.text('RealUnit-Verkauf'), findsOneWidget);
        expect(find.text('Zahlungsbeleg'), findsOneWidget);
        expect(find.text('Beleg'), findsNothing);
        expect(find.text('Auszahlung (DFX AG)'), findsNothing);
        expect(find.text('tx-payment-detail'), findsNothing);
        expect(find.text('Empfänger'), findsOneWidget);
        expect(find.text('Café Zürich'), findsOneWidget);
        expect(find.text('Sie verkaufen'), findsNothing);
        expect(find.text('3 REALU'), findsNothing);
        expect(find.text('Geforderter Betrag'), findsOneWidget);
        expect(find.text('1.66666667 REALU'), findsOneWidget);
        expect(find.text('2.00 CHF'), findsOneWidget);
        expect(find.text('Ethereum Transaction Fee'), findsOneWidget);
        expect(find.text('0.04166667 REALU'), findsOneWidget);
        expect(find.text('0.05 CHF'), findsOneWidget);
        expect(find.text('Aufrundung auf ganze REALU'), findsOneWidget);
        expect(find.text('1.29166667 REALU'), findsOneWidget);
        expect(find.text('1.55 CHF'), findsOneWidget);
        expect(find.text('Total'), findsOneWidget);
        expect(find.text('3.60 CHF'), findsOneWidget);
        expect(find.text('3.00 REALU'), findsOneWidget);
      },
      builder: () => wrapForGolden(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TransactionHistoryReceiptCubit>.value(
              value: receiptCubit,
            ),
          ],
          child: TransactionDetailView(
            args: TransactionDetailArgs(
              transaction: payment,
              walletAddress: '0x1111111111111111111111111111111111111111',
            ),
          ),
        ),
      ),
    );

    // A hashed payment the API synced without a quote still has both receipts.
    goldenTest(
      'payment detail page without a stored quote',
      fileName: 'transaction_detail_payment_no_quote',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Verkauf und Zahlung'), findsOneWidget);
        expect(find.text('- 3 REALU'), findsOneWidget);
        expect(find.text('Belege'), findsOneWidget);
        expect(find.text('RealUnit-Verkauf'), findsOneWidget);
        expect(find.text('Zahlungsbeleg'), findsOneWidget);
        expect(find.text('Beleg'), findsNothing);
        expect(find.text('Auszahlung (DFX AG)'), findsNothing);
        expect(find.text('tx-payment-no-quote'), findsNothing);
        expect(find.text('Empfänger'), findsNothing);
        expect(find.text('Café Zürich'), findsNothing);
        expect(find.text('Geforderter Betrag'), findsNothing);
        expect(find.text('Sie verkaufen'), findsNothing);
      },
      builder: () => wrapForGolden(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TransactionHistoryReceiptCubit>.value(
              value: receiptCubit,
            ),
          ],
          child: TransactionDetailView(
            args: TransactionDetailArgs(
              transaction: paymentWithoutQuote,
              walletAddress: '0x1111111111111111111111111111111111111111',
            ),
          ),
        ),
      ),
    );

    // This test does not commit a PNG; the regenerate workflow writes it.
    goldenTest(
      'payment detail page with a stored quote and no merchant name',
      fileName: 'transaction_detail_payment_no_merchant',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Verkauf und Zahlung'), findsOneWidget);
        expect(find.text('- 3 REALU'), findsOneWidget);
        expect(find.text('Belege'), findsOneWidget);
        expect(find.text('RealUnit-Verkauf'), findsOneWidget);
        expect(find.text('Zahlungsbeleg'), findsOneWidget);
        expect(find.text('Geforderter Betrag'), findsOneWidget);
        expect(find.text('1.66666667 REALU'), findsOneWidget);
        expect(find.text('2.00 CHF'), findsOneWidget);
        expect(find.text('Ethereum Transaction Fee'), findsOneWidget);
        expect(find.text('0.04166667 REALU'), findsOneWidget);
        expect(find.text('0.05 CHF'), findsOneWidget);
        expect(find.text('Aufrundung auf ganze REALU'), findsOneWidget);
        expect(find.text('1.29166667 REALU'), findsOneWidget);
        expect(find.text('1.55 CHF'), findsOneWidget);
        expect(find.text('Total'), findsOneWidget);
        expect(find.text('3.60 CHF'), findsOneWidget);
        expect(find.text('3.00 REALU'), findsOneWidget);
        expect(find.text('Beleg'), findsNothing);
        expect(find.text('Auszahlung (DFX AG)'), findsNothing);
        expect(find.text('tx-payment-no-merchant'), findsNothing);
        expect(find.text('Empfänger'), findsNothing);
        expect(find.text('Café Zürich'), findsNothing);
        expect(find.text('Sie verkaufen'), findsNothing);
      },
      builder: () => wrapForGolden(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TransactionHistoryReceiptCubit>.value(
              value: receiptCubit,
            ),
          ],
          child: TransactionDetailView(
            args: TransactionDetailArgs(
              transaction: paymentNoMerchant,
              walletAddress: '0x1111111111111111111111111111111111111111',
            ),
          ),
        ),
      ),
    );

    // This test does not commit a PNG; the regenerate workflow writes it.
    goldenTest(
      'payment detail page with a stored quote and no fee',
      fileName: 'transaction_detail_payment_no_fee',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Verkauf und Zahlung'), findsOneWidget);
        expect(find.text('- 3 REALU'), findsOneWidget);
        expect(find.text('Belege'), findsOneWidget);
        expect(find.text('RealUnit-Verkauf'), findsOneWidget);
        expect(find.text('Zahlungsbeleg'), findsOneWidget);
        expect(find.text('Empfänger'), findsOneWidget);
        expect(find.text('Café Zürich'), findsOneWidget);
        expect(find.text('Geforderter Betrag'), findsOneWidget);
        expect(find.text('1.66666667 REALU'), findsOneWidget);
        expect(find.text('2.00 CHF'), findsOneWidget);
        expect(find.text('Aufrundung auf ganze REALU'), findsOneWidget);
        expect(find.text('1.33333333 REALU'), findsOneWidget);
        expect(find.text('1.60 CHF'), findsOneWidget);
        expect(find.text('Total'), findsOneWidget);
        expect(find.text('3.60 CHF'), findsOneWidget);
        expect(find.text('3.00 REALU'), findsOneWidget);
        expect(find.text('Beleg'), findsNothing);
        expect(find.text('Auszahlung (DFX AG)'), findsNothing);
        expect(find.text('tx-payment-no-fee'), findsNothing);
        expect(find.text('Sie verkaufen'), findsNothing);
        expect(find.text('Ethereum Transaction Fee'), findsNothing);
        expect(find.text('0.05 CHF'), findsNothing);
        expect(find.text('0.04166667 REALU'), findsNothing);
        expect(find.text('1.55 CHF'), findsNothing);
        expect(find.text('1.29166667 REALU'), findsNothing);
      },
      builder: () => wrapForGolden(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TransactionHistoryReceiptCubit>.value(
              value: receiptCubit,
            ),
          ],
          child: TransactionDetailView(
            args: TransactionDetailArgs(
              transaction: paymentNoFee,
              walletAddress: '0x1111111111111111111111111111111111111111',
            ),
          ),
        ),
      ),
    );

    // With euro chosen, the euro figures the confirmation stored replace the francs; the bill
    // the till asked for stays in francs with its euro value below.
    goldenTest(
      'payment detail page with a stored quote in euro',
      fileName: 'transaction_detail_payment_eur',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Verkauf und Zahlung'), findsOneWidget);
        expect(find.text('- 3 REALU'), findsOneWidget);
        expect(find.text('Empfänger'), findsOneWidget);
        expect(find.text('Café Zürich'), findsOneWidget);
        expect(find.text('Geforderter Betrag'), findsOneWidget);
        expect(find.text('1.66666667 REALU'), findsOneWidget);
        expect(find.text('2.00 CHF'), findsOneWidget);
        expect(find.text('2.14 EUR'), findsOneWidget);
        expect(find.text('Ethereum Transaction Fee'), findsOneWidget);
        expect(find.text('0.04166667 REALU'), findsOneWidget);
        expect(find.text('0.05 EUR'), findsOneWidget);
        expect(find.text('Aufrundung auf ganze REALU'), findsOneWidget);
        expect(find.text('1.29166667 REALU'), findsOneWidget);
        expect(find.text('1.66 EUR'), findsOneWidget);
        expect(find.text('Total'), findsOneWidget);
        expect(find.text('3.00 REALU'), findsOneWidget);
        expect(find.text('3.85 EUR'), findsOneWidget);
        expect(find.text('0.05 CHF'), findsNothing);
        expect(find.text('1.55 CHF'), findsNothing);
        expect(find.text('3.60 CHF'), findsNothing);
        expect(find.text('RealUnit-Verkauf'), findsOneWidget);
        expect(find.text('Zahlungsbeleg'), findsOneWidget);
      },
      builder: () {
        when(() => settingsBloc.state).thenReturn(
          const SettingsState(language: Language.de, currency: Currency.eur),
        );
        return wrapForGolden(
          MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
              BlocProvider<TransactionHistoryReceiptCubit>.value(
                value: receiptCubit,
              ),
            ],
            child: TransactionDetailView(
              args: TransactionDetailArgs(
                transaction: paymentEur,
                walletAddress: '0x1111111111111111111111111111111111111111',
              ),
            ),
          ),
        );
      },
    );

    Future<void> expectHiddenQuote(
      WidgetTester tester, {
      required bool receipts,
      required bool backToMain,
    }) async {
      await tester.pumpAndSettle();
      expect(find.text('Verkauf und Zahlung'), findsOneWidget);
      expect(find.text('- ***.**'), findsOneWidget);
      expect(find.text('- 3 REALU'), findsNothing);
      expect(find.text('Empfänger'), findsOneWidget);
      expect(find.text('Café Zürich'), findsOneWidget);
      expect(find.text('Geforderter Betrag'), findsOneWidget);
      expect(find.text('Ethereum Transaction Fee'), findsOneWidget);
      expect(find.text('Aufrundung auf ganze REALU'), findsOneWidget);
      expect(find.text('Total'), findsOneWidget);
      expect(find.text('***.**'), findsNWidgets(8));
      expect(find.text('2.00 CHF'), findsNothing);
      expect(find.text('3.60 CHF'), findsNothing);
      expect(find.text('1.66666667 REALU'), findsNothing);
      expect(find.text('0.04166667 REALU'), findsNothing);
      expect(find.text('0.05 CHF'), findsNothing);
      expect(find.text('1.29166667 REALU'), findsNothing);
      expect(find.text('1.55 CHF'), findsNothing);
      expect(find.text('3.00 REALU'), findsNothing);
      expect(find.text('Sie verkaufen'), findsNothing);
      expect(find.text('Belege'), receipts ? findsOneWidget : findsNothing);
      expect(
        find.text('RealUnit-Verkauf'),
        receipts ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Zahlungsbeleg'),
        receipts ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Zurück zum Hauptscreen'),
        backToMain ? findsOneWidget : findsNothing,
      );
      expect(find.text('Auszahlung (DFX AG)'), findsNothing);
      expect(find.text('Beleg'), findsNothing);
    }

    hiddenPaymentDetail(
      Transaction transaction, {
      bool returnToDashboard = false,
    }) {
      when(() => settingsBloc.state).thenReturn(
        const SettingsState(language: Language.de, hideAmounts: true),
      );
      return wrapForGolden(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TransactionHistoryReceiptCubit>.value(
              value: receiptCubit,
            ),
          ],
          child: TransactionDetailView(
            args: TransactionDetailArgs(
              transaction: transaction,
              walletAddress: '0x1111111111111111111111111111111111111111',
              returnToDashboard: returnToDashboard,
            ),
          ),
        ),
      );
    }

    goldenTest(
      'payment detail page with hidden amounts',
      fileName: 'transaction_detail_payment_hidden',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) => expectHiddenQuote(tester, receipts: true, backToMain: false),
      builder: () => hiddenPaymentDetail(payment),
    );

    goldenTest(
      'payment detail page with the back-to-main button and hidden amounts',
      fileName: 'transaction_detail_back_to_main_hidden',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) => expectHiddenQuote(tester, receipts: true, backToMain: true),
      builder: () => hiddenPaymentDetail(payment, returnToDashboard: true),
    );

    goldenTest(
      'payment detail without receipts, with the back-to-main button and hidden amounts',
      fileName: 'transaction_detail_sale_no_receipt_back_to_main_hidden',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) => expectHiddenQuote(tester, receipts: false, backToMain: true),
      builder: () => hiddenPaymentDetail(paymentWithoutHash, returnToDashboard: true),
    );

    // This test does not commit a PNG; the regenerate workflow writes it.
    goldenTest(
      'referral payout detail page',
      fileName: 'transaction_detail_referral',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Empfehlungsprämie'), findsOneWidget);
        expect(find.text('+ 20 REALU'), findsOneWidget);
        expect(find.textContaining('246.50'), findsOneWidget);
        expect(find.textContaining('Gutschrift'), findsOneWidget);
        expect(find.text('Belege'), findsNothing);
        expect(find.text('Beleg'), findsNothing);
        expect(find.text('RealUnit-Verkauf'), findsNothing);
        expect(find.text('tx-referral-detail'), findsNothing);
        expect(find.byType(AppFilledButton), findsNothing);
      },
      builder: () => wrapForGolden(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TransactionHistoryReceiptCubit>.value(
              value: receiptCubit,
            ),
          ],
          child: TransactionDetailView(
            args: TransactionDetailArgs(
              transaction: referral,
              walletAddress: '0x1111111111111111111111111111111111111111',
            ),
          ),
        ),
      ),
    );

    // After paying, the app opens the payment it just made: a payment, not a plain sale.
    goldenTest(
      'payment detail page with back-to-main button',
      fileName: 'transaction_detail_back_to_main',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Verkauf und Zahlung'), findsOneWidget);
        expect(find.text('- 3 REALU'), findsOneWidget);
        expect(find.text('Belege'), findsOneWidget);
        expect(find.text('RealUnit-Verkauf'), findsOneWidget);
        expect(find.text('Zahlungsbeleg'), findsOneWidget);
        expect(find.text('Auszahlung (DFX AG)'), findsNothing);
        expect(find.text('Zurück zum Hauptscreen'), findsOneWidget);
        expect(find.text('Empfänger'), findsOneWidget);
        expect(find.text('Café Zürich'), findsOneWidget);
        expect(find.text('Sie verkaufen'), findsNothing);
        expect(find.text('3 REALU'), findsNothing);
        expect(find.text('Geforderter Betrag'), findsOneWidget);
        expect(find.text('1.66666667 REALU'), findsOneWidget);
        expect(find.text('2.00 CHF'), findsOneWidget);
        expect(find.text('Ethereum Transaction Fee'), findsOneWidget);
        expect(find.text('0.04166667 REALU'), findsOneWidget);
        expect(find.text('0.05 CHF'), findsOneWidget);
        expect(find.text('Aufrundung auf ganze REALU'), findsOneWidget);
        expect(find.text('1.29166667 REALU'), findsOneWidget);
        expect(find.text('1.55 CHF'), findsOneWidget);
        expect(find.text('Total'), findsOneWidget);
        expect(find.text('3.60 CHF'), findsOneWidget);
        expect(find.text('3.00 REALU'), findsOneWidget);
      },
      builder: () => wrapForGolden(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TransactionHistoryReceiptCubit>.value(
              value: receiptCubit,
            ),
          ],
          child: TransactionDetailView(
            args: TransactionDetailArgs(
              transaction: payment,
              walletAddress: '0x1111111111111111111111111111111111111111',
              returnToDashboard: true,
            ),
          ),
        ),
      ),
    );

    // This test does not commit a PNG; the regenerate workflow writes it.
    goldenTest(
      'sent transfer detail page with back-to-main button',
      fileName: 'transaction_detail_sent_back_to_main',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Gesendet'), findsOneWidget);
        expect(find.text('- 10 REALU'), findsOneWidget);
        expect(find.text('Belege'), findsOneWidget);
        expect(find.text('Beleg'), findsOneWidget);
        expect(find.text('Zurück zum Hauptscreen'), findsOneWidget);
        expect(find.text('RealUnit-Verkauf'), findsNothing);
        expect(find.text('Auszahlung (DFX AG)'), findsNothing);
        expect(find.text('Verkauf'), findsNothing);
      },
      builder: () => wrapForGolden(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TransactionHistoryReceiptCubit>.value(
              value: receiptCubit,
            ),
          ],
          child: TransactionDetailView(
            args: TransactionDetailArgs(
              transaction: sent,
              walletAddress: '0x1111111111111111111111111111111111111111',
              returnToDashboard: true,
            ),
          ),
        ),
      ),
    );

    // After paying, before the history has the transaction hash: the payment without receipts.
    goldenTest(
      'payment detail without a receipt and with the back-to-main button',
      fileName: 'transaction_detail_sale_no_receipt_back_to_main',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Verkauf und Zahlung'), findsOneWidget);
        expect(find.text('- 3 REALU'), findsOneWidget);
        expect(find.text('Zahlungsbeleg'), findsNothing);
        expect(find.text('Zurück zum Hauptscreen'), findsOneWidget);
        expect(find.text('Belege'), findsNothing);
        expect(find.text('RealUnit-Verkauf'), findsNothing);
        expect(find.text('Auszahlung (DFX AG)'), findsNothing);
        expect(find.text('Beleg'), findsNothing);
        expect(find.text('Empfänger'), findsOneWidget);
        expect(find.text('Café Zürich'), findsOneWidget);
        expect(find.text('Sie verkaufen'), findsNothing);
        expect(find.text('Geforderter Betrag'), findsOneWidget);
        expect(find.text('1.66666667 REALU'), findsOneWidget);
        expect(find.text('2.00 CHF'), findsOneWidget);
        expect(find.text('Ethereum Transaction Fee'), findsOneWidget);
        expect(find.text('0.04166667 REALU'), findsOneWidget);
        expect(find.text('0.05 CHF'), findsOneWidget);
        expect(find.text('Aufrundung auf ganze REALU'), findsOneWidget);
        expect(find.text('1.29166667 REALU'), findsOneWidget);
        expect(find.text('1.55 CHF'), findsOneWidget);
        expect(find.text('Total'), findsOneWidget);
        expect(find.text('3.60 CHF'), findsOneWidget);
        expect(find.text('3.00 REALU'), findsOneWidget);
      },
      builder: () => wrapForGolden(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TransactionHistoryReceiptCubit>.value(
              value: receiptCubit,
            ),
          ],
          child: TransactionDetailView(
            args: TransactionDetailArgs(
              transaction: paymentWithoutHash,
              walletAddress: '0x1111111111111111111111111111111111111111',
              returnToDashboard: true,
            ),
          ),
        ),
      ),
    );

    // This test does not commit a PNG; the regenerate workflow writes it.
    goldenTest(
      'sent transfer detail without a receipt and with the back-to-main button',
      fileName: 'transaction_detail_sent_no_receipt_back_to_main',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pumpAndSettle();
        expect(find.text('Gesendet'), findsOneWidget);
        expect(find.text('- 10 REALU'), findsOneWidget);
        expect(find.text('Zurück zum Hauptscreen'), findsOneWidget);
        expect(find.text('Belege'), findsNothing);
        expect(find.text('Beleg'), findsNothing);
        expect(find.text('RealUnit-Verkauf'), findsNothing);
        expect(find.text('Verkauf'), findsNothing);
      },
      builder: () => wrapForGolden(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TransactionHistoryReceiptCubit>.value(
              value: receiptCubit,
            ),
          ],
          child: TransactionDetailView(
            args: TransactionDetailArgs(
              transaction: sentWithoutHash,
              walletAddress: '0x1111111111111111111111111111111111111111',
              returnToDashboard: true,
            ),
          ),
        ),
      ),
    );
  });
}
