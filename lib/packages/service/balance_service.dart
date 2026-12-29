import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:realunit_wallet/models/asset.dart';
import 'package:realunit_wallet/models/balance.dart';
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/repository/balance_repository.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/dfx/models/account/dto/real_unit_account_balance_dto.dart';

class BalanceService {
  static const _balancePath = '/v1/realunit/account';
  String get _host => _appStore.apiConfig.apiHost;

  final BalanceRepository _balanceRepository;
  final AppStore _appStore;

  BalanceService(BalanceRepository balanceRepository, AppStore appStore)
    : _balanceRepository = balanceRepository,
      _appStore = appStore;

  Timer? _syncTimer;

  // Latched once the account endpoint 404s (wallet has no RealUnit account yet)
  // so the 10s poll stops re-hitting it. Only periodic ticks are gated: direct
  // updateBalance calls (eager fetch, app resume) always probe, and a 200
  // un-latches the flag so polling resumes once the account exists.
  bool _accountMissing = false;

  // Bumped on every startSync. updateBalance captures the generation at call
  // time and only writes _accountMissing while it is still current. This keeps
  // a response from a probe issued *before* the latest bump from clobbering
  // a fresh reset: the eager probe of startSync could otherwise re-latch the
  // flag with a late 404 right after startSync cleared it and silently gate
  // the just-armed poll. It also covers a slow out-of-order straggler and a
  // probe for a previous wallet address, both of which must not flip the gate
  // of the current sync.
  int _syncGeneration = 0;

  // Lower-cased addresses of deleted wallets. For these, neither the poll nor
  // a direct updateBalance call (app resume) requests or stores a balance, and
  // a response that arrives after the stop is dropped. Only a startSync for
  // the same address (the wallet is imported again) lifts it; starting another
  // wallet leaves the stop in place.
  final Set<String> _stoppedAddresses = {};

  /// Fetches the balance of [address] at once and then every 10 seconds.
  ///
  /// The order matters: the stop of a deleted wallet with the same address is
  /// lifted first, so the eager fetch is not skipped; the eager fetch is fired
  /// before the generation bump, so its 404 cannot latch the gate of the poll
  /// armed here.
  void startSync(String address) {
    cancelSync();

    _stoppedAddresses.remove(address.toLowerCase());
    unawaited(updateBalance(address));
    _accountMissing = false;
    _syncGeneration++;
    _syncTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_accountMissing) return;
      unawaited(updateBalance(address));
    });
  }

  void cancelSync() => _syncTimer?.cancel();

  /// Ends the balance sync of [address] for good, for a wallet that is being
  /// deleted. Unlike [cancelSync] (app paused), it also blocks direct
  /// [updateBalance] calls for that address until [startSync] runs for it
  /// again.
  void stopSync(String address) {
    cancelSync();
    _syncGeneration++;
    _stoppedAddresses.add(address.toLowerCase());
  }

  bool _isStopped(String address) => _stoppedAddresses.contains(address.toLowerCase());

  Future<void> updateBalance(String address) async {
    if (_isStopped(address)) return;
    final generation = _syncGeneration;
    try {
      final uri = buildUri(_host, '$_balancePath/$address');

      final response = await _appStore.httpClient.get(uri);
      if (_isStopped(address)) return;

      if (response.statusCode == 200) {
        if (generation == _syncGeneration) _accountMissing = false;

        final balanceString = RealUnitAccountBalanceDto.fromJson(
          jsonDecode(response.body) as Map<String, dynamic>,
        ).balance;

        if (balanceString != null) {
          final balanceValue = BigInt.parse(balanceString);

          await _balanceRepository.saveBalance(
            Balance(
              chainId: _appStore.apiConfig.asset.chainId,
              contractAddress: _appStore.apiConfig.asset.address,
              walletAddress: address,
              balance: balanceValue,
              asset: _appStore.apiConfig.asset,
            ),
          );
        }
      } else if (response.statusCode == 404) {
        if (generation == _syncGeneration) _accountMissing = true;
      }
    } catch (e) {
      developer.log('Failed to update RealUnit balance: $e');
    }
  }

  /// The share count just parsed from the account endpoint. A 404 is a fresh
  /// zero and must not reuse a cached row. Every other failure throws.
  Future<int> freshShareBalance(String address) async {
    final uri = buildUri(_host, '$_balancePath/$address');
    final response = await _appStore.httpClient.get(uri);

    if (response.statusCode == 200) {
      final balanceString = RealUnitAccountBalanceDto.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      ).balance;
      if (balanceString == null) {
        throw const FormatException('Account response has no balance');
      }
      final balanceValue = BigInt.parse(balanceString);
      await _balanceRepository.saveBalance(
        Balance(
          chainId: _appStore.apiConfig.asset.chainId,
          contractAddress: _appStore.apiConfig.asset.address,
          walletAddress: address,
          balance: balanceValue,
          asset: _appStore.apiConfig.asset,
        ),
      );
      return balanceValue.toInt();
    }
    if (response.statusCode == 404) {
      return 0;
    }
    throw Exception('Unexpected account status ${response.statusCode}');
  }

  Future<Balance?> getBalance(Asset asset, String address) =>
      _balanceRepository.getBalance(asset, address);
}
