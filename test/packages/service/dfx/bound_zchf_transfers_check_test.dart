import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/service/dfx/bound_zchf_transfers_check.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/dto/eip7702/zchf_transfers_dto.dart';

const _deposit = '0x9f5713deacb8e9cab6c2d3fae1afc2715f8d2d71';
const _relayer = '0x2222222222222222222222222222222222222222';
const _other = '0x3333333333333333333333333333333333333333';

ZchfTransfersDto _transfers({
  String payoutTo = _deposit,
  String payout = '1234500000000000000000',
  String feeTo = _relayer,
  String fee = '1500000000000000000',
}) => ZchfTransfersDto(
  payout: ZchfTransferDto(recipient: payoutTo, amountWei: payout),
  fee: ZchfTransferDto(recipient: feeTo, amountWei: fee),
);

void _sell(
  ZchfTransfersDto? transfers, {
  double? zchfAmount = 1236,
  double? feeChf = 1.5,
  String deposit = _deposit,
}) => checkSellZchfTransfers(
  transfers: transfers,
  depositAddress: deposit,
  relayerAddress: _relayer,
  zchfAmount: zchfAmount,
  feeChf: feeChf,
);

void _pay(ZchfTransfersDto? transfers, {double? bill = 1234.5, double proceeds = 1236}) =>
    checkPayZchfTransfers(
      transfers: transfers,
      relayerAddress: _relayer,
      billZchf: bill,
      proceedsZchf: proceeds,
    );

final _mismatch = throwsA(isA<BoundZchfTransfersMismatchException>());

void main() {
  group('checkSellZchfTransfers', () {
    test('accepts the payout to the deposit address and the quoted fee to the relayer', () {
      _sell(_transfers());
    });

    test('accepts recipients in any letter case', () {
      _sell(_transfers(payoutTo: _deposit.toUpperCase().replaceFirst('0X', '0x')));
    });

    test('accepts transfers up to the decimal tolerance above the quoted proceeds', () {
      _sell(_transfers(payout: '1234500001000000000000'));
    });

    final rejected = <String, void Function()>{
      'no transfers': () => _sell(null),
      'a payout to another address': () => _sell(_transfers(payoutTo: _other)),
      'a payout to the relayer': () => _sell(_transfers(payoutTo: _relayer)),
      'a quote without a deposit address': () => _sell(_transfers(), deposit: ''),
      'a fee to another address': () => _sell(_transfers(feeTo: _other)),
      'a fee other than the quoted fee': () => _sell(_transfers(fee: '1500000000000000001')),
      'a quote without a fee': () => _sell(_transfers(), feeChf: null),
      'a zero payout': () => _sell(_transfers(payout: '0')),
      'a payout that is not a decimal': () => _sell(_transfers(payout: '12.5')),
      'transfers above the quoted proceeds': () =>
          _sell(_transfers(payout: '1234500001000000000001')),
      'a quote without proceeds': () => _sell(_transfers(), zchfAmount: null),
      'a quote with negative proceeds': () => _sell(_transfers(), zchfAmount: -1),
    };
    for (final entry in rejected.entries) {
      test('rejects ${entry.key}', () => expect(entry.value, _mismatch));
    }
  });

  group('checkPayZchfTransfers', () {
    test('accepts the bill as payout and the rest of the proceeds to the relayer', () {
      _pay(_transfers());
    });

    final rejected = <String, void Function()>{
      'no transfers': () => _pay(null),
      'a relayer share to another address': () => _pay(_transfers(feeTo: _other)),
      'a payout to the relayer': () => _pay(_transfers(payoutTo: _relayer)),
      'a payout other than the bill': () => _pay(_transfers(payout: '1234400000000000000000')),
      'a quote without the bill': () => _pay(_transfers(), bill: null),
      'a zero relayer share': () => _pay(_transfers(fee: '0')),
      'transfers above the quoted proceeds': () => _pay(_transfers(fee: '1500001000000000001')),
    };
    for (final entry in rejected.entries) {
      test('rejects ${entry.key}', () => expect(entry.value, _mismatch));
    }
  });

  group('decimalToBaseUnits', () {
    test('reads the shortest decimal form exactly', () {
      expect(decimalToBaseUnits(1234.5, 18), BigInt.parse('1234500000000000000000'));
      expect(decimalToBaseUnits(1e-7, 18), BigInt.from(100000000000));
    });

    test('refuses a value that does not fit the decimals, is negative or not finite', () {
      expect(decimalToBaseUnits(0.123, 2), isNull);
      expect(decimalToBaseUnits(-1, 18), isNull);
      expect(decimalToBaseUnits(double.nan, 18), isNull);
      expect(decimalToBaseUnits(double.infinity, 18), isNull);
    });
  });

  test('names the mismatch in its message', () {
    expect(
      const BoundZchfTransfersMismatchException('fee').toString(),
      'BoundZchfTransfersMismatchException: fee',
    );
  });
}
