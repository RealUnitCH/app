import 'package:bitbox_flutter/bitbox_flutter.dart' as sdk;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/screens/hardware_connect_bitbox/connect_bitbox_page.dart';
import 'package:realunit_wallet/setup/di.dart';

class _MockBitboxService extends Mock implements BitboxService {}

class _MockWalletService extends Mock implements WalletService {}

class _MockDfxKycService extends Mock implements DfxKycService {}

/// Registers what the real [ConnectBitboxPage] of `showBitboxReconnectSheet`
/// reads from getIt. No device is found, so the sheet stays in its idle
/// scanning state until a test closes it with [closeBitboxReconnectSheet].
void registerBitboxReconnectSheetDependencies() {
  final bitboxService = _MockBitboxService();
  when(bitboxService.getAllUsbDevices).thenAnswer((_) async => <sdk.BitboxDevice>[]);
  when(bitboxService.startScan).thenAnswer((_) async => false);
  getIt
    ..registerSingleton<BitboxService>(bitboxService)
    ..registerSingleton<WalletService>(_MockWalletService())
    ..registerSingleton<DfxKycService>(_MockDfxKycService());
}

/// Closes the open reconnect sheet the way the user leaves it: with `true`
/// once the BitBox is linked again (what `ConnectBitboxView.onFinish` pops),
/// or without a result when the sheet is dismissed. Closing it also disposes
/// the sheet's cubit and its scan timer.
Future<void> closeBitboxReconnectSheet(WidgetTester tester, {required bool connected}) async {
  expect(find.byType(ConnectBitboxPage), findsOneWidget);
  final navigator = Navigator.of(tester.element(find.byType(ConnectBitboxPage)));
  connected ? navigator.pop(true) : navigator.pop();
  await tester.pumpAndSettle();
}
