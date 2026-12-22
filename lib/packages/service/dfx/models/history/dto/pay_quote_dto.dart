import 'dart:convert';

class PayQuoteDto {
  final String? merchantName;
  final double billChf;
  final double shares;
  final double proceedsChf;

  /// Null when the confirmation quote carried no network fee. A fee of 0 is
  /// a fee the confirmation showed.
  final double? feeChf;
  final double? feeRealu;

  /// The euro figures the confirmation showed when the user chose euro. Null
  /// when the quote had none, and on a booking stored before they were kept.
  final double? billEur;
  final double? feeEur;
  final double? roundingEur;
  final double? totalEur;

  const PayQuoteDto({
    required this.merchantName,
    required this.billChf,
    required this.shares,
    required this.proceedsChf,
    required this.feeChf,
    required this.feeRealu,
    this.billEur,
    this.feeEur,
    this.roundingEur,
    this.totalEur,
  });

  bool get hasFee => feeChf != null || feeRealu != null;

  /// True when an on-chain [amount] of an asset with [decimals] is exactly the
  /// quoted shares.
  bool matchesAmount(BigInt amount, int decimals) =>
      amount / BigInt.from(10).pow(decimals) == shares;

  bool get hasEur => billEur != null && feeEur != null && roundingEur != null && totalEur != null;

  String encode() {
    final payload = <String, Object>{'kind': 'payQuote'};
    final name = merchantName;
    if (name != null && name.trim().isNotEmpty) {
      payload['merchantName'] = name;
    }
    payload['billChf'] = billChf;
    payload['shares'] = shares;
    payload['proceedsChf'] = proceedsChf;
    final chf = feeChf;
    if (chf != null) payload['feeChf'] = chf;
    final realu = feeRealu;
    if (realu != null) payload['feeRealu'] = realu;
    if (hasEur) {
      payload['billEur'] = billEur!;
      payload['feeEur'] = feeEur!;
      payload['roundingEur'] = roundingEur!;
      payload['totalEur'] = totalEur!;
    }
    return jsonEncode(payload);
  }

  factory PayQuoteDto.fromJson(Map<String, dynamic> json) {
    final kind = json['kind'] as String?;
    if (kind != null && kind != 'payQuote') {
      throw const FormatException();
    }
    return PayQuoteDto(
      merchantName: json['merchantName'] as String?,
      billChf: _finite(json['billChf'] as num),
      shares: _finite(json['shares'] as num),
      proceedsChf: _finite(json['proceedsChf'] as num),
      feeChf: _finiteOrNull(json['feeChf'] as num?),
      feeRealu: _finiteOrNull(json['feeRealu'] as num?),
      billEur: _finiteOrNull(json['billEur'] as num?),
      feeEur: _finiteOrNull(json['feeEur'] as num?),
      roundingEur: _finiteOrNull(json['roundingEur'] as num?),
      totalEur: _finiteOrNull(json['totalEur'] as num?),
    );
  }

  static double? _finiteOrNull(num? value) => value == null ? null : _finite(value);

  /// A stored booking is a JSON string and must name `payQuote`.
  static PayQuoteDto? tryParse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final json = Map<String, dynamic>.from(decoded);
      final kind = json['kind'] as String?;
      if (kind != 'payQuote') return null;
      return PayQuoteDto.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  static double _finite(num value) {
    final asDouble = value.toDouble();
    if (!asDouble.isFinite) {
      throw const FormatException();
    }
    return asDouble;
  }
}
