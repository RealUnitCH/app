import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_uri.dart';

part 'walletconnect_scan_state.dart';

/// Decodes a scanned QR into a WalletConnect pairing URI. Pure decode — no
/// network. The view advances to the session page on
/// [WalletConnectScanDecoded]; any other code keeps the scanner open with an
/// error.
class WalletConnectScanCubit extends Cubit<WalletConnectScanState> {
  WalletConnectScanCubit() : super(const WalletConnectScanScanning());

  /// Called once per camera frame that shows a barcode. Ignores further
  /// detections while a decoded pairing is held; the page re-arms through
  /// `pushThenRearm`, never in the same listener turn as the push.
  void onCodeDetected(String raw) {
    if (state is WalletConnectScanDecoded) return;
    final uri = WalletConnectUri.extractPairingUri(raw);
    if (uri == null) {
      emit(const WalletConnectScanInvalid());
      return;
    }
    emit(WalletConnectScanDecoded(uri));
  }

  void reset() => emit(const WalletConnectScanScanning());
}
