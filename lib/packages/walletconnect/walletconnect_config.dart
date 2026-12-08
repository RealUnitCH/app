abstract final class WalletConnectConfig {
  static const projectId = String.fromEnvironment(
    'WALLETCONNECT_PROJECT_ID',
    defaultValue: 'e1c63d938472e3e0d0ec1fd2669e7271',
  );

  static const metadataName = 'RealUnit Wallet';
  static const metadataUrl = 'https://realunit.app';
  static const redirectNative = 'realunit-wallet://wc';

  /// Ethereum mainnet and Sepolia, the only chains a session offers and the
  /// only chains a request or a chain switch may name.
  static const chainIds = [1, 11155111];

  /// `personal_sign` is the only signing method; the others answer without a
  /// signature.
  static const methods = <String>[
    'personal_sign',
    'wallet_switchEthereumChain',
    'eth_chainId',
    'eth_accounts',
    'eth_requestAccounts',
  ];
  static const events = <String>['chainChanged', 'accountsChanged'];
}
