import 'package:convert/convert.dart' as convert;

/// The unsigned EIP-1559 transaction the API answers for a BitBox transfer:
/// `transfer([recipient], [amount])` on [token], on [chainId], with
/// [valueWei] ETH attached. [selector] and [accessList] let a test build a
/// transaction that is not a plain token transfer.
String encodeHardwareTransferTx({
  required int chainId,
  required String token,
  required String recipient,
  required int amount,
  int valueWei = 0,
  String selector = 'a9059cbb',
}) {
  final data = [
    ...convert.hex.decode(selector),
    ...List<int>.filled(12, 0),
    ..._addressBytes(recipient),
    ..._word(BigInt.from(amount)),
  ];
  final fields = [
    _string(_integer(BigInt.from(chainId))),
    _string(_integer(BigInt.from(3))),
    _string(_integer(BigInt.from(1000000000))),
    _string(_integer(BigInt.from(30000000000))),
    _string(_integer(BigInt.from(65000))),
    _string(_addressBytes(token)),
    _string(_integer(BigInt.from(valueWei))),
    _string(data),
    _list(const []),
  ];
  return '0x02${convert.hex.encode(_list(fields))}';
}

List<int> _addressBytes(String address) =>
    convert.hex.decode(address.toLowerCase().replaceFirst('0x', ''));

List<int> _integer(BigInt value) {
  final bytes = <int>[];
  var rest = value;
  while (rest > BigInt.zero) {
    bytes.insert(0, (rest & BigInt.from(0xff)).toInt());
    rest = rest >> 8;
  }
  return bytes;
}

List<int> _word(BigInt value) {
  final bytes = _integer(value);
  return [...List<int>.filled(32 - bytes.length, 0), ...bytes];
}

List<int> _string(List<int> bytes) {
  if (bytes.length == 1 && bytes.first < 0x80) return bytes;
  return [..._length(0x80, 0xb7, bytes.length), ...bytes];
}

List<int> _list(List<List<int>> items) {
  final body = items.expand((item) => item).toList();
  return [..._length(0xc0, 0xf7, body.length), ...body];
}

List<int> _length(int shortBase, int longBase, int length) {
  if (length < 56) return [shortBase + length];
  final bytes = _integer(BigInt.from(length));
  return [longBase + bytes.length, ...bytes];
}
