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

  /// Decimal string of the quoted brokerbot proceeds in ZCHF base units. Sent
  /// by the API with the quote; not part of the confirm.
  final String? proceedsWei;

  const ZchfTransfersDto({required this.payout, required this.fee, this.proceedsWei});

  factory ZchfTransfersDto.fromJson(Map<String, dynamic> json) {
    return ZchfTransfersDto(
      payout: ZchfTransferDto.fromJson(json['payout'] as Map<String, dynamic>),
      fee: ZchfTransferDto.fromJson(json['fee'] as Map<String, dynamic>),
      proceedsWei: json['proceedsWei'] as String?,
    );
  }

  /// The signed transfers the confirm sends back.
  Map<String, dynamic> toJson() => {'payout': payout.toJson(), 'fee': fee.toJson()};
}
