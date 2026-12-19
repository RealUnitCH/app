import 'dart:typed_data';

import 'package:convert/convert.dart' as convert;

const _eip1559Type = 0x02;
const _erc20TransferSelector = [0xa9, 0x05, 0x9c, 0xbb];

/// Whether [unsignedTx] is exactly the BitBox transfer the user confirms in
/// the app: an unsigned EIP-1559 transaction on [chainId] that calls
/// `transfer([recipient], [amount])` on the token contract [tokenAddress] and
/// sends no ETH.
///
/// The API builds the transaction and the BitBox signs whatever it is given.
/// This check keeps the device from signing a transaction whose destination
/// or amount differs from the one the app shows, whatever the API answered
/// in its `toAddress` and `amount` fields. Anything that cannot be read as
/// such a transaction is refused.
bool isExpectedHardwareTransferTx(
  String unsignedTx, {
  required int chainId,
  required String tokenAddress,
  required String recipient,
  required int amount,
}) {
  final bytes = _hexBytes(unsignedTx);
  if (bytes == null || bytes.length < 2 || bytes.first != _eip1559Type) return false;
  final decoded = _RlpReader(bytes, 1).readAll();
  if (decoded is! List<Object> || decoded.length != 9) return false;
  final fields = decoded;
  final chain = fields[0];
  final to = fields[5];
  final value = fields[6];
  final data = fields[7];
  if (chain is! Uint8List || to is! Uint8List || value is! Uint8List || data is! Uint8List) {
    return false;
  }
  if (fields[8] is! List<Object>) return false;
  if (_toBigInt(chain) != BigInt.from(chainId)) return false;
  if (value.isNotEmpty) return false;
  final token = _hexBytes(tokenAddress);
  final receiver = _hexBytes(recipient);
  if (token == null || token.length != 20 || receiver == null || receiver.length != 20) {
    return false;
  }
  if (!_equal(to, token)) return false;
  if (data.length != 4 + 32 + 32) return false;
  if (!_equal(data.sublist(0, 4), _erc20TransferSelector)) return false;
  final recipientWord = data.sublist(4, 36);
  if (recipientWord.sublist(0, 12).any((byte) => byte != 0)) return false;
  if (!_equal(recipientWord.sublist(12), receiver)) return false;
  return _toBigInt(data.sublist(36)) == BigInt.from(amount);
}

Uint8List? _hexBytes(String value) {
  final body = value.startsWith('0x') || value.startsWith('0X') ? value.substring(2) : value;
  if (body.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(body)) return null;
  return Uint8List.fromList(convert.hex.decode(body));
}

BigInt _toBigInt(List<int> bytes) {
  var result = BigInt.zero;
  for (final byte in bytes) {
    result = (result << 8) | BigInt.from(byte);
  }
  return result;
}

bool _equal(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// A strict reader of one RLP item that must span the rest of the input.
/// Returns null for anything malformed; an item is a [Uint8List] or a list
/// of items.
class _RlpReader {
  _RlpReader(this._bytes, this._offset);

  final Uint8List _bytes;
  int _offset;

  Object? readAll() {
    final item = _read();
    if (item == null || _offset != _bytes.length) return null;
    return item;
  }

  Object? _read() {
    if (_offset >= _bytes.length) return null;
    final prefix = _bytes[_offset];
    if (prefix < 0x80) {
      _offset += 1;
      return Uint8List.fromList([prefix]);
    }
    if (prefix <= 0xbf) {
      final isLong = prefix > 0xb7;
      final length = isLong ? _longLength(prefix - 0xb7) : prefix - 0x80;
      if (length == null) return null;
      if (!isLong) _offset += 1;
      final end = _offset + length;
      if (end > _bytes.length) return null;
      final value = Uint8List.sublistView(_bytes, _offset, end);
      _offset = end;
      return Uint8List.fromList(value);
    }
    final isLong = prefix > 0xf7;
    final length = isLong ? _longLength(prefix - 0xf7) : prefix - 0xc0;
    if (length == null) return null;
    if (!isLong) _offset += 1;
    final end = _offset + length;
    if (end > _bytes.length) return null;
    final items = <Object>[];
    while (_offset < end) {
      final item = _read();
      if (item == null || _offset > end) return null;
      items.add(item);
    }
    return items;
  }

  /// Reads the length that follows a long prefix of [lengthBytes] bytes and
  /// moves past the prefix and the length.
  int? _longLength(int lengthBytes) {
    final start = _offset + 1;
    final end = start + lengthBytes;
    if (lengthBytes > 4 || end > _bytes.length) return null;
    var length = 0;
    for (var i = start; i < end; i++) {
      length = (length << 8) | _bytes[i];
    }
    _offset = end;
    return length;
  }
}
