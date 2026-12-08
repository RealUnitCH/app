import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/screens/pin/verify_pin_page.dart';
import 'package:realunit_wallet/setup/di.dart';
import 'package:realunit_wallet/setup/routing/effective_location.dart';
import 'package:realunit_wallet/setup/routing/routes/app_link_entry.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/onboarding_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/pin_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/settings_routes.dart';

/// Routes that open only directly after the PIN was entered on the step-up
/// gate ([PinRoutes.gate]). Open them with [pushAfterFreshPin].
const Set<String> freshPinRoutes = {
  SettingsRoutes.seed,
  SettingsRoutes.changePin,
};

/// Routes that set up a new wallet and make it the current one. They open
/// only while the app has no wallet; an existing wallet is removed first
/// (settings or the forgotten-PIN flow, both behind their own confirmation).
const Set<String> walletSetupRoutes = {
  OnboardingRoutes.welcome,
  OnboardingRoutes.createWallet,
  OnboardingRoutes.restoreWallet,
  OnboardingRoutes.verifySeed,
  OnboardingRoutes.debugAuth,
};

String? _freshPinGrant;

/// Opens [routeName] (one of [freshPinRoutes]) behind the PIN step-up gate.
///
/// The gate runs the normal PIN check with its lockout after failed attempts.
/// Only after it succeeds does this grant one navigation to [routeName] and
/// replace the gate with it. [pinRouteGuardRedirect] consumes the grant on the
/// very next navigation, so the route cannot be opened again without a new PIN.
Future<void> pushAfterFreshPin(
  BuildContext context, {
  required String routeName,
  String? description,
  Object? extra,
}) async {
  assert(freshPinRoutes.contains(routeName), '$routeName is not a fresh-PIN route');
  await context.pushNamed(
    PinRoutes.gate,
    extra: VerifyPinParams(
      description: description,
      onAuthenticated: () {
        _freshPinGrant = routeName;
        context.pushReplacementNamed(routeName, extra: extra);
      },
    ),
  );
}

/// Top-level redirect of the app router: links from outside the app first
/// ([appLinkSchemeRedirect]), then the PIN check ([pinRouteGuardRedirect]) for
/// every in-app navigation.
//
// @no-integration-test: OS-level link delivery and foregrounding can only be
// exercised on a real device, and no integration_test/ harness exists in this
// repo yet. The redirect is covered by widget tests in pin_route_guard_test.dart,
// router_config_pin_check_test.dart and app_link_invite_no_route_test.dart.
String? appRouterRedirect(GoRouterState state, GoRouter router) {
  final current = effectiveLocation(router.routerDelegate.currentConfiguration);
  return appLinkSchemeRedirect(state, current, router) ?? pinRouteGuardRedirect(state, current);
}

/// Drops a fresh-PIN grant that was not used yet.
@visibleForTesting
void clearFreshPinGrant() => _freshPinGrant = null;

/// Router-level PIN check, run by the top-level redirect on every navigation
/// after [appLinkSchemeRedirect].
///
/// URLs with a scheme are links from outside the app; [appLinkSchemeRedirect]
/// already turned them into a location that matches no route, so they are left
/// alone here. Every in-app navigation consumes the pending fresh-PIN grant,
/// whether it uses it or not. The decision itself is [resolvePinRouteGuard].
//
// @no-integration-test: OS-level link delivery can only be exercised on a real
// device, and no integration_test/ harness exists in this repo yet. The check
// is covered by widget tests in pin_route_guard_test.dart and
// router_config_pin_check_test.dart.
String? pinRouteGuardRedirect(GoRouterState state, String currentLocation) {
  if (state.uri.hasScheme) return null;
  final grant = _freshPinGrant;
  _freshPinGrant = null;
  final pin = getIt<PinAuthCubit>().state;
  // Read only when a decision needs it.
  HomeState home() => getIt<HomeBloc>().state;
  // The matched route pattern, not the raw path: a spelling go_router still
  // matches (a trailing slash, for example) resolves to the same pattern.
  final matched = state.fullPath;
  return resolvePinRouteGuard(
    path: matched == null || matched.isEmpty ? state.uri.path : matched,
    routeName: state.topRoute?.name,
    currentLocation: currentLocation,
    locationOf: state.namedLocation,
    isLocked: isAppLocked(
      isPinSetup: pin.isPinSetup,
      isPinVerified: pin.isPinVerified,
      hasWallet: () => home().hasWallet,
    ),
    isPinSetup: pin.isPinSetup,
    freshPinRoute: grant,
    hasWallet: () => home().hasWallet,
    isBitboxAddressRecoveryNeeded: () => home().bitboxAddressRecoveryNeeded,
  );
}

/// Whether the app is locked: a PIN is set, it was not entered since the last
/// lock, and there is a wallet to protect.
///
/// This is not the boot ladder (`resolveBootNavigation` in
/// `boot_navigation.dart`), and it does not replace it. The ladder reacts to
/// state changes and picks the next landing by walking its gates in order
/// (wallet loading, terms, onboarding, PIN setup, PIN entry, …). This check
/// answers one question on every navigation: may a page open while the wallet
/// is locked. It ignores the earlier gates on purpose, so a set PIN is always
/// asked first; the ladder then continues with the remaining gates after the
/// PIN entry. Without a wallet there is nothing to protect, and the ladder runs
/// the onboarding before any PIN exists.
bool isAppLocked({
  required bool isPinSetup,
  required bool isPinVerified,
  required bool Function() hasWallet,
}) => isPinSetup && !isPinVerified && hasWallet();

/// Pure decision of [pinRouteGuardRedirect]. Returns null to allow the
/// navigation to [path], or the location to go to instead.
///
/// - Locked ([isAppLocked]): every route except the PIN prompt leads to the
///   PIN prompt. When the PIN prompt is already showing, the user stays there.
/// - The PIN setup opens only while no PIN is set.
/// - A [freshPinRoutes] route opens only with the grant of
///   [pushAfterFreshPin] for exactly that route ([freshPinRoute]).
/// - A [walletSetupRoutes] route opens only while there is no wallet
///   ([hasWallet]).
/// - The BitBox address recovery opens only while the current wallet needs it
///   ([isBitboxAddressRecoveryNeeded]).
///
/// A denied navigation returns [appLinkUrl]: it matches no route, so go_router
/// hands it to [appLinkOnException], which keeps the current route
/// configuration. The user stays where they are, pushed routes and their
/// `extra` included — the same no-op as a path-carrying scheme URL.
///
/// [locationOf] maps a route name to its location (`GoRouterState.namedLocation`).
/// [routeName] is the name of the matched route (`GoRouterState.topRoute`).
String? resolvePinRouteGuard({
  required String path,
  required String? routeName,
  required String currentLocation,
  required String Function(String name) locationOf,
  required bool isLocked,
  required bool isPinSetup,
  required String? freshPinRoute,
  required bool Function() hasWallet,
  required bool Function() isBitboxAddressRecoveryNeeded,
}) {
  final verifyLocation = locationOf(PinRoutes.verify);
  if (isLocked) {
    if (path == verifyLocation) return null;
    final onVerify = Uri.parse(currentLocation).path == verifyLocation;
    return onVerify ? appLinkUrl : verifyLocation;
  }
  if (path == locationOf(PinRoutes.setup)) {
    return isPinSetup ? appLinkUrl : null;
  }
  if (routeName == AppRoutes.bitboxAddressRecovery) {
    return isBitboxAddressRecoveryNeeded() ? null : appLinkUrl;
  }
  if (walletSetupRoutes.contains(routeName) && hasWallet()) {
    return appLinkUrl;
  }
  for (final routeName in freshPinRoutes) {
    if (path == locationOf(routeName)) {
      return routeName == freshPinRoute ? null : appLinkUrl;
    }
  }
  return null;
}
