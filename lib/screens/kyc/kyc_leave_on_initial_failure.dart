import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:realunit_wallet/screens/kyc/cubits/kyc/kyc_cubit.dart';
import 'package:realunit_wallet/screens/kyc/subpages/kyc_failure_page.dart';
import 'package:realunit_wallet/screens/kyc/subpages/kyc_loading_page.dart';
import 'package:realunit_wallet/setup/routing/onboarding_kyc.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';

/// Closes the KYC route when the first KYC check of this route ends in
/// [KycFailure] (offline, timeout, API error). Once the check has produced any
/// other state the user is in the flow, and a later failure shows
/// [KycFailurePage] as on every other entry. While it leaves, it keeps showing
/// the loading view instead of flashing the failure page.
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
  bool _leaving = false;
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
    if (state is! KycFailure) {
      markOnboardingKycStepShown();
      return;
    }
    _leaving = true;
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
  Widget build(BuildContext context) {
    final state = context.watch<KycCubit>().state;
    final leaving = _leaving || (!_settled && state is KycFailure);
    return BlocListener<KycCubit, KycState>(
      listener: (_, state) => _onState(state),
      child: leaving ? const KycLoadingPage() : widget.child,
    );
  }
}
