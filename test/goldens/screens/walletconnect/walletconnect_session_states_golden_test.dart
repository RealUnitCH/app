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
    originUrl: 'https://shares.realunit.ch',
    verifyStatus: WalletConnectVerifyStatus.valid,
    proposerName: 'RealUnit',
    proposerUrl: 'https://shares.realunit.ch',
  ),
);

const _pairingUri =
    'wc:00e46b69-d0cc-4b3e-b6a2-cee442f97188@2?relay-protocol=irn&symKey=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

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
    when(() => service.reset()).thenAnswer((_) async {});
    GetIt.instance.registerSingleton<WalletConnectService>(service);
  });

  tearDown(() async {
    await errors.close();
    await GetIt.instance.reset();
  });

  // Delivers [type] to the page's error listener and runs the SnackBar
  // entrance to its end. The 4 s auto-dismiss is a Timer, not a frame, so the
  // SnackBar stays. The waiting page's activity indicator never settles, so
  // that page is pumped in steps; the connected page has no endless animation
  // and is settled (a single long pump would start the entrance animation in
  // that frame and capture a SnackBar of zero height).
  Future<void> Function(WidgetTester) showError(
    WalletConnectServiceErrorType type, {
    required bool settles,
  }) => (tester) async {
    await tester.pump(); // post-frame pair
    errors.add(WalletConnectServiceError(type, type.name));
    await tester.pump();
    if (settles) {
      await tester.pumpAndSettle();
    } else {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
    // The message must be on screen, not only in the tree.
    expect(find.byType(SnackBar).hitTestable(), findsOne);
  };

  group('$WalletConnectSessionPage', () {
    // Each error is shown on the screen it appears on in the app.
    //
    // A refused or unverified origin is answered before any request is shown:
    // the page is still waiting for the pairing it started.
    const pairingErrors = <(WalletConnectServiceErrorType, String)>[
      (WalletConnectServiceErrorType.unsupportedProvider, 'unsupported_provider'),
      (WalletConnectServiceErrorType.invalidVerification, 'invalid_verification'),
    ];
    for (final (type, name) in pairingErrors) {
      goldenTest(
        '${type.name} SnackBar (red) while the pairing waits',
        fileName: 'walletconnect_session_page_$name',
        constraints: phoneConstraints,
        pumpBeforeTest: showError(type, settles: false),
        builder: () {
          // The relay answers with the refused proposal, not with the pair.
          when(() => service.pair(any())).thenAnswer((_) => Completer<void>().future);
          return wrapForGolden(const WalletConnectSessionPage(pairingUri: _pairingUri));
        },
      );
    }

    // A refused method, a transaction, a debug wallet's signing request and
    // the end of the session all happen in a session the user already
    // approved: the page shows its connected state.
    const sessionErrors = <(WalletConnectServiceErrorType, String)>[
      (WalletConnectServiceErrorType.unsupportedMethod, 'unsupported_method'),
      (WalletConnectServiceErrorType.sendTransactionUnsupported, 'send_transaction_unsupported'),
      (WalletConnectServiceErrorType.signingFailed, 'signing_failed'),
      (WalletConnectServiceErrorType.sessionEnded, 'session_ended'),
    ];
    for (final (type, name) in sessionErrors) {
      goldenTest(
        '${type.name} SnackBar (red) in a connected session',
        fileName: 'walletconnect_session_page_$name',
        constraints: phoneConstraints,
        pumpBeforeTest: showError(type, settles: true),
        builder: () => wrapForGolden(
          const WalletConnectSessionPage(initialConnectedOrigin: 'https://shares.realunit.ch'),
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
          const WalletConnectSessionPage(initialPrompt: _proposal),
        );
      },
    );

    goldenTest(
      'invalid pairing code SnackBar (red)',
      fileName: 'walletconnect_session_page_invalid_uri',
      constraints: phoneConstraints,
      // The page waits with an activity indicator that never settles.
      pumpBeforeTest: (tester) async {
        await tester.pump(); // post-frame pair
        await tester.pump(); // pair throws
        await tester.pump(const Duration(seconds: 1)); // SnackBar entrance
      },
      builder: () {
        when(() => service.pair(any())).thenThrow(const FormatException('invalid'));
        return wrapForGolden(const WalletConnectSessionPage(pairingUri: 'not-a-wc-uri'));
      },
    );

    goldenTest(
      'pairing failure SnackBar (red)',
      fileName: 'walletconnect_session_page_pairing_failed',
      constraints: phoneConstraints,
      // The page waits with an activity indicator that never settles.
      pumpBeforeTest: (tester) async {
        await tester.pump(); // post-frame pair
        await tester.pump(); // pair throws
        await tester.pump(const Duration(seconds: 1)); // SnackBar entrance
      },
      builder: () {
        when(() => service.pair(any())).thenThrow(StateError('relay down'));
        return wrapForGolden(
          const WalletConnectSessionPage(pairingUri: 'wc:pairing@2?relay-protocol=irn&symKey=00'),
        );
      },
    );

    goldenTest(
      'connected, waiting for requests',
      fileName: 'walletconnect_session_page_connected',
      constraints: phoneConstraints,
      builder: () => wrapForGolden(
        const WalletConnectSessionPage(
          initialConnectedOrigin: 'https://shares.realunit.ch',
        ),
      ),
    );
  });
}
