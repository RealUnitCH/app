part of 'move_balance_cubit.dart';

enum MoveBalanceDirection { softwareToBitbox, bitboxToSoftware }

enum MoveBalanceFailureReason {
  walletsMissing,
  softwareEmpty,
  bitboxEmpty,
  feeExceedsBalance,
  noQuote,
  quoteMismatch,
}

sealed class MoveBalanceState extends Equatable {
  const MoveBalanceState();

  @override
  List<Object?> get props => [];
}

class MoveBalanceLoading extends MoveBalanceState {
  const MoveBalanceLoading();
}

class MoveBalanceInitial extends MoveBalanceState {
  final int softwareBalance;
  final int bitboxBalance;

  const MoveBalanceInitial({
    required this.softwareBalance,
    required this.bitboxBalance,
  });

  @override
  List<Object?> get props => [softwareBalance, bitboxBalance];
}

class MoveBalanceQuoteReady extends MoveBalanceState {
  final MoveBalanceDirection direction;

  /// The address the shares go to, shown so the user can compare it with
  /// the address the BitBox displays before confirming there.
  final String recipient;
  final int amount;
  final int networkFeeRealu;
  final bool ethPaysGas;
  final int softwareBalance;
  final int bitboxBalance;

  const MoveBalanceQuoteReady({
    required this.direction,
    required this.recipient,
    required this.amount,
    required this.networkFeeRealu,
    required this.ethPaysGas,
    required this.softwareBalance,
    required this.bitboxBalance,
  });

  @override
  List<Object?> get props => [
    direction,
    recipient,
    amount,
    networkFeeRealu,
    ethPaysGas,
    softwareBalance,
    bitboxBalance,
  ];
}

/// The move is being sent. For [MoveBalanceDirection.bitboxToSoftware] the
/// BitBox asks the user to confirm the transaction on the device meanwhile.
class MoveBalanceConfirming extends MoveBalanceState {
  final MoveBalanceDirection direction;

  const MoveBalanceConfirming(this.direction);

  @override
  List<Object?> get props => [direction];
}

class MoveBalanceSuccess extends MoveBalanceState {
  final MoveBalanceDirection direction;

  const MoveBalanceSuccess(this.direction);

  @override
  List<Object?> get props => [direction];
}

class MoveBalanceDisconnected extends MoveBalanceState {
  const MoveBalanceDisconnected();
}

class MoveBalanceNeedEth extends MoveBalanceState {
  final String message;

  const MoveBalanceNeedEth(this.message);

  @override
  List<Object?> get props => [message];
}

class MoveBalanceRegistrationRequired extends MoveBalanceState {
  final String message;

  const MoveBalanceRegistrationRequired(this.message);

  @override
  List<Object?> get props => [message];
}

class MoveBalanceFailure extends MoveBalanceState {
  final String message;
  final bool canRetry;
  final MoveBalanceFailureReason? reason;
  final MoveBalanceDirection? direction;

  const MoveBalanceFailure(
    this.message, {
    this.canRetry = false,
    this.reason,
    this.direction,
  });

  @override
  List<Object?> get props => [message, canRetry, reason, direction];
}
