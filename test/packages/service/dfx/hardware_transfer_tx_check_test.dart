import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/service/dfx/hardware_transfer_tx_check.dart';

import '../../../helper/hardware_transfer_tx.dart';

const _token = '0x553C7f9C780316FC1D34b8e14ac2465Ab22a090B';
const _recipient = '0x00000000000000000000000000000000000000A1';
const _other = '0x00000000000000000000000000000000000000B2';

bool _check(String tx, {int chainId = 1, int amount = 7, String recipient = _recipient}) =>
    isExpectedHardwareTransferTx(
      tx,
      chainId: chainId,
      tokenAddress: _token,
      recipient: recipient,
      amount: amount,
    );

String _tx({
  int chainId = 1,
  String token = _token,
  String recipient = _recipient,
  int amount = 7,
  int valueWei = 0,
  String selector = 'a9059cbb',
}) => encodeHardwareTransferTx(
  chainId: chainId,
  token: token,
  recipient: recipient,
  amount: amount,
  valueWei: valueWei,
  selector: selector,
);

void main() {
  group('isExpectedHardwareTransferTx', () {
    test('accepts the transfer of the amount to the recipient on the token', () {
      expect(_check(_tx()), isTrue);
    });

    test('accepts the hex without 0x and in any address casing', () {
      expect(_check(_tx().substring(2)), isTrue);
      expect(_check(_tx(), recipient: _recipient.toLowerCase()), isTrue);
    });

    test('refuses another recipient', () {
      expect(_check(_tx(recipient: _other)), isFalse);
    });

    test('refuses another amount', () {
      expect(_check(_tx(amount: 8)), isFalse);
    });

    test('refuses another token contract', () {
      expect(_check(_tx(token: _other)), isFalse);
    });

    test('refuses another chain', () {
      expect(_check(_tx(chainId: 11155111)), isFalse);
    });

    test('refuses a transaction that also sends ETH', () {
      expect(_check(_tx(valueWei: 1)), isFalse);
    });

    test('refuses another function than transfer', () {
      // approve(address,uint256)
      expect(_check(_tx(selector: '095ea7b3')), isFalse);
    });

    test('refuses a legacy or malformed transaction', () {
      final body = _tx().substring(4);
      expect(_check('0x01$body'), isFalse);
      expect(_check('0x02'), isFalse);
      expect(_check(''), isFalse);
      expect(_check('0x02aabb'), isFalse);
      expect(_check('0xzz'), isFalse);
      expect(_check('${_tx()}00'), isFalse);
      expect(_check(_tx().substring(0, _tx().length - 2)), isFalse);
    });
  });
}
