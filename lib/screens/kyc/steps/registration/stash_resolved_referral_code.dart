import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';

/// Persist a code the user confirmed on the registration referral step for
/// the bind after authentication. The stored code counts as confirmed: no
/// second prompt.
///
/// Null means skip or invalid lookup: nothing is written. Last-write-wins: a
/// newer distinct stash must be guarded by
/// [TypedReferralStash.persistIfStillCurrent], not by this function.
Future<void> stashResolvedReferralCode(String? resolved, {ReferralLinkKind? kind}) async {
  final override = debugStashResolvedReferralCode;
  if (override != null) {
    await override(resolved);
    return;
  }
  if (resolved == null) return;
  await stashPendingReferralCode(resolved, kind: kind, confirmed: true);
}

@visibleForTesting
Future<void> Function(String? resolved)? debugStashResolvedReferralCode;

/// Test-only: run after the first peek in [TypedReferralStash.persistIfStillCurrent]
/// so a deeplink can land before the synchronous recheck.
@visibleForTesting
Future<void> Function()? debugTypedReferralAfterPeek;

/// The code of the registration referral field.
///
/// Typing, pasting, looking up and leaving the step store nothing. Only
/// [confirm] (Continue on the step) writes the code, as confirmed by the
/// user; [skip] takes such a write back and leaves a deeplink stash that was
/// there before as it was. [persistIfStillCurrent] must run before submit so
/// a crash after backend accept still has the confirmed code in prefs.
class TypedReferralStash {
  /// The code the field currently resolves to (memory only).
  String? resolved;

  /// The code written by the last [confirm], if any.
  String? _confirmed;

  /// The stash as it was before this page wrote the first time.
  PendingReferral? _before;
  bool _wrote = false;

  Future<void> _inflight = Future<void>.value();

  void onResolved(String? code) => resolved = code;

  /// Continue: store [resolved] as confirmed, or take an earlier confirmation
  /// back when the field no longer resolves to a code.
  Future<void> confirm() {
    final code = resolved;
    return _enqueue(() => code == null ? _revert() : _confirm(code));
  }

  /// Skip: drop the field code and take an earlier confirmation back.
  Future<void> skip() {
    resolved = null;
    return _enqueue(_revert);
  }

  Future<void> awaitIdle() => _inflight;

  /// Wait for in-flight writes, then write the confirmed code again only if
  /// the stash is empty or still this code. A newer deeplink is left in place.
  Future<void> persistIfStillCurrent() async {
    await awaitIdle();
    final code = _confirmed;
    if (code == null) return;
    try {
      final latest = await peekPendingReferralCode();
      if (latest != null && latest != code) return;
      final pause = debugTypedReferralAfterPeek;
      if (pause != null) await pause();
      if (!pendingReferralCodeIsCurrent(code)) return;
      await stashResolvedReferralCode(code, kind: _kindFor(code));
    } catch (e) {
      developer.log('Failed to persist typed referral code: $e');
    }
  }

  Future<void> _enqueue(Future<void> Function() step) {
    _inflight = _inflight.then((_) async {
      try {
        await step();
      } catch (e) {
        developer.log('Failed to persist typed referral code: $e');
      }
    });
    return _inflight;
  }

  ReferralLinkKind? _kindFor(String code) => _before?.code == code ? _before?.kind : null;

  Future<void> _confirm(String code) async {
    if (!_wrote) {
      _before = await peekPendingReferral();
      _wrote = true;
    }
    _confirmed = code;
    await stashResolvedReferralCode(code, kind: _kindFor(code));
  }

  /// Takes the last confirmation back. An earlier stash (a link code, also
  /// one with another code than the confirmed one) is written back with its
  /// own code, kind and confirmed flag while the stash still holds the code
  /// this step confirmed; a newer code that replaced it stays.
  Future<void> _revert() async {
    final code = _confirmed;
    _confirmed = null;
    if (code == null) return;
    final before = _before;
    if (before == null) {
      await discardPendingReferralCodeIfEqual(code);
      return;
    }
    final current = await peekPendingReferral();
    if (current == null || current.code != code) return;
    if (!pendingReferralCodeIsCurrent(code)) return;
    await stashPendingReferralCode(before.code, kind: before.kind, confirmed: before.confirmed);
  }
}
