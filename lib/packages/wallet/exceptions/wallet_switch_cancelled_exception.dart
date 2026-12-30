/// Thrown by `WalletService.switchCurrentWallet` when its caller withdrew the
/// switch before the new current wallet was stored (for example after the
/// caller's wait timed out). Nothing was stored; the current wallet stays.
class WalletSwitchCancelledException implements Exception {
  const WalletSwitchCancelledException();

  @override
  String toString() => 'The wallet switch was cancelled before it was stored';
}
