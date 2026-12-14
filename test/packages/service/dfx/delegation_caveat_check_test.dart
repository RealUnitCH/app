import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/service/dfx/delegation_caveat_check.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/dto/eip7702/delegation_caveat_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/dto/eip7702/zchf_transfers_dto.dart';

const _token = '0x553C7f9C780316FC1D34b8e14ac2465Ab22a090B';
const _recipient100 = '0x9f5713deacb8e9cab6c2d3fae1afc2715f8d2d71';
const _recipient5 = '0x2222222222222222222222222222222222222222';

const _exactExecution = '0x146713078D39eCC1F5338309c28405ccf85Abfbb';
const _limitedCalls = '0x04658B29F6b82ed55274221a06Fc97D318E25416';
const _timestampEnforcer = '0x1046bb45C8d673d4ea75321280DB34899413c069';
const _logicalOr = '0xE1302607a3251AF54c3a6e69318d6aa07F5eB46c';

final Map<String, dynamic> _vectors = _loadVectors();

final DateTime _boundary = DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000, isUtc: true);

Map<String, dynamic> _loadVectors() {
  final decoded = jsonDecode(
    File('test/packages/service/dfx/delegation_caveat_vectors.json').readAsStringSync(),
  );
  if (decoded is! Map<String, dynamic>) {
    throw StateError('caveat vectors are not a JSON object');
  }
  return decoded;
}

String _vector(String key) {
  final value = _vectors[key];
  if (value is! String) {
    throw StateError('caveat vector $key is missing');
  }
  return value;
}

List<dynamic> _transferCaveats(String termsKey) => <dynamic>[
  <String, dynamic>{'enforcer': _exactExecution, 'terms': _vector(termsKey)},
  <String, dynamic>{'enforcer': _limitedCalls, 'terms': _vector('limited')},
  <String, dynamic>{'enforcer': _timestampEnforcer, 'terms': _vector('timestamp')},
];

List<dynamic> _sellCaveats(String wrapperKey) => <dynamic>[
  <String, dynamic>{'enforcer': _logicalOr, 'terms': _vector(wrapperKey)},
  <String, dynamic>{'enforcer': _timestampEnforcer, 'terms': _vector('timestamp')},
];

String _mutateHex(String terms, String from, String to) {
  final lower = terms.toLowerCase();
  final needle = from.toLowerCase();
  final index = lower.indexOf(needle);
  if (index < 0) {
    throw StateError('pattern not found');
  }
  if (lower.indexOf(needle, index + needle.length) >= 0) {
    throw StateError('pattern is not unique');
  }
  return terms.replaceRange(index, index + needle.length, to);
}

List<dynamic> _withTerms(List<dynamic> caveats, int index, String terms) {
  final copy = <dynamic>[];
  for (var i = 0; i < caveats.length; i++) {
    final source = caveats[i];
    if (source is! Map) {
      throw StateError('caveat is not a map');
    }
    final next = Map<String, dynamic>.from(source);
    if (i == index) {
      next['terms'] = terms;
    }
    copy.add(next);
  }
  return copy;
}

List<dynamic> _withEnforcer(List<dynamic> caveats, int index, String enforcer) {
  final copy = <dynamic>[];
  for (var i = 0; i < caveats.length; i++) {
    final source = caveats[i];
    if (source is! Map) {
      throw StateError('caveat is not a map');
    }
    final next = Map<String, dynamic>.from(source);
    if (i == index) {
      next['enforcer'] = enforcer;
    }
    copy.add(next);
  }
  return copy;
}

// The transfers and salt of the `boundSellWrapperAmount100` vector.
const _salt = 1700000000000;
const _payout = ZchfTransferDto(recipient: _recipient100, amountWei: '1234500000000000000000');
const _fee = ZchfTransferDto(recipient: _recipient5, amountWei: '1500000000000000000');
const _transfers = ZchfTransfersDto(payout: _payout, fee: _fee);

/// Replaces the first occurrence of [from]; it must occur at least once.
String _mutateFirst(String terms, String from, String to) {
  final lower = terms.toLowerCase();
  final index = lower.indexOf(from.toLowerCase());
  if (index < 0) {
    throw StateError('pattern not found');
  }
  return terms.replaceRange(index, index + from.length, to);
}

void _check({
  required List<dynamic> caveats,
  required DelegationCaveatKind kind,
  required String tokenAddress,
  required BigInt amountWei,
  String? recipient,
  ZchfTransfersDto? transfers,
  int? salt,
  required bool testnet,
  DateTime? now,
}) {
  checkDelegationCaveats(
    caveats: DelegationCaveatDto.listFrom(caveats),
    kind: kind,
    tokenAddress: tokenAddress,
    amountWei: amountWei,
    recipient: recipient,
    transfers: transfers,
    salt: salt,
    testnet: testnet,
    now: now,
  );
}

void _expectRejected({
  required List<dynamic> caveats,
  required DelegationCaveatKind kind,
  required BigInt amountWei,
  String tokenAddress = _token,
  String? recipient,
  ZchfTransfersDto? transfers,
  int? salt,
  required bool testnet,
  DateTime? now,
}) {
  expect(
    () => _check(
      caveats: caveats,
      kind: kind,
      tokenAddress: tokenAddress,
      amountWei: amountWei,
      recipient: recipient,
      transfers: transfers,
      salt: salt,
      testnet: testnet,
      now: now,
    ),
    throwsA(
      isA<Exception>().having(
        (Exception error) => error.toString(),
        'message',
        startsWith('Exception: EIP-7702 caveats'),
      ),
    ),
  );
}

void main() {
  test('accepts the amount-100 transfer at the 1800 second boundary', () {
    _check(
      caveats: _transferCaveats('transferAmount100Recipient9f57'),
      kind: DelegationCaveatKind.tokenTransfer,
      tokenAddress: _token,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('accepts the amount-5 transfer vector', () {
    _check(
      caveats: _transferCaveats('transferAmount5Recipient2222'),
      kind: DelegationCaveatKind.tokenTransfer,
      tokenAddress: _token,
      amountWei: BigInt.from(5),
      recipient: _recipient5,
      testnet: false,
      now: _boundary,
    );
  });

  test('accepts the bound amount-100 sell wrapper at the 1800 second boundary', () {
    _check(
      caveats: _sellCaveats('boundSellWrapperAmount100'),
      kind: DelegationCaveatKind.brokerbotSell,
      tokenAddress: _token,
      amountWei: BigInt.from(100),
      transfers: _transfers,
      salt: _salt,
      testnet: false,
      now: _boundary,
    );
  });

  test('accepts bound transfer recipients in any letter case', () {
    _check(
      caveats: _sellCaveats('boundSellWrapperAmount100'),
      kind: DelegationCaveatKind.brokerbotSell,
      tokenAddress: _token,
      amountWei: BigInt.from(100),
      transfers: ZchfTransfersDto(
        payout: ZchfTransferDto(
          recipient: _recipient100.toUpperCase().replaceFirst('0X', '0x'),
          amountWei: _payout.amountWei,
        ),
        fee: _fee,
      ),
      salt: _salt,
      testnet: false,
      now: _boundary,
    );
  });

  group('rejects a sell wrapper whose ZCHF transfers are not bound', () {
    for (final key in ['sellWrapperAmount100', 'sellWrapperAmount2']) {
      test('open ZCHF group of $key', () {
        _expectRejected(
          caveats: _sellCaveats(key),
          kind: DelegationCaveatKind.brokerbotSell,
          amountWei: BigInt.from(key == 'sellWrapperAmount2' ? 2 : 100),
          transfers: _transfers,
          salt: _salt,
          testnet: false,
          now: _boundary,
        );
      });
    }

    test('the bound wrapper without the transfers it binds', () {
      _expectRejected(
        caveats: _sellCaveats('boundSellWrapperAmount100'),
        kind: DelegationCaveatKind.brokerbotSell,
        amountWei: BigInt.from(100),
        salt: _salt,
        testnet: false,
        now: _boundary,
      );
    });

    test('the bound wrapper without the delegation salt', () {
      _expectRejected(
        caveats: _sellCaveats('boundSellWrapperAmount100'),
        kind: DelegationCaveatKind.brokerbotSell,
        amountWei: BigInt.from(100),
        transfers: _transfers,
        testnet: false,
        now: _boundary,
      );
    });

    test('a negative delegation salt', () {
      _expectRejected(
        caveats: _sellCaveats('boundSellWrapperAmount100'),
        kind: DelegationCaveatKind.brokerbotSell,
        amountWei: BigInt.from(100),
        transfers: _transfers,
        salt: -1,
        testnet: false,
        now: _boundary,
      );
    });
  });

  group('rejects bound transfers the wrapper does not sign', () {
    final cases = <String, ZchfTransfersDto>{
      'another payout recipient': const ZchfTransfersDto(
        payout: ZchfTransferDto(recipient: _recipient5, amountWei: '1234500000000000000000'),
        fee: _fee,
      ),
      'a larger payout': const ZchfTransfersDto(
        payout: ZchfTransferDto(recipient: _recipient100, amountWei: '1234500000000000000001'),
        fee: _fee,
      ),
      'another fee recipient': const ZchfTransfersDto(
        payout: _payout,
        fee: ZchfTransferDto(recipient: _recipient100, amountWei: '1500000000000000000'),
      ),
      'a larger fee': const ZchfTransfersDto(
        payout: _payout,
        fee: ZchfTransferDto(recipient: _recipient5, amountWei: '1500000000000000001'),
      ),
      'payout and fee swapped': const ZchfTransfersDto(payout: _fee, fee: _payout),
      'a payout amount that is not a decimal': const ZchfTransfersDto(
        payout: ZchfTransferDto(recipient: _recipient100, amountWei: '0x42'),
        fee: _fee,
      ),
      'a payout amount with a leading zero': const ZchfTransfersDto(
        payout: ZchfTransferDto(recipient: _recipient100, amountWei: '01234500000000000000000'),
        fee: _fee,
      ),
      'a fee amount wider than 256 bits': ZchfTransfersDto(
        payout: _payout,
        fee: ZchfTransferDto(recipient: _recipient5, amountWei: (BigInt.one << 256).toString()),
      ),
      'a payout recipient that is not an address': const ZchfTransfersDto(
        payout: ZchfTransferDto(recipient: '0x1234', amountWei: '1234500000000000000000'),
        fee: _fee,
      ),
    };
    for (final entry in cases.entries) {
      test(entry.key, () {
        _expectRejected(
          caveats: _sellCaveats('boundSellWrapperAmount100'),
          kind: DelegationCaveatKind.brokerbotSell,
          amountWei: BigInt.from(100),
          transfers: entry.value,
          salt: _salt,
          testnet: false,
          now: _boundary,
        );
      });
    }

    test('another delegation salt', () {
      _expectRejected(
        caveats: _sellCaveats('boundSellWrapperAmount100'),
        kind: DelegationCaveatKind.brokerbotSell,
        amountWei: BigInt.from(100),
        transfers: _transfers,
        salt: _salt + 1,
        testnet: false,
        now: _boundary,
      );
    });
  });

  group('rejects a bound wrapper that loosens a ZCHF group', () {
    final saltTimesTwo = (BigInt.from(_salt) * BigInt.two).toRadixString(16).padLeft(64, '0');
    final payoutAmount = BigInt.parse(_payout.amountWei).toRadixString(16).padLeft(64, '0');
    final mutations = <String, (String, String)>{
      'the payout transfer as approve': ('a9059cbb', '095ea7b3'),
      'the payout on another token': (
        'b58e61c3098d85632df34eecfb899a1ed80921cb',
        'b58e61c3098d85632df34eecfb899a1ed80921ca',
      ),
      'another payout amount word': (
        payoutAmount,
        '${payoutAmount.substring(0, 63)}${payoutAmount.endsWith('0') ? '1' : '0'}',
      ),
      'the payout id of another delegation': (
        saltTimesTwo,
        '${saltTimesTwo.substring(0, 63)}${saltTimesTwo.endsWith('0') ? '2' : '0'}',
      ),
      'the once-only enforcer replaced by LimitedCalls': (
        'c8b5d93463c893401094cc70e66a206fb5987997',
        '04658b29f6b82ed55274221a06fc97d318e25416',
      ),
    };
    for (final entry in mutations.entries) {
      test(entry.key, () {
        final (from, to) = entry.value;
        _expectRejected(
          caveats: _withTerms(
            _sellCaveats('boundSellWrapperAmount100'),
            0,
            _mutateFirst(_vector('boundSellWrapperAmount100'), from, to),
          ),
          kind: DelegationCaveatKind.brokerbotSell,
          amountWei: BigInt.from(100),
          transfers: _transfers,
          salt: _salt,
          testnet: false,
          now: _boundary,
        );
      });
    }

    test('a fourth group', () {
      final terms = _vector('boundSellWrapperAmount100');
      _expectRejected(
        caveats: _withTerms(_sellCaveats('boundSellWrapperAmount100'), 0, '${terms}00'),
        kind: DelegationCaveatKind.brokerbotSell,
        amountWei: BigInt.from(100),
        transfers: _transfers,
        salt: _salt,
        testnet: false,
        now: _boundary,
      );
    });
  });

  test('rejects an empty caveat list', () {
    _expectRejected(
      caveats: <dynamic>[],
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects a non-map caveat', () {
    _expectRejected(
      caveats: <dynamic>['not-a-map'],
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects a caveat field that is not a string', () {
    _expectRejected(
      caveats: <dynamic>[
        <String, dynamic>{'enforcer': 1, 'terms': '0x'},
      ],
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects terms that are not 0x hex', () {
    _expectRejected(
      caveats: _withTerms(
        _transferCaveats('transferAmount100Recipient9f57'),
        0,
        '0xzz',
      ),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects an enforcer outside the pinned set', () {
    _expectRejected(
      caveats: _withEnforcer(
        _transferCaveats('transferAmount100Recipient9f57'),
        0,
        '0x1111111111111111111111111111111111111111',
      ),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects transfer caveats checked as a brokerbot sell', () {
    _expectRejected(
      caveats: _transferCaveats('transferAmount100Recipient9f57'),
      kind: DelegationCaveatKind.brokerbotSell,
      amountWei: BigInt.from(100),
      transfers: _transfers,
      salt: _salt,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects sell caveats checked as a token transfer', () {
    _expectRejected(
      caveats: _sellCaveats('boundSellWrapperAmount100'),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects a fourth caveat', () {
    final caveats = _transferCaveats('transferAmount100Recipient9f57');
    caveats.add(<String, dynamic>{
      'enforcer': _timestampEnforcer,
      'terms': _vector('timestamp'),
    });
    _expectRejected(
      caveats: caveats,
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects a transfer that is missing LimitedCalls', () {
    final caveats = _transferCaveats('transferAmount100Recipient9f57')..removeAt(1);
    _expectRejected(
      caveats: caveats,
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects an amount off by one', () {
    final terms = _vector('transferAmount100Recipient9f57');
    if (!terms.endsWith('64')) {
      throw StateError('amount-100 vector does not end in 0x64');
    }
    _expectRejected(
      caveats: _withTerms(
        _transferCaveats('transferAmount100Recipient9f57'),
        0,
        '${terms.substring(0, terms.length - 2)}65',
      ),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects a recipient whose last byte is flipped', () {
    _expectRejected(
      caveats: _withTerms(
        _transferCaveats('transferAmount100Recipient9f57'),
        0,
        _mutateHex(_vector('transferAmount100Recipient9f57'), '5f8d2d71', '5f8d2d70'),
      ),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects a flipped token byte', () {
    _expectRejected(
      caveats: _withTerms(
        _transferCaveats('transferAmount100Recipient9f57'),
        0,
        _mutateHex(_vector('transferAmount100Recipient9f57'), '553c7f9c', '543c7f9c'),
      ),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects a non-zero execution value', () {
    final from = 'b22a090b${'0' * 64}a9059cbb';
    final to = 'b22a090b${'0' * 62}01a9059cbb';
    _expectRejected(
      caveats: _withTerms(
        _transferCaveats('transferAmount100Recipient9f57'),
        0,
        _mutateHex(_vector('transferAmount100Recipient9f57'), from, to),
      ),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects a flipped brokerbot byte', () {
    _expectRejected(
      caveats: _withTerms(
        _sellCaveats('boundSellWrapperAmount100'),
        0,
        _mutateHex(
          _vector('boundSellWrapperAmount100'),
          'cff32c60b87296b8c0c12980de685bed6cb9dd6d',
          'cff32c60b87296b8c0c12980de685bed6cb9dd6c',
        ),
      ),
      kind: DelegationCaveatKind.brokerbotSell,
      amountWei: BigInt.from(100),
      transfers: _transfers,
      salt: _salt,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects a flipped byte in the fee ZCHF token', () {
    final terms = _vector('boundSellWrapperAmount100').toLowerCase();
    const zchf = 'b58e61c3098d85632df34eecfb899a1ed80921cb';
    final last = terms.lastIndexOf(zchf);
    _expectRejected(
      caveats: _withTerms(
        _sellCaveats('boundSellWrapperAmount100'),
        0,
        terms.replaceRange(last, last + zchf.length, 'b58e61c3098d85632df34eecfb899a1ed80921ca'),
      ),
      kind: DelegationCaveatKind.brokerbotSell,
      amountWei: BigInt.from(100),
      transfers: _transfers,
      salt: _salt,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects non-empty transferAndCall bytes', () {
    final brokerbot = 'cff32c60b87296b8c0c12980de685bed6cb9dd6d';
    final amount = '${'0' * 62}64';
    final word96 = '${'0' * 62}60';
    final word0 = '0' * 64;
    final word1 = '${'0' * 63}1';
    _expectRejected(
      caveats: _withTerms(
        _sellCaveats('boundSellWrapperAmount100'),
        0,
        _mutateHex(
          _vector('boundSellWrapperAmount100'),
          '$brokerbot$amount$word96$word0',
          '$brokerbot$amount$word96$word1',
        ),
      ),
      kind: DelegationCaveatKind.brokerbotSell,
      amountWei: BigInt.from(100),
      transfers: _transfers,
      salt: _salt,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects the mainnet sell wrapper on testnet', () {
    _expectRejected(
      caveats: _sellCaveats('boundSellWrapperAmount100'),
      kind: DelegationCaveatKind.brokerbotSell,
      amountWei: BigInt.from(100),
      transfers: _transfers,
      salt: _salt,
      testnet: true,
      now: _boundary,
    );
  });

  test('rejects a bound sell for another share amount', () {
    _expectRejected(
      caveats: _sellCaveats('boundSellWrapperAmount100'),
      kind: DelegationCaveatKind.brokerbotSell,
      amountWei: BigInt.from(101),
      transfers: _transfers,
      salt: _salt,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects a bound sell whose timestamp runs longer than 1800 seconds', () {
    _expectRejected(
      caveats: _sellCaveats('boundSellWrapperAmount100'),
      kind: DelegationCaveatKind.brokerbotSell,
      amountWei: BigInt.from(100),
      transfers: _transfers,
      salt: _salt,
      testnet: false,
      now: DateTime.fromMillisecondsSinceEpoch(1699999999 * 1000, isUtc: true),
    );
  });

  test('rejects a timestamp with no upper bound', () {
    _expectRejected(
      caveats: _withTerms(
        _transferCaveats('transferAmount100Recipient9f57'),
        2,
        '0x${'0' * 64}',
      ),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects a timestamp 1801 seconds ahead', () {
    _expectRejected(
      caveats: _transferCaveats('transferAmount100Recipient9f57'),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: DateTime.fromMillisecondsSinceEpoch(1699999999 * 1000, isUtc: true),
    );
  });

  test('rejects a negative amount', () {
    _expectRejected(
      caveats: _transferCaveats('transferAmount100Recipient9f57'),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(-1),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects an amount wider than 256 bits', () {
    _expectRejected(
      caveats: _transferCaveats('transferAmount100Recipient9f57'),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.one << 256,
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects a transfer without a recipient', () {
    _expectRejected(
      caveats: _transferCaveats('transferAmount100Recipient9f57'),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects transfer caveats in the wrong order', () {
    _expectRejected(
      caveats: _withEnforcer(
        _transferCaveats('transferAmount100Recipient9f57'),
        0,
        _timestampEnforcer,
      ),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects LimitedCalls that is not one', () {
    _expectRejected(
      caveats: _withTerms(
        _transferCaveats('transferAmount100Recipient9f57'),
        1,
        '0x${'0' * 62}02',
      ),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects two sell caveats that are not the wrapper and a timestamp', () {
    final caveats = _transferCaveats('transferAmount100Recipient9f57')..removeLast();
    _expectRejected(
      caveats: caveats,
      kind: DelegationCaveatKind.brokerbotSell,
      amountWei: BigInt.from(100),
      transfers: _transfers,
      salt: _salt,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects timestamp terms that are not 32 bytes', () {
    _expectRejected(
      caveats: _withTerms(
        _transferCaveats('transferAmount100Recipient9f57'),
        2,
        '0x01',
      ),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects a timestamp whose validAfter is not zero', () {
    _expectRejected(
      caveats: _withTerms(
        _transferCaveats('transferAmount100Recipient9f57'),
        2,
        '0x01${'0' * 62}',
      ),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('rejects a token address that is not 20 bytes', () {
    _expectRejected(
      caveats: _transferCaveats('transferAmount100Recipient9f57'),
      kind: DelegationCaveatKind.tokenTransfer,
      tokenAddress: '0x1234',
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });

  test('reads the clock when no instant is passed', () {
    _expectRejected(
      caveats: <dynamic>[],
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: null,
    );
  });

  test('rejects empty hex terms', () {
    _expectRejected(
      caveats: _withTerms(
        _transferCaveats('transferAmount100Recipient9f57'),
        0,
        '0x',
      ),
      kind: DelegationCaveatKind.tokenTransfer,
      amountWei: BigInt.from(100),
      recipient: _recipient100,
      testnet: false,
      now: _boundary,
    );
  });
}
