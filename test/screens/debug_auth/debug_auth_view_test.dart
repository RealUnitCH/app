import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/screens/debug_auth/cubit/debug_auth_cubit.dart';
import 'package:realunit_wallet/screens/debug_auth/debug_auth_view.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';

import '../../helper/helper.dart';

class _MockDebugAuthCubit extends MockCubit<DebugAuthState> implements DebugAuthCubit {}

class _MockHomeBloc extends MockBloc<HomeEvent, HomeState> implements HomeBloc {}

void main() {
  testWidgets('tapping the sign message copies it and says so', (tester) async {
    final cubit = _MockDebugAuthCubit();
    whenListen(
      cubit,
      const Stream<DebugAuthState>.empty(),
      initialState: const DebugAuthState(address: '0x1', signMessage: 'Sign me, please'),
    );
    final homeBloc = _MockHomeBloc();
    whenListen(homeBloc, const Stream<HomeState>.empty(), initialState: const HomeState());

    final copied = <Object?>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add(call.arguments);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.pumpApp(
      MultiBlocProvider(
        providers: [
          BlocProvider<DebugAuthCubit>.value(value: cubit),
          BlocProvider<HomeBloc>.value(value: homeBloc),
        ],
        child: const DebugAuthView(),
      ),
    );

    // Tap the padding of the message box, outside the selectable text.
    await tester.tapAt(tester.getTopLeft(find.byType(SelectableText)) - const Offset(6, 6));
    await tester.pump();

    expect(copied, [
      {'text': 'Sign me, please'},
    ]);
    expect(find.text(S.current.copyClipboard), findsOneWidget);
  });
}
