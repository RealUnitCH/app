part of 'walletconnect_scan_cubit.dart';

sealed class WalletConnectScanState extends Equatable {
  const WalletConnectScanState();

  @override
  List<Object?> get props => [];
}

class WalletConnectScanScanning extends WalletConnectScanState {
  const WalletConnectScanScanning();
}

class WalletConnectScanInvalid extends WalletConnectScanState {
  const WalletConnectScanInvalid();
}

class WalletConnectScanDecoded extends WalletConnectScanState {
  final String uri;

  const WalletConnectScanDecoded(this.uri);

  @override
  List<Object?> get props => [uri];
}
