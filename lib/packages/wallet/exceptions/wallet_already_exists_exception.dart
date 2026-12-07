/// Raised by a wallet setup step (restore, commit of a created wallet, first
/// BitBox pairing) while a current wallet is already stored on the device.
///
/// The usual cause is an earlier setup of this device that stored its wallet
/// and was interrupted before the app took it over. The setup screens then
/// let `HomeBloc` take over the stored wallet (`CheckWalletExistsEvent`)
/// instead of creating a second one.
class WalletAlreadyExistsException implements Exception {
  const WalletAlreadyExistsException();

  @override
  String toString() => 'A wallet is already set up on this device';
}
