import 'package:convert/convert.dart' as convert;
import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/service/dfx/hardware_transfer_tx_check.dart';

import '../../../helper/hardware_transfer_tx.dart';

const _token = '0x553C7f9C780316FC1D34b8e14ac2465Ab22a090B';
const _recipient = '0x00000000000000000000000000000000000000A1';
const _other = '0x00000000000000000000000000000000000000B2';
// 19 bytes: one byte short of an address.
const _shortAddress = '0x000000000000000000000000000000000000A1';

bool _check(
  String tx, {
  int chainId = 1,
  int amount = 7,
  int decimals = 0,
  String token = _token,
  String recipient = _recipient,
}) => isExpectedHardwareTransferTx(
  tx,
  chainId: chainId,
  tokenAddress: token,
  tokenDecimals: decimals,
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
  List<int> recipientPadding = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  List<int> extraData = const [],
  List<int>? accessList,
  List<List<int>> extraFields = const [],
}) => encodeHardwareTransferTx(
  chainId: chainId,
  token: token,
  recipient: recipient,
  amount: BigInt.from(amount),
  valueWei: valueWei,
  selector: selector,
  recipientPadding: recipientPadding,
  extraData: extraData,
  accessList: accessList,
  extraFields: extraFields,
);

void main() {
  group('isExpectedHardwareTransferTx', () {
    test('accepts the transfer of the amount to the recipient on the token', () {
      expect(_check(_tx()), isTrue);
    });

    test('accepts the hex without 0x and in any address casing', () {
      expect(_check(_tx().substring(2)), isTrue);
      expect(_check(_tx(), recipient: _recipient.toLowerCase()), isTrue);
      expect(_check(_tx(), token: _token.toUpperCase().replaceFirst('0X', '0x')), isTrue);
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

    group('scales the share amount by the token decimals', () {
      test('accepts the shares in base units', () {
        expect(_check(_tx(amount: 700), amount: 7, decimals: 2), isTrue);
      });

      test('refuses unscaled shares for a token with decimals', () {
        expect(_check(_tx(amount: 7), amount: 7, decimals: 2), isFalse);
      });
    });

    group('refuses calldata that is not exactly transfer(address,uint256)', () {
      test('non-zero padding before the recipient', () {
        final padding = List<int>.filled(12, 0)..[0] = 1;
        expect(_check(_tx(recipientPadding: padding)), isFalse);
      });

      test('calldata longer than 68 bytes', () {
        expect(_check(_tx(extraData: const [0])), isFalse);
      });

      test('calldata shorter than 68 bytes', () {
        // 11 bytes of padding: the calldata is 67 bytes.
        expect(_check(_tx(recipientPadding: List<int>.filled(11, 0))), isFalse);
      });
    });

    group('refuses an address that is not 20 bytes', () {
      test('a transaction sent to a 19-byte token address', () {
        expect(_check(_tx(token: _shortAddress)), isFalse);
      });

      test('an expected token of 19 bytes', () {
        expect(_check(_tx(), token: _shortAddress), isFalse);
      });

      test('an expected recipient of 19 bytes', () {
        expect(_check(_tx(), recipient: _shortAddress), isFalse);
      });
    });

    group('refuses a transaction that is not the 9-field type 2 shape', () {
      test('a tenth field', () {
        expect(
          _check(
            _tx(
              extraFields: [
                rlpString(const [1]),
              ],
            ),
          ),
          isFalse,
        );
      });

      test('eight fields', () {
        // The fields without the last one, the empty access list (0xc0).
        final fields = _fields(hexBytes(_tx().substring(4)))..removeLast();
        expect(fields, hasLength(8));
        expect(_check('0x02${convert.hex.encode(rlpList(fields))}'), isFalse);
      });

      test('an access list that is a byte string instead of a list', () {
        expect(_check(_tx(accessList: rlpString(const [1, 2]))), isFalse);
      });

      test('an access list that is not empty', () {
        expect(
          _check(
            _tx(
              accessList: rlpList([
                rlpString(const [1, 2]),
              ]),
            ),
          ),
          isFalse,
        );
      });
    });

    group('refuses malformed RLP', () {
      test('a legacy, truncated or non-hex transaction', () {
        final body = _tx().substring(4);
        expect(_check('0x01$body'), isFalse);
        expect(_check('0x02'), isFalse);
        expect(_check(''), isFalse);
        expect(_check('0x02aabb'), isFalse);
        expect(_check('0xzz'), isFalse);
        expect(_check('0x02c'), isFalse);
        expect(_check('${_tx()}00'), isFalse);
        expect(_check(_tx().substring(0, _tx().length - 2)), isFalse);
      });

      test('a length prefix of more than 4 bytes', () {
        // A long list whose length takes 5 bytes (0xf7 + 5), followed by
        // enough bytes that only the length-of-length rule can refuse it.
        final bytes = [0xfc, 0, 0, 0, 0, 0x40, ...List<int>.filled(0x40, 0x80)];
        expect(_check('0x02${convert.hex.encode(bytes)}'), isFalse);
      });

      test('a nested item that runs past the end of its list', () {
        // The list declares 2 body bytes (0x82 0x01); the string 0x82 needs
        // 2 bytes and takes the byte after the list.
        expect(_check('0x02c2820102'), isFalse);
      });
    });
  });
}

/// The encoded items of an RLP list [bytes] whose body is short or long.
List<List<int>> _fields(List<int> bytes) {
  final prefix = bytes[0];
  var pos = prefix > 0xf7 ? 1 + (prefix - 0xf7) : 1;
  final items = <List<int>>[];
  while (pos < bytes.length) {
    final start = pos;
    final p = bytes[pos];
    int length;
    if (p < 0x80) {
      length = 1;
    } else if (p < 0xb8) {
      length = 1 + p - 0x80;
    } else if (p < 0xc0) {
      final n = p - 0xb7;
      length = 1 + n + _int(bytes.sublist(pos + 1, pos + 1 + n));
    } else if (p < 0xf8) {
      length = 1 + p - 0xc0;
    } else {
      final n = p - 0xf7;
      length = 1 + n + _int(bytes.sublist(pos + 1, pos + 1 + n));
    }
    pos += length;
    items.add(bytes.sublist(start, pos));
  }
  return items;
}

int _int(List<int> bytes) => bytes.fold(0, (value, byte) => (value << 8) | byte);
