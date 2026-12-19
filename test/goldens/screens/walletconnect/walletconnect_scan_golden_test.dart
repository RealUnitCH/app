import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/screens/walletconnect/cubits/walletconnect_scan/walletconnect_scan_cubit.dart';
import 'package:realunit_wallet/screens/walletconnect/walletconnect_scan_page.dart';

import '../../../helper/helper.dart';

class _MockWalletConnectScanCubit extends MockCubit<WalletConnectScanState>
    implements WalletConnectScanCubit {}

void main() {
  late _MockWalletConnectScanCubit scanCubit;

  setUp(() {
    // The QR scanner is camera-coupled (mobile_scanner); the live camera
    // carries the `@no-integration-test` note on walletconnect_scan_page.dart.
    // Camera permission is granted and the camera is still starting, so the
    // page shows its scanning placeholder. Without the granted permission the
    // stub answers "denied" and the picture would be the permission message
    // of `walletconnect_scan_page_camera_permission_denied`.
    stubMobileScannerChannel();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
      (call) async => switch (call.method) {
        'state' => 1,
        'start' => await Completer<Object?>().future,
        _ => null,
      },
    );
    scanCubit = _MockWalletConnectScanCubit();
    when(() => scanCubit.state).thenReturn(const WalletConnectScanScanning());
  });

  group('$WalletConnectScanView', () {
    goldenTest(
      'scanning state with camera preview placeholder',
      fileName: 'walletconnect_scan_page_scanning',
      constraints: phoneConstraints,
      // The camera never starts headlessly, so pumpAndSettle would wait for a
      // settle that never comes; a fixed pump captures the placeholder.
      pumpBeforeTest: (tester) async {
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      },
      builder: () => wrapForGolden(
        BlocProvider<WalletConnectScanCubit>.value(
          value: scanCubit,
          child: const WalletConnectScanView(),
        ),
      ),
    );
  });
}
