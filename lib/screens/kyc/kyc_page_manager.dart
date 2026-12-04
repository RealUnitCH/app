import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_legal_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_registration_service.dart';
import 'package:realunit_wallet/screens/kyc/cubits/kyc/kyc_cubit.dart';
import 'package:realunit_wallet/screens/kyc/steps/2fa/kyc_2fa_page.dart';
import 'package:realunit_wallet/screens/kyc/steps/confirm_email/kyc_confirm_email_page.dart';
import 'package:realunit_wallet/screens/kyc/steps/email/kyc_email_page.dart';
import 'package:realunit_wallet/screens/kyc/steps/financial_data/kyc_financial_data_page.dart';
import 'package:realunit_wallet/screens/kyc/steps/ident/kyc_ident_page.dart';
import 'package:realunit_wallet/screens/kyc/steps/link_wallet/kyc_link_wallet_page.dart';
import 'package:realunit_wallet/screens/kyc/steps/nationality/kyc_nationality_page.dart';
import 'package:realunit_wallet/screens/kyc/steps/personal_data/kyc_personal_data_page.dart';
import 'package:realunit_wallet/screens/kyc/steps/registration/kyc_registration_page.dart';
import 'package:realunit_wallet/screens/kyc/steps/signature_unsupported/kyc_signature_unsupported_page.dart';
import 'package:realunit_wallet/screens/kyc/steps/update_share_register_name/kyc_update_share_register_name_page.dart';
import 'package:realunit_wallet/screens/kyc/subpages/kyc_account_merge_page.dart';
import 'package:realunit_wallet/screens/kyc/subpages/kyc_completed_page.dart';
import 'package:realunit_wallet/screens/kyc/subpages/kyc_failure_page.dart';
import 'package:realunit_wallet/screens/kyc/subpages/kyc_loading_page.dart';
import 'package:realunit_wallet/screens/kyc/subpages/kyc_manual_review_page.dart';
import 'package:realunit_wallet/screens/kyc/subpages/kyc_merge_processing_page.dart';
import 'package:realunit_wallet/screens/kyc/subpages/kyc_pending_page.dart';
import 'package:realunit_wallet/screens/kyc/subpages/kyc_unsupported_step_page.dart';
import 'package:realunit_wallet/screens/legal/legal_disclaimer_page.dart';
import 'package:realunit_wallet/setup/di.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';

class KycPageManager extends StatelessWidget {
  final String? kycContext;

  /// Set for the entry the app opens by itself after a new wallet's
  /// onboarding (`kycOnboardingRouteQuery`): a failing first KYC check closes
  /// the route back to the dashboard instead of showing [KycFailurePage].
  final bool leaveOnInitialFailure;

  const KycPageManager({
    super.key,
    this.kycContext,
    this.leaveOnInitialFailure = false,
  });

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => KycCubit(
        getIt<DfxKycService>(),
        getIt<RealUnitRegistrationService>(),
        getIt<RealUnitLegalService>(),
        getIt<AppStore>(),
      )..checkKyc(context: kycContext),
      child: leaveOnInitialFailure
          ? const KycLeaveOnInitialFailure(child: KycViewManager())
          : const KycViewManager(),
    );
  }
}

/// Closes the KYC route when the first KYC check of this route ends in
/// [KycFailure] (offline, timeout, API error). Once the check has produced any
/// other state the user is in the flow, and a later failure shows
/// [KycFailurePage] as on every other entry.
///
/// It only ever closes its own route, and only while that route is the
/// current one: with a payment deeplink on top it waits until the user is back
/// on this route, and a route that a gate `go` (re-lock, update required) is
/// replacing never becomes current again, so it never navigates past a gate.
/// If nothing is below the route to pop back to, it goes to the dashboard.
class KycLeaveOnInitialFailure extends StatefulWidget {
  final Widget child;

  const KycLeaveOnInitialFailure({super.key, required this.child});

  @override
  State<KycLeaveOnInitialFailure> createState() => _KycLeaveOnInitialFailureState();
}

class _KycLeaveOnInitialFailureState extends State<KycLeaveOnInitialFailure> {
  bool _settled = false;
  bool _leavePending = false;
  ModalRoute<Object?>? _route;

  @override
  void initState() {
    super.initState();
    // The cubit starts its check while it is created, and a check that fails
    // before its first await has already emitted KycFailure by the time the
    // listener below subscribes. Judge the state it holds once after the
    // first frame (a route cannot pop while it builds); later states arrive
    // through the listener.
    final cubit = context.read<KycCubit>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onState(cubit.state);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Depending on the route makes this run again whenever the route becomes
    // or stops being the current one.
    _route = ModalRoute.of(context);
    if (_leavePending) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _leaveIfCurrent());
    }
  }

  void _onState(KycState state) {
    if (_settled || state is KycInitial || state is KycLoading) return;
    _settled = true;
    if (state is! KycFailure) return;
    _leavePending = true;
    _leaveIfCurrent();
  }

  void _leaveIfCurrent() {
    if (!_leavePending || !mounted || !(_route?.isCurrent ?? false)) return;
    _leavePending = false;
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.goNamed(AppRoutes.dashboard);
    }
  }

  @override
  Widget build(BuildContext context) => BlocListener<KycCubit, KycState>(
    listener: (_, state) => _onState(state),
    child: widget.child,
  );
}

class KycViewManager extends StatelessWidget {
  const KycViewManager({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<KycCubit, KycState>(
      builder: (context, state) => switch (state) {
        KycLoading() => const KycLoadingPage(),
        KycFailure(:final message) => KycFailurePage(message: message),
        KycSignatureUnsupportedFailure() => const KycSignatureUnsupportedPage(),
        KycUnsupportedStepFailure() => const KycUnsupportedStepPage(),
        KycAccountMergeRequested() => const KycAccountMergePage(),
        KycMergeProcessing() => const KycMergeProcessingPage(),
        KycManualReview(:final rejectionMessage) =>
          KycManualReviewPage(rejectionMessage: rejectionMessage),
        KycPending(:final pendingStep) => KycPendingPage(pendingStep: pendingStep),
        KycCompleted() => const KycCompletedPage(),
        KycSuccess(
          :final currentStep,
          :final urlOrToken,
          :final realUnitUserData,
          :final shareRegisterName,
        ) =>
          switch (currentStep) {
            KycStep.email => const KycEmailPage(),
            KycStep.confirmEmail => const KycConfirmEmailPage(),
            KycStep.legalDisclaimer => LegalDisclaimerPage(
              onCompleted: () {
                // Records acceptance server-side and re-runs `checkKyc()`
                // internally, so the API drives the next routing decision.
                context.read<KycCubit>().acceptLegalDisclaimer();
              },
            ),
            KycStep.registration => KycRegistrationPage(initialUserData: realUnitUserData),
            KycStep.personalData => KycPersonalDataPage(
              url: urlOrToken ?? '',
              initialUserData: realUnitUserData,
            ),
            KycStep.linkWallet => KycLinkWalletPage(userData: realUnitUserData),
            KycStep.updateShareRegisterName => KycUpdateShareRegisterNamePage(
              userData: realUnitUserData,
              shareRegisterName: shareRegisterName,
            ),
            KycStep.nationality => KycNationalityPage(url: urlOrToken ?? ''),
            KycStep.twoFa => const Kyc2FaPage(),
            KycStep.ident => KycIdentPage(accessToken: urlOrToken ?? ''),
            KycStep.financialData => KycFinancialDataPage(url: urlOrToken ?? ''),
            // Exhaustive over KycStep so a new value is a compile error here
            // (forced handling) rather than a silent blank Scaffold. dfxApproval
            // was the missing case that fell through to the old blank fallback.
            KycStep.dfxApproval =>
              const KycPendingPage(pendingStep: KycStep.dfxApproval),
          },
        KycState() => const Scaffold(),
      },
    );
  }
}
