import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/service/dfx/models/history/dto/pay_quote_dto.dart';

void main() {
  test('tryParse rejects a referral amount, empty text, and the wrong shape', () {
    expect(PayQuoteDto.tryParse('246.50'), isNull);
    expect(PayQuoteDto.tryParse(''), isNull);
    expect(PayQuoteDto.tryParse(null), isNull);
    expect(PayQuoteDto.tryParse('[]'), isNull);
    expect(PayQuoteDto.tryParse('not json'), isNull);
    expect(PayQuoteDto.tryParse('{}'), isNull);
    expect(PayQuoteDto.tryParse('{"kind":"other"}'), isNull);
  });

  test('encode and tryParse keep the numbers', () {
    const breakdown = PayQuoteDto(
      merchantName: 'Café Zürich',
      billChf: 2,
      shares: 3,
      proceedsChf: 3.6,
      feeChf: 0.05,
      feeRealu: 0.05 / 1.2,
    );

    final parsed = PayQuoteDto.tryParse(breakdown.encode());

    expect(parsed, isNotNull);
    expect(parsed!.merchantName, breakdown.merchantName);
    expect(parsed.billChf, breakdown.billChf);
    expect(parsed.shares, breakdown.shares);
    expect(parsed.proceedsChf, breakdown.proceedsChf);
    expect(parsed.feeChf, breakdown.feeChf);
    expect(parsed.feeRealu, breakdown.feeRealu);
  });

  test('tryParse rejects a non-string merchant and a missing number', () {
    expect(
      PayQuoteDto.tryParse(
        '{"kind":"payQuote","merchantName":1,"billChf":2,"shares":3,"proceedsChf":3.6}',
      ),
      isNull,
    );
    expect(PayQuoteDto.tryParse('{"kind":"payQuote","billChf":2,"shares":3}'), isNull);
  });

  test('a quote without a fee keeps both fees null, a zero fee stays zero', () {
    const noFee = PayQuoteDto(
      merchantName: null,
      billChf: 2,
      shares: 3,
      proceedsChf: 3.6,
      feeChf: null,
      feeRealu: null,
    );
    const zeroFee = PayQuoteDto(
      merchantName: null,
      billChf: 2,
      shares: 3,
      proceedsChf: 3.6,
      feeChf: 0,
      feeRealu: 0,
    );

    expect(noFee.encode(), isNot(contains('fee')));
    final parsedNoFee = PayQuoteDto.tryParse(noFee.encode())!;
    expect(parsedNoFee.feeChf, isNull);
    expect(parsedNoFee.feeRealu, isNull);
    expect(parsedNoFee.hasFee, isFalse);
    final parsedZero = PayQuoteDto.tryParse(zeroFee.encode())!;
    expect(parsedZero.feeChf, 0);
    expect(parsedZero.hasFee, isTrue);
  });

  test('encode and tryParse keep the euro figures of the confirmation', () {
    const breakdown = PayQuoteDto(
      merchantName: null,
      billChf: 2,
      shares: 3,
      proceedsChf: 3.6,
      feeChf: 0.05,
      feeRealu: 0.05 / 1.2,
      billEur: 2.14,
      feeEur: 0.0535,
      roundingEur: 1.6050000000000002,
      totalEur: 3.852,
    );

    final parsed = PayQuoteDto.tryParse(breakdown.encode())!;

    expect(parsed.hasEur, isTrue);
    expect(parsed.billEur, breakdown.billEur);
    expect(parsed.feeEur, breakdown.feeEur);
    expect(parsed.roundingEur, breakdown.roundingEur);
    expect(parsed.totalEur, breakdown.totalEur);
  });

  test('a quote without all euro figures stores none, an older booking has none', () {
    const partial = PayQuoteDto(
      merchantName: null,
      billChf: 2,
      shares: 3,
      proceedsChf: 3.6,
      feeChf: 0.05,
      feeRealu: 0.05 / 1.2,
      billEur: 2.14,
    );

    expect(partial.hasEur, isFalse);
    expect(partial.encode(), isNot(contains('Eur')));
    final legacy = PayQuoteDto.tryParse(
      '{"kind":"payQuote","billChf":2,"shares":3,"proceedsChf":3.6,"feeChf":0.05,"feeRealu":0.04}',
    )!;
    expect(legacy.hasEur, isFalse);
    expect(legacy.billEur, isNull);
  });

  test('tryParse rejects a euro figure that is not a number', () {
    expect(
      PayQuoteDto.tryParse(
        '{"kind":"payQuote","billChf":2,"shares":3,"proceedsChf":3.6,"billEur":"2.14"}',
      ),
      isNull,
    );
  });

  test('encode omits a null or blank merchant name', () {
    const blank = PayQuoteDto(
      merchantName: '   ',
      billChf: 2,
      shares: 3,
      proceedsChf: 3.6,
      feeChf: 0.05,
      feeRealu: 0.05 / 1.2,
    );
    const missing = PayQuoteDto(
      merchantName: null,
      billChf: 2,
      shares: 3,
      proceedsChf: 3.6,
      feeChf: 0.05,
      feeRealu: 0.05 / 1.2,
    );

    expect(blank.encode(), isNot(contains('merchantName')));
    expect(missing.encode(), isNot(contains('merchantName')));
    expect(blank.encode(), contains('payQuote'));
  });
}
