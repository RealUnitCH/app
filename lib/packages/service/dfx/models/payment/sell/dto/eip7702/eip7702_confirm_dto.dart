import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/dto/eip7702/zchf_transfers_dto.dart';

class Eip7702DelegationDto {
  final String delegate;
  final String delegator;
  final String authority;
  final String salt;
  final String signature;

  Eip7702DelegationDto({
    required this.delegate,
    required this.delegator,
    required this.authority,
    required this.salt,
    required this.signature,
  });

  Map<String, dynamic> toJson() {
    return {
      'delegate': delegate,
      'delegator': delegator,
      'authority': authority,
      'salt': salt,
      'signature': signature,
    };
  }
}

class Eip7702AuthorizationDto {
  final dynamic chainId; // number or string
  final String address;
  final dynamic nonce; // number or string
  final String r;
  final String s;
  final int yParity;

  Eip7702AuthorizationDto({
    required this.chainId,
    required this.address,
    required this.nonce,
    required this.r,
    required this.s,
    required this.yParity,
  });

  Map<String, dynamic> toJson() {
    return {
      'chainId': chainId,
      'address': address,
      'nonce': nonce,
      'r': r,
      's': s,
      'yParity': yParity,
    };
  }
}

class Eip7702ConfirmDto {
  final Eip7702DelegationDto delegation;
  final Eip7702AuthorizationDto authorization;

  /// The ZCHF transfers the signed delegation allows, sent back unchanged.
  final ZchfTransfersDto? transfers;

  Eip7702ConfirmDto({
    required this.delegation,
    required this.authorization,
    this.transfers,
  });

  Map<String, dynamic> toJson() {
    final transfers = this.transfers;
    return {
      'delegation': delegation.toJson(),
      'authorization': authorization.toJson(),
      if (transfers != null) 'transfers': transfers.toJson(),
    };
  }
}
