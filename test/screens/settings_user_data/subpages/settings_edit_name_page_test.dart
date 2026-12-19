import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/screens/settings_user_data/subpages/edit_name/cubit/settings_edit_name_cubit.dart';
import 'package:realunit_wallet/screens/settings_user_data/subpages/edit_name/settings_edit_name_page.dart';
import 'package:realunit_wallet/screens/settings_user_data/subpages/others/settings_edit_failure_page.dart';
import 'package:realunit_wallet/screens/settings_user_data/subpages/others/settings_edit_loading_page.dart';
import 'package:realunit_wallet/screens/settings_user_data/subpages/others/settings_edit_pending_page.dart';
import 'package:realunit_wallet/widgets/buttons/app_filled_button.dart';
import 'package:realunit_wallet/widgets/form/file_picker_field.dart';
import 'package:realunit_wallet/widgets/form/labeled_text_field.dart';

import '../../../helper/pick_image.dart';
import '../../../helper/pump_app.dart';

class MockSettingsEditNameCubit extends MockCubit<SettingsEditNameState>
    implements SettingsEditNameCubit {}

class MockDfxKycService extends Mock implements DfxKycService {}

void main() {
  late SettingsEditNameCubit settingsEditNameCubit;

  setUp(() {
    settingsEditNameCubit = MockSettingsEditNameCubit();
    when(() => settingsEditNameCubit.state).thenReturn(const SettingsEditNameInitial());
  });

  void setupDependencyInjection() {
    final getIt = GetIt.instance;
    getIt.registerSingleton<DfxKycService>(MockDfxKycService());
  }

  setUpAll(() {
    setupDependencyInjection();
  });

  Widget buildSubject(Widget child) {
    return BlocProvider.value(
      value: settingsEditNameCubit,
      child: child,
    );
  }

  group('$SettingsEditNamePage', () {
    testWidgets('renders $SettingsEditNameView', (tester) async {
      await tester.pumpApp(const SettingsEditNamePage());

      expect(find.byType(SettingsEditNameView), findsOne);
    });
  });

  group('$SettingsEditNameView', () {
    testWidgets('renders initially correctly', (tester) async {
      await tester.pumpApp(buildSubject(const SettingsEditNameView()));

      expect(find.byType(Scaffold), findsOne);
    });

    testWidgets('renders correctly when loading', (tester) async {
      when(() => settingsEditNameCubit.state).thenReturn(const SettingsEditNameLoading());

      await tester.pumpApp(buildSubject(const SettingsEditNameView()));

      expect(find.byType(SettingsEditLoadingPage), findsOne);
    });

    testWidgets('renders correctly when pending', (tester) async {
      when(() => settingsEditNameCubit.state).thenReturn(const SettingsEditNamePending());

      await tester.pumpApp(buildSubject(const SettingsEditNameView()));

      expect(find.byType(SettingsEditPendingPage), findsOne);
    });

    testWidgets('renders correctly when loading failed', (tester) async {
      when(() => settingsEditNameCubit.state).thenReturn(const SettingsEditNameFailure('failed'));

      await tester.pumpApp(buildSubject(const SettingsEditNameView()));

      expect(find.byType(SettingsEditFailurePage), findsOne);
    });

    testWidgets('renders correctly when successfully loaded', (tester) async {
      when(() => settingsEditNameCubit.state).thenReturn(const SettingsEditNameReady('url'));

      await tester.pumpApp(buildSubject(const SettingsEditNameView()));

      expect(find.byType(LabeledTextField), findsNWidgets(2));
      expect(find.byType(FilePickerField), findsOne);
      expect(find.byType(AppFilledButton), findsOne);
      expect(find.byType(CupertinoActivityIndicator), findsNothing);
    });

    testWidgets('renders correctly when submitting', (tester) async {
      when(() => settingsEditNameCubit.state).thenReturn(const SettingsEditNameSubmitting('url'));

      await tester.pumpApp(buildSubject(const SettingsEditNameView()));

      expect(find.byType(LabeledTextField), findsNWidgets(2));
      expect(find.byType(FilePickerField), findsOne);
      expect(find.byType(AppFilledButton), findsOne);
      expect(find.byType(CupertinoActivityIndicator), findsOne);
    });

    group('save', () {
      setUp(() {
        when(() => settingsEditNameCubit.state).thenReturn(const SettingsEditNameReady('url'));
        when(
          () => settingsEditNameCubit.submitName(
            firstName: any(named: 'firstName'),
            lastName: any(named: 'lastName'),
            fileBase64: any(named: 'fileBase64'),
            fileName: any(named: 'fileName'),
          ),
        ).thenAnswer((_) async {});
      });

      Future<void> fillName(WidgetTester tester) async {
        await tester.pumpApp(buildSubject(const SettingsEditNameView()));
        final fields = find.descendant(
          of: find.byType(LabeledTextField),
          matching: find.byType(EditableText),
        );
        await tester.enterText(fields.at(0), 'Anna');
        await tester.enterText(fields.at(1), 'Muster');
      }

      Future<void> tapSave(WidgetTester tester) async {
        // Reading the picked file is real file I/O.
        await tester.runAsync(() async {
          await tester.tap(find.text(S.current.save));
          await Future<void>.delayed(const Duration(milliseconds: 200));
        });
        await tester.pump();
      }

      testWidgets('submits the typed name with the picked proof document', (tester) async {
        final path = writeTempImage();
        await fillName(tester);
        await pickImageThrough(tester, find.byType(FilePickerField), path);

        await tapSave(tester);

        verify(
          () => settingsEditNameCubit.submitName(
            firstName: 'Anna',
            lastName: 'Muster',
            fileBase64: 'data:image/png;base64,iVBORw0KGgo=',
            fileName: 'proof.png',
          ),
        ).called(1);
      });

      testWidgets('does not submit without a proof document', (tester) async {
        await fillName(tester);

        await tapSave(tester);

        verifyNever(
          () => settingsEditNameCubit.submitName(
            firstName: any(named: 'firstName'),
            lastName: any(named: 'lastName'),
            fileBase64: any(named: 'fileBase64'),
            fileName: any(named: 'fileName'),
          ),
        );
      });
    });
  });
}
