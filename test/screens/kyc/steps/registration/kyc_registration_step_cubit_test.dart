import 'package:flutter/material.dart';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/screens/kyc/steps/registration/cubits/registration_step/kyc_registration_step_cubit.dart';

import '../../../../helper/pump_app.dart';

void main() {
  group('$KycRegistrationStepCubit initial state', () {
    test('starts at the optional referral step with all steps in order', () {
      final cubit = KycRegistrationStepCubit();

      expect(cubit.state.step, KycRegistrationStep.referral);
      expect(cubit.state.steps, [
        KycRegistrationStep.referral,
        KycRegistrationStep.personal,
        KycRegistrationStep.address,
        KycRegistrationStep.taxResidence,
      ]);
      expect(cubit.state.index, 0);
      expect(cubit.state.totalSteps, 4);
      expect(cubit.state.progress, closeTo(1 / 4, 1e-9));
      expect(cubit.state.canGoBack, isFalse);
    });
  });

  group('next', () {
    blocTest<KycRegistrationStepCubit, KycRegistrationStepState>(
      'advances from referral to personal',
      build: KycRegistrationStepCubit.new,
      act: (c) => c.next(),
      verify: (c) {
        expect(c.state.step, KycRegistrationStep.personal);
        expect(c.state.index, 1);
        expect(c.state.progress, closeTo(2 / 4, 1e-9));
        expect(c.state.canGoBack, isTrue);
      },
    );

    test('next() at the last step is a no-op (no emit)', () {
      final cubit = KycRegistrationStepCubit()
        ..next()
        ..next()
        ..next();
      expect(cubit.state.step, KycRegistrationStep.taxResidence);
      final before = cubit.state;
      cubit.next();
      expect(cubit.state, same(before));
    });
  });

  group('previous', () {
    blocTest<KycRegistrationStepCubit, KycRegistrationStepState>(
      'goes from personal back to referral',
      build: KycRegistrationStepCubit.new,
      act: (c) => c
        ..next()
        ..previous(),
      verify: (c) {
        expect(c.state.step, KycRegistrationStep.referral);
        expect(c.state.canGoBack, isFalse);
      },
    );

    test('previous() at the first step is a no-op (no emit)', () {
      final cubit = KycRegistrationStepCubit();
      final before = cubit.state;
      cubit.previous();
      expect(cubit.state, same(before));
    });
  });

  group('$KycRegistrationStepState helpers', () {
    test('progress = (index + 1) / totalSteps', () {
      const state = KycRegistrationStepState(
        steps: [KycRegistrationStep.personal, KycRegistrationStep.address],
        step: KycRegistrationStep.personal,
      );
      expect(state.progress, closeTo(0.5, 1e-9));
    });

    test('canGoBack is false only at the first step', () {
      const personal = KycRegistrationStepState(
        steps: [KycRegistrationStep.personal, KycRegistrationStep.address],
        step: KycRegistrationStep.personal,
      );
      const address = KycRegistrationStepState(
        steps: [KycRegistrationStep.personal, KycRegistrationStep.address],
        step: KycRegistrationStep.address,
      );

      expect(personal.canGoBack, isFalse);
      expect(address.canGoBack, isTrue);
    });

    testWidgets('title maps each registration step', (tester) async {
      const steps = [
        KycRegistrationStep.referral,
        KycRegistrationStep.personal,
        KycRegistrationStep.address,
        KycRegistrationStep.taxResidence,
      ];
      late final Map<KycRegistrationStep, String> titles;
      await tester.pumpApp(
        Builder(
          builder: (context) {
            titles = {
              for (final step in steps)
                step: KycRegistrationStepState(
                  steps: steps,
                  step: step,
                ).title(context),
            };
            return const SizedBox.shrink();
          },
        ),
      );
      expect(titles[KycRegistrationStep.referral], isNotEmpty);
      expect(titles[KycRegistrationStep.personal], isNotEmpty);
      expect(titles[KycRegistrationStep.address], isNotEmpty);
      expect(titles[KycRegistrationStep.taxResidence], isNotEmpty);
      expect(titles.values.toSet(), hasLength(4));
    });
  });

  group('$KycRegistrationStepCubit includeReferralStep: false', () {
    test('starts at personal with 3 steps', () {
      final cubit = KycRegistrationStepCubit(includeReferralStep: false);

      expect(cubit.state.step, KycRegistrationStep.personal);
      expect(cubit.state.steps, [
        KycRegistrationStep.personal,
        KycRegistrationStep.address,
        KycRegistrationStep.taxResidence,
      ]);
      expect(cubit.state.index, 0);
      expect(cubit.state.totalSteps, 3);
      expect(cubit.state.progress, closeTo(1 / 3, 1e-9));
      expect(cubit.state.canGoBack, isFalse);
    });

    blocTest<KycRegistrationStepCubit, KycRegistrationStepState>(
      'next advances from personal to address',
      build: () => KycRegistrationStepCubit(includeReferralStep: false),
      act: (c) => c.next(),
      verify: (c) {
        expect(c.state.step, KycRegistrationStep.address);
        expect(c.state.index, 1);
        expect(c.state.progress, closeTo(2 / 3, 1e-9));
        expect(c.state.canGoBack, isTrue);
      },
    );

    test('next/previous still work; next at last step is a no-op', () {
      final cubit = KycRegistrationStepCubit(includeReferralStep: false)
        ..next()
        ..next();
      expect(cubit.state.step, KycRegistrationStep.taxResidence);
      final before = cubit.state;
      cubit.next();
      expect(cubit.state, same(before));

      cubit.previous();
      expect(cubit.state.step, KycRegistrationStep.address);
      cubit.previous();
      expect(cubit.state.step, KycRegistrationStep.personal);
      final first = cubit.state;
      cubit.previous();
      expect(cubit.state, same(first));
    });
  });
}
