import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/repository/balance_repository.dart';
import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/repository/wallet_repository.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/dfx/api_client.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_hardware_transfer_service.dart';
import 'package:realunit_wallet/setup/di.dart';

class _MockAppStore extends Mock implements AppStore {}

class _MockBalanceRepository extends Mock implements BalanceRepository {}

class _MockSettingsRepository extends Mock implements SettingsRepository {}

class _MockWalletRepository extends Mock implements WalletRepository {}

void main() {
  // The move from the BitBox to the software wallet resolves its backend
  // client through `setupServices()`:
  //   () => RealUnitHardwareTransferService(getIt<AppStore>(), getIt<WalletService>())
  // The leaf mocks are the ones `di_pay_transfer_service_test.dart` registers:
  // resolving the factory pulls the lazy `WalletService`, whose dependencies
  // bottom out at these, and none of them does I/O on construction.
  setUp(() {
    getIt.reset();
    final appStore = _MockAppStore();
    when(() => appStore.httpClient).thenReturn(RealUnitApiClient());
    getIt.registerSingleton<AppStore>(appStore);
    getIt.registerSingleton<BalanceRepository>(_MockBalanceRepository());
    getIt.registerSingleton<SettingsRepository>(_MockSettingsRepository());
    getIt.registerSingleton<WalletRepository>(_MockWalletRepository());
  });

  tearDown(() => getIt.reset());

  test('setupServices registers a resolvable RealUnitHardwareTransferService factory', () {
    setupServices();

    expect(getIt.isRegistered<RealUnitHardwareTransferService>(), isTrue);

    final service = getIt<RealUnitHardwareTransferService>();
    expect(service, isA<RealUnitHardwareTransferService>());
    expect(identical(service, getIt<RealUnitHardwareTransferService>()), isFalse);
  });
}
