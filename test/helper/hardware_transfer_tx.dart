import 'package:convert/convert.dart' as convert;

/// The unsigned EIP-1559 transaction the API answers for a BitBox transfer:
/// `transfer([recipient], [amount])` on [token], on [chainId], with
/// [valueWei] ETH attached. [amount] is the raw token amount in the calldata.
///
/// The other parameters let a test build a transaction that is not a plain
/// token transfer: another [selector], a non-zero [recipientPadding] in front
/// of the recipient, [extraData] after the amount, an [accessList] given as
/// raw RLP bytes (default: the empty list), and [extraFields] after the
/// access list.
String encodeHardwareTransferTx({
  required int chainId,
  required String token,
  required String recipient,
  required BigInt amount,
  int valueWei = 0,
  String selector = 'a9059cbb',
  List<int> recipientPadding = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  List<int> extraData = const [],
  List<int>? accessList,
  List<List<int>> extraFields = const [],
}) {
  final data = [
    ...convert.hex.decode(selector),
    ...recipientPadding,
    ...hexBytes(recipient),
    ..._word(amount),
    ...extraData,
  ];
  final fields = [
    rlpString(_integer(BigInt.from(chainId))),
    rlpString(_integer(BigInt.from(3))),
    rlpString(_integer(BigInt.from(1000000000))),
    rlpString(_integer(BigInt.from(30000000000))),
    rlpString(_integer(BigInt.from(65000))),
    rlpString(hexBytes(token)),
    rlpString(_integer(BigInt.from(valueWei))),
    rlpString(data),
    accessList ?? rlpList(const []),
    ...extraFields,
  ];
  return '0x02${convert.hex.encode(rlpList(fields))}';
}

/// The bytes of a `0x` hex string of any length.
List<int> hexBytes(String hex) => convert.hex.decode(hex.toLowerCase().replaceFirst('0x', ''));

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

/// RLP of a byte string.
List<int> rlpString(List<int> bytes) {
  if (bytes.length == 1 && bytes.first < 0x80) return bytes;
  return [..._length(0x80, 0xb7, bytes.length), ...bytes];
}

/// RLP of a list of already encoded items.
List<int> rlpList(List<List<int>> items) {
  final body = items.expand((item) => item).toList();
  return [..._length(0xc0, 0xf7, body.length), ...body];
}

List<int> _length(int shortBase, int longBase, int length) {
  if (length < 56) return [shortBase + length];
  final bytes = _integer(BigInt.from(length));
  return [longBase + bytes.length, ...bytes];
}
