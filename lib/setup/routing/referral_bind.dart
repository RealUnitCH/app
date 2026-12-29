import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/api_exception.dart';
import 'package:realunit_wallet/packages/service/dfx/models/referral/dto/referral_bind_result_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_referral_service.dart';
import 'package:realunit_wallet/packages/service/dfx/referral_lookup_status.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/screens/referral/referral_bind_error_dialog.dart';
import 'package:realunit_wallet/screens/referral/referral_bind_invite_recognized_dialog.dart';
import 'package:realunit_wallet/screens/referral/referral_bind_promo_dialog.dart';
import 'package:realunit_wallet/screens/referral/referral_bind_unavailable_dialog.dart';
import 'package:realunit_wallet/screens/referral/referral_confirm_code_dialog.dart';
import 'package:realunit_wallet/screens/referral/referral_error_message.dart';
import 'package:realunit_wallet/setup/di.dart';
import 'package:realunit_wallet/setup/routing/effective_location.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';

Future<void>? _bindInFlightFuture;

@visibleForTesting
void debugResetBindInFlight() {
  _bindInFlightFuture = null;
}

/// Binds a KYC-deferred stash after the `/kyc` route leaves the stack.
class BindReferralOnKycExit extends StatefulWidget {
  final Widget child;

  const BindReferralOnKycExit({super.key, required this.child});

  @override
  State<BindReferralOnKycExit> createState() => _BindReferralOnKycExitState();
}

class _BindReferralOnKycExitState extends State<BindReferralOnKycExit> {
  GoRouter? _router;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _router = GoRouter.of(context);
  }

  @override
  void dispose() {
    final router = _router;
    if (router != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(bindPendingReferralCode(router));
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

bool _pathIsKyc(String location) {
  final path = Uri.tryParse(location)?.path ?? location;
  return path == '/kyc' || path.startsWith('/kyc/');
}

bool _isKycLocation(GoRouter router) {
  try {
    final config = router.routerDelegate.currentConfiguration;
    if (_pathIsKyc(effectiveLocation(config))) return true;
    for (final match in config.matches) {
      if (_pathIsKyc(match.matchedLocation)) return true;
      if (match is ImperativeRouteMatch && _pathIsKyc(match.matches.uri.toString())) {
        return true;
      }
    }
    return false;
  } catch (_) {
    return false;
  }
}

/// True while a PIN is set up and verified. Without a [PinAuthCubit] (before
/// DI is ready) the app counts as locked.
bool _isUnlocked() {
  if (!getIt.isRegistered<PinAuthCubit>()) return false;
  final pinState = getIt<PinAuthCubit>().state;
  return pinState.isPinSetup && pinState.isPinVerified;
}

/// The single bind entry: binds the stashed referral code once the session
/// is unlocked. Every trigger (dashboard landing, restore, KYC exit, a warm
/// link) goes through here, so nothing is bound and no prompt is shown while
/// the app is locked; the stash waits for the next landing after unlock.
///
/// A code that arrived from outside (link, intent, install referrer) is
/// bound only after the user applied it in [ReferralConfirmCodeDialog]. Not
/// now leaves the code stashed, unconfirmed, for the next prompt (next
/// unlock landing, KYC exit or next link). A code the user entered or
/// accepted on the registration referral step with Continue is already
/// confirmed and bound without a prompt.
///
/// Shows the API campaign text for promo binds. Invite binds show the same
/// recognition copy as registration (`referralInviteRecognized`) when the
/// payload includes [ReferralBindResultDto.inviterName]. The invitee is not
/// sent to the referrer overview (they are not the host).
///
/// The stash is taken before POST so a dashboard boot bind cannot send the
/// same code in parallel. A second call while a prompt or POST is in flight
/// waits for the running one instead of taking. Transport / 5xx / 401 / 429
/// and an unmounted NestJS route (`Cannot POST …`) put the code back so the
/// next dashboard landing can retry, without overwriting a newer stashed code,
/// and show the unavailable copy once (Retry binds the same code again on that
/// dialog in the loading state; Close waits for the next landing). 4xx
/// business rejections (invalid, self-referral, already bound, stacking) drop
/// it — retrying those on every unlock would loop forever — and show the
/// invalid-code copy once. If the navigator is not attached yet (dashboard
/// boot bind), that dialog is shown on the next frame instead of dropped.
/// After a finished bind, a leftover stash is handled next so a later
/// deeplink is not stuck behind a spent POST.
///
/// The user confirms a code for the open wallet. When another wallet opens
/// before the bind succeeded, the code goes back unconfirmed and without a
/// dialog, whatever the error, and the next landing asks for that wallet.
Future<void> bindPendingReferralCode(GoRouter router) async {
  if (!_isUnlocked()) return;
  if (_isKycLocation(router)) return;
  final inFlightFuture = _bindInFlightFuture;
  if (inFlightFuture != null) return inFlightFuture;
  final bindFuture = _drainPendingReferralCodes(router);
  _bindInFlightFuture = bindFuture;
  try {
    await bindFuture;
  } finally {
    if (identical(_bindInFlightFuture, bindFuture)) {
      _bindInFlightFuture = null;
    }
  }
}

Future<void> _drainPendingReferralCodes(GoRouter router) async {
  while (true) {
    if (!_isUnlocked()) return;
    final revocations = referralConfirmationRevocations;
    final pending = await peekPendingReferral();
    if (pending == null) return;
    if (!pending.confirmed) {
      final applied = await _confirmCode(router, pending);
      if (!applied) return;
      await confirmPendingReferralCodeIfEqual(pending.code);
      continue;
    }
    if (!_isUnlocked() || _isKycLocation(router)) return;
    // Take before POST so a parallel boot bind cannot send the same code twice.
    final resolved = await takeConfirmedPendingReferralCode();
    if (resolved == null) {
      final leftover = await peekPendingReferral();
      if (leftover == null || leftover.code == pending.code) return;
      continue;
    }
    final retryLater = await _bindTakenCode(router, resolved, revocations);
    if (retryLater) return;
    await discardPendingReferralCodeIfEqual(resolved);
  }
}

/// Shows [ReferralConfirmCodeDialog] for [pending] and returns true only when
/// the user applied the code while the app is still unlocked. Without an
/// attached navigator nothing is shown and nothing is applied.
///
/// The prompt waits for the end of the current frame: a landing that has just
/// called `go` rebuilds the page stack in that frame, and a dialog pushed
/// before it would be removed together with the old page.
Future<bool> _confirmCode(GoRouter router, PendingReferral pending) async {
  if (router.routerDelegate.navigatorKey.currentContext == null) return false;
  await WidgetsBinding.instance.endOfFrame;
  final ctx = router.routerDelegate.navigatorKey.currentContext;
  if (ctx == null || !ctx.mounted || !_isUnlocked()) return false;
  final applied = await showDialog<bool>(
    context: ctx,
    barrierDismissible: false,
    builder: (_) => ReferralConfirmCodeDialog(code: pending.code, kind: pending.kind),
  );
  return applied == true;
}

/// Puts [code] back unless a newer one is stashed. It stays confirmed only
/// while the confirmation read at [revocations] still holds.
Future<void> _putBack(String code, int revocations) async {
  if (await peekPendingReferralCode() != null) return;
  await stashPendingReferralCode(
    code,
    confirmed: revocations == referralConfirmationRevocations,
  );
}

/// Binds [resolved], which the user confirmed at [revocations]. Returns true
/// when the code waits for a later landing.
Future<bool> _bindTakenCode(GoRouter router, String resolved, int revocations) async {
  if (revocations != referralConfirmationRevocations) {
    await _putBack(resolved, revocations);
    return true;
  }
  try {
    final result = await getIt<RealUnitReferralService>().bind(code: resolved);
    await _showPromoBindDialog(router, result);
    return false;
  } catch (error) {
    if (revocations != referralConfirmationRevocations) {
      await _putBack(resolved, revocations);
      return true;
    }
    if (_shouldRetryBind(error)) {
      await _putBack(resolved, revocations);
      final popped = await _showUnavailableBindDialog(router, resolved, revocations);
      if (popped is ReferralBindResultDto) {
        await _showPromoBindDialog(router, popped);
        return false;
      }
      if (popped != null) {
        await _showInvalidBindDialog(router, popped);
        return false;
      }
      return true;
    }
    await _showInvalidBindDialog(router, error);
    return false;
  }
}

/// Show [show] now, or on the next frame if the navigator is not attached
/// yet. Does not wait for that frame so unit tests that never pump do not
/// hang; a widget tree that pumps afterwards still gets the dialog.
Future<void> _withBindContext(
  GoRouter router,
  Future<void> Function(BuildContext ctx) show,
) async {
  final ctx = router.routerDelegate.navigatorKey.currentContext;
  if (ctx != null && ctx.mounted) {
    await show(ctx);
    return;
  }
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final next = router.routerDelegate.navigatorKey.currentContext;
    if (next == null || !next.mounted) return;
    unawaited(show(next));
  });
}

Future<void> _showPromoBindDialog(
  GoRouter router,
  ReferralBindResultDto result,
) {
  return _withBindContext(router, (ctx) async {
    if (result.isPromo) {
      final lang = Localizations.localeOf(ctx).languageCode;
      final text = result.campaignTextForLocale(lang);
      if (text == null || text.isEmpty) return;
      final textLang = result.campaignTextLang(lang);
      await showDialog<void>(
        context: ctx,
        barrierDismissible: false,
        builder: (dialogContext) => ReferralBindPromoDialog(
          campaignText: text,
          textLang: textLang,
        ),
      );
      return;
    } else if (result.isInvite) {
      final inviter = result.displayInviterName;
      if (inviter == null) return;
      await showDialog<void>(
        context: ctx,
        barrierDismissible: false,
        builder: (dialogContext) => ReferralBindInviteRecognizedDialog(
          inviterName: inviter,
        ),
      );
      return;
    } else {
      return;
    }
  });
}

Future<Object?> _showUnavailableBindDialog(
  GoRouter router,
  String code,
  int revocations,
) async {
  Object? popped;
  Future<void> present(BuildContext ctx, {required bool awaited}) async {
    popped = await showDialog<Object>(
      context: ctx,
      barrierDismissible: false,
      builder: (dialogContext) => _UnavailableBindDialog(
        code: code,
        revocations: revocations,
        router: router,
        awaited: awaited,
      ),
    );
  }

  final ctx = router.routerDelegate.navigatorKey.currentContext;
  if (ctx != null && ctx.mounted) {
    await present(ctx, awaited: true);
    return popped;
  }
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final next = router.routerDelegate.navigatorKey.currentContext;
    if (next == null || !next.mounted) return;
    unawaited(present(next, awaited: false));
  });
  return null;
}

class _UnavailableBindDialog extends StatefulWidget {
  final String code;

  /// [referralConfirmationRevocations] when the confirmation of [code] was
  /// read.
  final int revocations;
  final GoRouter router;
  final bool awaited;

  const _UnavailableBindDialog({
    required this.code,
    required this.revocations,
    required this.router,
    required this.awaited,
  });

  @override
  State<_UnavailableBindDialog> createState() => _UnavailableBindDialogState();
}

class _UnavailableBindDialogState extends State<_UnavailableBindDialog> {
  bool _retrying = false;

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    // Retry binds the code the user confirmed, never a newer stashed one: a
    // code that arrived meanwhile is offered in its own prompt later.
    final code = widget.code;
    bool walletChanged() => widget.revocations != referralConfirmationRevocations;
    // Retry is no confirmation for another wallet: the dialog closes and the
    // next landing asks.
    Future<void> keepForLater() async {
      await _putBack(code, widget.revocations);
      if (!mounted) return;
      if (walletChanged()) {
        Navigator.of(context).pop();
      } else {
        setState(() => _retrying = false);
      }
    }

    if (walletChanged() || !_isUnlocked()) return keepForLater();
    await discardPendingReferralCodeIfEqual(code);
    if (walletChanged()) return keepForLater();
    Object? popped;
    try {
      popped = await getIt<RealUnitReferralService>().bind(code: code);
    } catch (error) {
      if (walletChanged() || _shouldRetryBind(error)) return keepForLater();
      popped = error;
    }
    if (!mounted) return;
    Navigator.of(context).pop(popped);
    if (widget.awaited) return;
    if (popped is ReferralBindResultDto) {
      final result = popped;
      unawaited(() async {
        await _showPromoBindDialog(widget.router, result);
        await bindPendingReferralCode(widget.router);
      }());
    } else {
      unawaited(_showInvalidBindDialog(widget.router, popped));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ReferralBindUnavailableDialog(
      retrying: _retrying,
      onRetry: _retry,
      onClose: () => Navigator.of(context).pop(),
    );
  }
}

Future<void> _showInvalidBindDialog(GoRouter router, Object error) {
  final token = referralErrorMessage(error);
  return _withBindContext(router, (ctx) async {
    await showDialog<void>(
      context: ctx,
      barrierDismissible: false,
      builder: (dialogContext) => ReferralBindErrorDialog(token: token),
    );
  });
}

bool _shouldRetryBind(Object error) {
  if (error is FormatException || error is TypeError) return false;
  if (error is TimeoutException) return true;
  if (error is http.ClientException) return true;
  if (error.runtimeType.toString() == 'SocketException') return true;
  if (error is! ApiException) return false;
  if (isReferralRouteMissing(error.message)) return true;
  final status = error.statusCode;
  if (status == null) return true;
  return status >= 500 || status == 401 || status == 408 || status == 429;
}

/// Deferred handling of a code from a warm link, used from redirects: stashes
/// it unconfirmed after the frame, then offers it through
/// [bindPendingReferralCode], which checks the PIN unlock itself.
void scheduleReferralBind(GoRouter router, String code, {ReferralLinkKind? kind}) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(() async {
      await stashPendingReferralCode(code, kind: kind);
      await bindPendingReferralCode(router);
    }());
  });
}
