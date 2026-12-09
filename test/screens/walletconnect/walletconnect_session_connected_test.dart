// The session page is the only place that can show a WalletConnect request,
// so a session lives exactly as long as the page: after the approval it shows
// the connected state, and leaving it disconnects.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_engine.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_service.dart';
import 'package:realunit_wallet/screens/walletconnect/walletconnect_session_page.dart';

import '../../helper/helper.dart';

class _MockWalletConnectService extends Mock implements WalletConnectService {}

const _origin = 'https://shares.realunit.ch';

const _proposal = WalletConnectProposalPrompt(
  WalletConnectSessionProposal(
    proposalId: '1',
    originUrl: _origin,
    verifyStatus: WalletConnectVerifyStatus.valid,
    proposerName: 'Aktionariat',
    proposerUrl: _origin,
  ),
);

const _signRequest = WalletConnectRequestPrompt(
  request: WalletConnectSessionRequest(
    requestId: 7,
    topic: 'topic',
    method: 'personal_sign',
    params: ['hello'],
    originUrl: _origin,
    verifyStatus: WalletConnectVerifyStatus.valid,
    chainId: 1,
  ),
  messagePreview: 'hello',
);

void main() {
  late _MockWalletConnectService service;
  late StreamController<WalletConnectUserPrompt> prompts;

  setUpAll(() => registerFallbackValue(_proposal));

  setUp(() {
    service = _MockWalletConnectService();
    prompts = StreamController<WalletConnectUserPrompt>.broadcast();
    when(() => service.prompts).thenAnswer((_) => prompts.stream);
    when(() => service.errors).thenAnswer((_) => const Stream.empty());
    when(() => service.approvePrompt(any())).thenAnswer((_) async {});
    when(() => service.reset()).thenAnswer((_) async {});
    GetIt.instance.registerSingleton<WalletConnectService>(service);
  });

  tearDown(() async {
    await prompts.close();
    await GetIt.instance.reset();
  });

  Future<void> openPage(WidgetTester tester, Widget page) async {
    await tester.pumpApp(
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => page),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('approving a proposal shows the connected state with its origin', (tester) async {
    await openPage(tester, const WalletConnectSessionPage(initialPrompt: _proposal));
    expect(find.text(_origin), findsOne);
    expect(find.text('Only confirm what you started yourself on this website.'), findsOne);

    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(find.text('Connected'), findsOne);
    expect(find.text(_origin), findsOne);
    expect(find.text('Disconnect'), findsOne);
    verify(() => service.approvePrompt(_proposal)).called(1);
    verifyNever(() => service.reset());
  });

  testWidgets('a request replaces the connected state and returns to it once signed', (
    tester,
  ) async {
    await openPage(tester, const WalletConnectSessionPage(initialConnectedOrigin: _origin));

    prompts.add(_signRequest);
    await tester.pumpAndSettle();
    expect(find.text('Sign message'), findsOne);
    expect(find.text('hello'), findsOne);
    expect(find.text('Only confirm what you started yourself on this website.'), findsOne);

    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(find.text('Connected'), findsOne);
    verify(() => service.approvePrompt(_signRequest)).called(1);
  });

  testWidgets('Disconnect leaves the page and ends the session', (tester) async {
    await openPage(tester, const WalletConnectSessionPage(initialConnectedOrigin: _origin));

    await tester.tap(find.text('Disconnect'));
    await tester.pumpAndSettle();

    expect(find.byType(WalletConnectSessionPage), findsNothing);
    verify(() => service.reset()).called(1);
  });

  testWidgets('leaving the page with the back button ends the session', (tester) async {
    await openPage(tester, const WalletConnectSessionPage(initialConnectedOrigin: _origin));

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(WalletConnectSessionPage), findsNothing);
    verify(() => service.reset()).called(1);
  });

  testWidgets('a newer prompt answers the one it replaces', (tester) async {
    when(() => service.rejectPrompt(any())).thenAnswer((_) async {});
    await openPage(tester, const WalletConnectSessionPage(initialPrompt: _proposal));

    prompts.add(_signRequest);
    await tester.pumpAndSettle();

    expect(find.text('Sign message'), findsOne);
    verify(() => service.rejectPrompt(_proposal)).called(1);
    verifyNever(() => service.rejectPrompt(_signRequest));
  });

  testWidgets('a prompt that arrives while one is being signed does not reject it', (
    tester,
  ) async {
    final signing = Completer<void>();
    when(() => service.approvePrompt(any())).thenAnswer((_) => signing.future);
    when(() => service.rejectPrompt(any())).thenAnswer((_) async {});
    await openPage(tester, const WalletConnectSessionPage(initialPrompt: _proposal));

    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    prompts.add(_signRequest);
    await tester.pump();
    signing.complete();
    await tester.pumpAndSettle();

    verifyNever(() => service.rejectPrompt(any()));
    expect(find.text('Sign message'), findsOne);
  });

  testWidgets('a reject the relay does not take still closes the page', (tester) async {
    when(() => service.rejectPrompt(any())).thenAnswer((_) async => throw StateError('relay down'));
    await openPage(tester, const WalletConnectSessionPage(initialPrompt: _signRequest));

    await tester.tap(find.byType(OutlinedButton));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(WalletConnectSessionPage), findsNothing);
  });

  testWidgets('a session end leaves a covering screen open and closes this page after it', (
    tester,
  ) async {
    final errors = StreamController<WalletConnectServiceError>.broadcast();
    addTearDown(errors.close);
    when(() => service.errors).thenAnswer((_) => errors.stream);
    await openPage(tester, const WalletConnectSessionPage(initialConnectedOrigin: _origin));
    final navigator = Navigator.of(tester.element(find.byType(WalletConnectSessionPage)));
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('covering'))),
      ),
    );
    await tester.pumpAndSettle();

    errors.add(
      const WalletConnectServiceError(
        WalletConnectServiceErrorType.sessionEnded,
        WalletConnectService.sessionEndedMessage,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('covering'), findsOne);

    navigator.pop();
    await tester.pumpAndSettle();

    expect(find.byType(WalletConnectSessionPage, skipOffstage: false), findsNothing);
    expect(find.text('open'), findsOne);
    verify(() => service.reset()).called(1);
  });

  testWidgets('a covered page that ended rejects a later prompt at once', (tester) async {
    final errors = StreamController<WalletConnectServiceError>.broadcast();
    addTearDown(errors.close);
    when(() => service.errors).thenAnswer((_) => errors.stream);
    when(() => service.rejectPrompt(any())).thenAnswer((_) async {});
    await openPage(tester, const WalletConnectSessionPage(initialConnectedOrigin: _origin));
    final navigator = Navigator.of(tester.element(find.byType(WalletConnectSessionPage)));
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('covering'))),
      ),
    );
    await tester.pumpAndSettle();
    errors.add(
      const WalletConnectServiceError(
        WalletConnectServiceErrorType.sessionEnded,
        WalletConnectService.sessionEndedMessage,
      ),
    );
    await tester.pumpAndSettle();

    prompts.add(_signRequest);
    await tester.pumpAndSettle();

    verify(() => service.rejectPrompt(_signRequest)).called(1);
    verifyNever(() => service.approvePrompt(any()));
    expect(find.text('covering'), findsOne);

    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.byType(WalletConnectSessionPage, skipOffstage: false), findsNothing);
  });

  testWidgets('a covered router page that ended closes once on top and never pairs again', (
    tester,
  ) async {
    final errors = StreamController<WalletConnectServiceError>.broadcast();
    addTearDown(errors.close);
    when(() => service.errors).thenAnswer((_) => errors.stream);
    when(() => service.pair(any())).thenAnswer((_) async {});
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('home'))),
        GoRoute(
          path: '/walletConnect/session',
          builder: (_, state) => WalletConnectSessionPage(pairingUri: state.extra as String?),
        ),
        GoRoute(path: '/pay', builder: (_, _) => const Scaffold(body: Text('pay'))),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: const [S.delegate],
        supportedLocales: S.delegate.supportedLocales,
        locale: const Locale('en'),
      ),
    );
    unawaited(router.push('/walletConnect/session', extra: 'wc:pairing'));
    await tester.pump();
    await tester.pump();
    unawaited(router.push('/pay'));
    await tester.pumpAndSettle();
    verify(() => service.pair('wc:pairing')).called(1);

    errors.add(
      const WalletConnectServiceError(
        WalletConnectServiceErrorType.sessionEnded,
        WalletConnectService.sessionEndedMessage,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('pay'), findsOne);

    router.pop();
    await tester.pumpAndSettle();

    expect(find.text('home'), findsOne);
    expect(find.byType(WalletConnectSessionPage, skipOffstage: false), findsNothing);
    verifyNever(() => service.pair(any()));
  });

  testWidgets('right after a newer prompt replaces the shown one, its buttons wait', (
    tester,
  ) async {
    when(() => service.rejectPrompt(any())).thenAnswer((_) async {});
    await openPage(tester, const WalletConnectSessionPage(initialPrompt: _proposal));

    prompts.add(_signRequest);
    await tester.pump();
    await tester.tap(find.byType(FilledButton), warnIfMissed: false);
    await tester.pump();
    verifyNever(() => service.approvePrompt(any()));

    await tester.pump(walletConnectPromptSettle);
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    verify(() => service.approvePrompt(_signRequest)).called(1);
  });

  testWidgets('a page opened without a pairing closes itself', (tester) async {
    await openPage(tester, const WalletConnectSessionPage());

    expect(find.byType(WalletConnectSessionPage), findsNothing);
    expect(find.text('open'), findsOne);
  });

  testWidgets('a failing disconnect on leave is not thrown into the framework', (tester) async {
    when(() => service.reset()).thenAnswer((_) async => throw StateError('relay down'));
    await openPage(tester, const WalletConnectSessionPage(initialConnectedOrigin: _origin));

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
