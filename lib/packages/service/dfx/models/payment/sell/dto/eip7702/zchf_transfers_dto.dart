/// One ZCHF transfer that a sell or pay delegation allows: exactly
/// [amountWei] to [recipient], once.
class ZchfTransferDto {
  final String recipient;

  /// Decimal string of the amount in ZCHF base units.
  final String amountWei;

  const ZchfTransferDto({required this.recipient, required this.amountWei});

  factory ZchfTransferDto.fromJson(Map<String, dynamic> json) {
    return ZchfTransferDto(
      recipient: json['recipient'] as String,
      amountWei: json['amountWei'] as String,
    );
  }

  Map<String, dynamic> toJson() => {'recipient': recipient, 'amountWei': amountWei};
}

/// The two ZCHF transfers after the share sale: [payout] to the order's
/// recipient and [fee] to the relayer.
class ZchfTransfersDto {
  final ZchfTransferDto payout;
  final ZchfTransferDto fee;

  const ZchfTransfersDto({required this.payout, required this.fee});

  factory ZchfTransfersDto.fromJson(Map<String, dynamic> json) {
    return ZchfTransfersDto(
      payout: ZchfTransferDto.fromJson(json['payout'] as Map<String, dynamic>),
      fee: ZchfTransferDto.fromJson(json['fee'] as Map<String, dynamic>),
    );
  }

  Map<String, dynamic> toJson() => {'payout': payout.toJson(), 'fee': fee.toJson()};
}
