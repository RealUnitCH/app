import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/screens/settings_user_data/subpages/edit_name/cubit/settings_edit_name_cubit.dart';
import 'package:realunit_wallet/screens/settings_user_data/subpages/edit_name/settings_edit_name_page.dart';

import '../../../helper/helper.dart';

class _MockSettingsEditNameCubit extends MockCubit<SettingsEditNameState>
    implements SettingsEditNameCubit {}

class _MockDfxKycService extends Mock implements DfxKycService {}

void main() {

  late _MockSettingsEditNameCubit cubit;

  setUp(() {
    cubit = _MockSettingsEditNameCubit();
    when(() => cubit.state).thenReturn(const SettingsEditNameReady('url'));
  });

  setUpAll(() {
    final getIt = GetIt.instance;
    getIt.registerSingleton<DfxKycService>(_MockDfxKycService());
  });

  tearDownAll(() async {
    await GetIt.instance.reset();
  });

  group('$SettingsEditNamePage', () {
    goldenTest(
      'default ready state',
      fileName: 'settings_edit_name_page_default',
      constraints: phoneConstraints,
      builder: () => wrapForGolden(
        BlocProvider<SettingsEditNameCubit>.value(
          value: cubit,
          child: const SettingsEditNameView(),
        ),
      ),
    );

    // A session URL off the configured API host is refused when the edit opens
    // (KycSessionRefused) → the failure page with the `userDataLoadFailed` copy.
    goldenTest(
      'load refused — failure page with userDataLoadFailed copy',
      fileName: 'settings_edit_name_page_refused',
      constraints: phoneConstraints,
      builder: () {
        when(() => cubit.state).thenReturn(const SettingsEditNameFailure('', refused: true));
        return wrapForGolden(
          BlocProvider<SettingsEditNameCubit>.value(
            value: cubit,
            child: const SettingsEditNameView(),
          ),
        );
      },
    );

    // A refused submit keeps the form and shows the generic retry copy
    // `startupFailureActionFailed` in a red SnackBar.
    goldenTest(
      'submit refused — form kept + generic red SnackBar',
      fileName: 'settings_edit_name_page_submit_refused',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pump();
        await tester.pumpAndSettle();
      },
      builder: () {
        whenListen(
          cubit,
          Stream<SettingsEditNameState>.value(const SettingsEditNameSubmitRefused('url')),
          initialState: const SettingsEditNameReady('url'),
        );
        return wrapForGolden(
          BlocProvider<SettingsEditNameCubit>.value(
            value: cubit,
            child: const SettingsEditNameView(),
          ),
        );
      },
    );
  });
}
