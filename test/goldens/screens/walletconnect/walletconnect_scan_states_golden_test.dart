import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/screens/walletconnect/cubits/walletconnect_scan/walletconnect_scan_cubit.dart';
import 'package:realunit_wallet/screens/walletconnect/walletconnect_scan_page.dart';

import '../../../helper/helper.dart';

class _MockWalletConnectScanCubit extends MockCubit<WalletConnectScanState>
    implements WalletConnectScanCubit {}

void _stubCamera(Future<Object?> Function() start) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
    (call) async => switch (call.method) {
      'state' => 1,
      'start' => await start(),
      _ => null,
    },
  );
}

// Camera permission is granted and the camera is still starting, so the page
// keeps its placeholder under the SnackBar.
void _stubCameraStarting() => _stubCamera(() => Completer<Object?>().future);

// Camera permission is granted, but the camera does not start: `start`
// answers without a view configuration, which mobile_scanner reports as a
// generic error.
void _stubCameraUnavailable() => _stubCamera(() async => null);

void main() {
  // `walletconnect_scan_page_scanning` lives in
  // `walletconnect_scan_golden_test.dart`. This file adds the scan page's
  // error surfaces: the invalid-code SnackBar and the two camera messages.
  late _MockWalletConnectScanCubit scanCubit;

  setUp(() {
    stubMobileScannerChannel();
    scanCubit = _MockWalletConnectScanCubit();
    when(() => scanCubit.state).thenReturn(const WalletConnectScanScanning());
  });

  Widget buildSubject() => wrapForGolden(
    BlocProvider<WalletConnectScanCubit>.value(
      value: scanCubit,
      child: const WalletConnectScanView(),
    ),
  );

  // The scanner never reaches a settled frame headlessly, so every state is
  // pumped for a fixed time instead of pumpAndSettle.
  Future<void> pumpScanner(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  group('$WalletConnectScanView', () {
    goldenTest(
      'invalid code SnackBar (red)',
      fileName: 'walletconnect_scan_page_invalid_code',
      constraints: phoneConstraints,
      pumpBeforeTest: pumpScanner,
      builder: () {
        _stubCameraStarting();
        whenListen(
          scanCubit,
          Stream<WalletConnectScanState>.value(const WalletConnectScanInvalid()),
          initialState: const WalletConnectScanScanning(),
        );
        return buildSubject();
      },
    );

    goldenTest(
      'camera permission denied',
      fileName: 'walletconnect_scan_page_camera_permission_denied',
      constraints: phoneConstraints,
      pumpBeforeTest: pumpScanner,
      builder: buildSubject,
    );

    goldenTest(
      'camera unavailable',
      fileName: 'walletconnect_scan_page_camera_unavailable',
      constraints: phoneConstraints,
      pumpBeforeTest: pumpScanner,
      builder: () {
        _stubCameraUnavailable();
        return buildSubject();
      },
    );
  });
}
