import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/screens/hardware_connect_bitbox/bitbox_address_recovery_page.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/widgets/buttons/app_filled_button.dart';

import '../../helper/helper.dart';

class _MockBitboxService extends Mock implements BitboxService {}

class _MockWalletService extends Mock implements WalletService {}

class _MockKycService extends Mock implements DfxKycService {}

void main() {
  late MockHomeBloc homeBloc;

  setUpAll(() => registerFallbackValue(const DeleteCurrentWalletEvent()));

  setUp(() {
    homeBloc = MockHomeBloc();
    final bitbox = _MockBitboxService();
    when(() => bitbox.startScan()).thenAnswer((_) async => true);
    when(() => bitbox.getAllUsbDevices()).thenAnswer((_) async => []);
    when(() => homeBloc.state).thenReturn(
      const HomeState(hasWallet: true, bitboxAddressRecoveryNeeded: true),
    );
    GetIt.instance
      ..registerSingleton<BitboxService>(bitbox)
      ..registerSingleton<WalletService>(_MockWalletService())
      ..registerSingleton<DfxKycService>(_MockKycService())
      ..registerSingleton<HomeBloc>(homeBloc);
  });

  tearDown(() => GetIt.instance.reset());

  testWidgets('cancel asks HomeBloc to discard only an unrecoverable BitBox wallet', (
    tester,
  ) async {
    await tester.pumpApp(const BitboxAddressRecoveryPage());
    await tester.pump(const Duration(milliseconds: 100));

    // The not-connected state shows a single button: cancel.
    await tester.tap(find.byType(AppFilledButton).last);
    await tester.pump();

    final sent = verify(() => homeBloc.add(captureAny())).captured;
    expect(sent, [const DiscardUnrecoverableBitboxWalletEvent()]);

    await tester.pumpWidget(const SizedBox());
  });
}
