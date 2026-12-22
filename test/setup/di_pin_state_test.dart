import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:realunit_wallet/setup/di.dart';
import 'package:realunit_wallet/setup/startup/wallet_wipe.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockFlutterSecureStorage extends Mock implements FlutterSecureStorage {}

class _MockWalletService extends Mock implements WalletService {}

const _pinCredentialKey = 'pin.credential';
const _wipePendingKey = 'wallet.wipePending';

// The start-up step that reads the PIN state first completes a wallet wipe an
// earlier run did not finish, and setupBlocs runs it before HomeBloc reads the
// wallet.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, String> stored;
  late bool walletPresent;
  late _MockWalletService walletService;
  late SecureStorage secureStorage;
  late WalletWipeService walletWipe;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'currentWalletId': 1, 'termsAccepted': true});
    final settings = SettingsRepository(await SharedPreferences.getInstance());

    stored = {_pinCredentialKey: 'aa:bb'};
    final storage = _MockFlutterSecureStorage();
    when(() => storage.read(key: any(named: 'key'))).thenAnswer(
      (invocation) async => stored[invocation.namedArguments[#key] as String],
    );
    when(
      () => storage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    ).thenAnswer((invocation) async {
      stored[invocation.namedArguments[#key] as String] =
          invocation.namedArguments[#value] as String;
    });
    when(() => storage.delete(key: any(named: 'key'))).thenAnswer((invocation) async {
      stored.remove(invocation.namedArguments[#key] as String);
    });
    secureStorage = SecureStorage.withStorage(storage);

    walletPresent = true;
    walletService = _MockWalletService();
    when(() => walletService.hasWallet()).thenAnswer((_) => walletPresent);
    when(
      () => walletService.deleteCurrentWallet(hardwareWalletEntries: false),
    ).thenAnswer((_) async {
      walletPresent = false;
      return null;
    });
    when(() => walletService.discardOrphanedSeedKeys()).thenAnswer((_) async => false);
    when(() => walletService.clearSeedKeysWithoutSeedWallet()).thenAnswer((_) async => false);
    when(() => walletService.hasOrphanedSeedKeys()).thenAnswer((_) async => false);
    walletWipe = WalletWipeService(secureStorage, walletService, settings);
  });

  group('createPinAuthCubit', () {
    test('finishes an unfinished wipe before it reads the PIN state', () async {
      stored[_wipePendingKey] = 'true';

      final cubit = await createPinAuthCubit(secureStorage, walletWipe);
      addTearDown(cubit.close);

      expect(walletPresent, isFalse);
      expect(cubit.state.isPinSetup, isFalse);
      expect(stored.containsKey(_pinCredentialKey), isFalse);
      expect(stored.containsKey(_wipePendingKey), isFalse);
    });

    test('a wallet left without its PIN by a wipe does not start', () async {
      stored
        ..remove(_pinCredentialKey)
        ..[_wipePendingKey] = 'true';

      final cubit = await createPinAuthCubit(secureStorage, walletWipe);
      addTearDown(cubit.close);

      expect(walletPresent, isFalse);
      expect(cubit.state.isPinSetup, isFalse);
    });

    test('without an unfinished wipe it reads the stored PIN', () async {
      final cubit = await createPinAuthCubit(secureStorage, walletWipe);
      addTearDown(cubit.close);

      expect(walletPresent, isTrue);
      expect(cubit.state.isPinSetup, isTrue);
      expect(cubit.state.isPinVerified, isFalse);
    });
  });

  test('setupBlocs creates the PIN state before HomeBloc reads the wallet', () {
    final source = File('lib/setup/di.dart').readAsStringSync();
    final start = source.indexOf('Future<void> setupBlocs() async {');
    expect(start, isNot(-1));
    final body = source.substring(start);

    final pinState = body.indexOf('createPinAuthCubit(');
    final homeBloc = body.indexOf('HomeBloc(');
    expect(pinState, isNot(-1), reason: 'setupBlocs must call createPinAuthCubit');
    expect(homeBloc, isNot(-1));
    expect(pinState, lessThan(homeBloc));
    expect(body.indexOf('PinAuthCubit(getIt'), -1, reason: 'no second PinAuthCubit');
  });
}
