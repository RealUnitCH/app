import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_engine.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_service.dart';
import 'package:realunit_wallet/screens/walletconnect/walletconnect_session_page.dart';

import '../../../helper/helper.dart';

class _MockWalletConnectService extends Mock implements WalletConnectService {}

const _proposal = WalletConnectProposalPrompt(
  WalletConnectSessionProposal(
    proposalId: '1',
    originUrl: 'https://tokeninfo.aktionariat.com',
    verifyStatus: WalletConnectVerifyStatus.valid,
    proposerName: 'Aktionariat',
    proposerUrl: 'https://tokeninfo.aktionariat.com',
  ),
);

void main() {
  // `walletconnect_session_page_{loading,proposal,sign}` live in
  // `walletconnect_session_golden_test.dart`. This file adds one baseline per
  // error message the session page can show.
  late _MockWalletConnectService service;
  late StreamController<WalletConnectServiceError> errors;

  setUpAll(() => registerFallbackValue(_proposal));

  setUp(() {
    service = _MockWalletConnectService();
    errors = StreamController<WalletConnectServiceError>.broadcast();
    when(() => service.prompts).thenAnswer((_) => const Stream.empty());
    when(() => service.errors).thenAnswer((_) => errors.stream);
    GetIt.instance.registerSingleton<WalletConnectService>(service);
  });

  tearDown(() async {
    await errors.close();
    await GetIt.instance.reset();
  });

  // Delivers [type] to the page's error listener and runs the SnackBar
  // entrance to completion. The 4 s auto-dismiss is a Timer, not a frame, so
  // pumpAndSettle leaves the SnackBar on screen.
  Future<void> Function(WidgetTester) showError(WalletConnectServiceErrorType type) =>
      (tester) async {
        await tester.pump();
        errors.add(WalletConnectServiceError(type, type.name));
        await tester.pump();
        await tester.pumpAndSettle();
      };

  group('$WalletConnectSessionView', () {
    const cases = <(WalletConnectServiceErrorType, String)>[
      (WalletConnectServiceErrorType.unsupportedProvider, 'unsupported_provider'),
      (WalletConnectServiceErrorType.invalidVerification, 'invalid_verification'),
      (WalletConnectServiceErrorType.invalidUri, 'invalid_uri'),
      (WalletConnectServiceErrorType.unsupportedMethod, 'unsupported_method'),
      (WalletConnectServiceErrorType.sendTransactionUnsupported, 'send_transaction_unsupported'),
      (WalletConnectServiceErrorType.signingFailed, 'signing_failed'),
      (WalletConnectServiceErrorType.sessionEnded, 'session_ended'),
    ];

    for (final (type, name) in cases) {
      goldenTest(
        '${type.name} SnackBar (red)',
        fileName: 'walletconnect_session_page_$name',
        constraints: phoneConstraints,
        pumpBeforeTest: showError(type),
        builder: () => wrapForGolden(
          const WalletConnectSessionView(initialPrompt: _proposal),
        ),
      );
    }

    goldenTest(
      'approve failure SnackBar (red)',
      fileName: 'walletconnect_session_page_approve_failed',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pump();
        await tester.tap(find.byType(FilledButton));
        await tester.pump();
        await tester.pumpAndSettle();
      },
      builder: () {
        when(() => service.approvePrompt(any())).thenThrow(StateError('relay'));
        return wrapForGolden(
          const WalletConnectSessionView(initialPrompt: _proposal),
        );
      },
    );
  });
}
