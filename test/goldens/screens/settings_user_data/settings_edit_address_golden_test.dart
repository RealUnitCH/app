import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_country_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/screens/settings_user_data/subpages/edit_address/cubit/settings_edit_address_cubit.dart';
import 'package:realunit_wallet/screens/settings_user_data/subpages/edit_address/settings_edit_address_page.dart';

import '../../../helper/helper.dart';

class _MockSettingsEditAddressCubit extends MockCubit<SettingsEditAddressState>
    implements SettingsEditAddressCubit {}

class _MockDfxKycService extends Mock implements DfxKycService {}

void main() {
  late _MockSettingsEditAddressCubit cubit;

  setUp(() {
    cubit = _MockSettingsEditAddressCubit();
    when(() => cubit.state).thenReturn(const SettingsEditAddressReady('url'));

    final getIt = GetIt.instance;
    if (getIt.isRegistered<DfxCountryService>()) {
      getIt.unregister<DfxCountryService>();
    }
    getIt.registerSingleton<DfxCountryService>(fixtureCountryService());
  });

  setUpAll(() {
    final getIt = GetIt.instance;
    getIt.registerSingleton<DfxKycService>(_MockDfxKycService());
  });

  tearDownAll(() async {
    await GetIt.instance.reset();
  });

  group('$SettingsEditAddressPage', () {
    goldenTest(
      'default ready state',
      fileName: 'settings_edit_address_page_default',
      constraints: phoneConstraints,
      builder: () => wrapForGolden(
        BlocProvider<SettingsEditAddressCubit>.value(
          value: cubit,
          child: const SettingsEditAddressView(),
        ),
      ),
    );

    // A session URL off the configured API host is refused when the edit opens
    // (KycSessionRefused) → the failure page with the `userDataLoadFailed` copy.
    goldenTest(
      'load refused — failure page with userDataLoadFailed copy',
      fileName: 'settings_edit_address_page_refused',
      constraints: phoneConstraints,
      builder: () {
        when(() => cubit.state).thenReturn(const SettingsEditAddressFailure('', refused: true));
        return wrapForGolden(
          BlocProvider<SettingsEditAddressCubit>.value(
            value: cubit,
            child: const SettingsEditAddressView(),
          ),
        );
      },
    );

    // A refused submit keeps the form and shows the generic retry copy
    // `startupFailureActionFailed` in a red SnackBar.
    goldenTest(
      'submit refused — form kept + generic red SnackBar',
      fileName: 'settings_edit_address_page_submit_refused',
      constraints: phoneConstraints,
      pumpBeforeTest: (tester) async {
        await tester.pump();
        await tester.pumpAndSettle();
      },
      builder: () {
        whenListen(
          cubit,
          Stream<SettingsEditAddressState>.value(const SettingsEditAddressSubmitRefused('url')),
          initialState: const SettingsEditAddressReady('url'),
        );
        return wrapForGolden(
          BlocProvider<SettingsEditAddressCubit>.value(
            value: cubit,
            child: const SettingsEditAddressView(),
          ),
        );
      },
    );
  });
}
