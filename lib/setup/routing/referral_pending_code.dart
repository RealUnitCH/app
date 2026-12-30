import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:realunit_wallet/packages/io/normalize_referral_code.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';

/// SharedPreferences key for a referral/promo invite code delivered via
/// deeplink before the user is authenticated.
const String pendingReferralCodeKey = 'pending_referral_code';

/// SharedPreferences key for what is known about the code under
/// [pendingReferralCodeKey]: its kind and whether the user confirmed it.
/// It counts only while its `code` equals the stored code, so a code written
/// by an earlier app version (no record) is an unconfirmed code.
const String pendingReferralMetaKey = 'pending_referral_meta';

/// A stashed referral code.
@immutable
class PendingReferral {
  final String code;

  /// Kind of the link the code arrived with; null when it is not known (a
  /// typed code, or an install referrer with a `code` key).
  final ReferralLinkKind? kind;

  /// True when the user applied the code: Continue on the registration
  /// referral step, or the apply action of the confirmation. Only a confirmed
  /// code is ever bound.
  final bool confirmed;

  const PendingReferral({required this.code, this.kind, this.confirmed = false});

  @override
  bool operator ==(Object other) =>
      other is PendingReferral &&
      other.code == code &&
      other.kind == kind &&
      other.confirmed == confirmed;

  @override
  int get hashCode => Object.hash(code, kind, confirmed);

  @override
  String toString() => 'PendingReferral($code, $kind, confirmed: $confirmed)';
}

/// In-process stash mirroring [stashPendingPaymentDeeplink]: last-write-wins,
/// no queue. Survives warm-locked PIN screens within the same process.
PendingReferral? _pending;

/// Guards [takeConfirmedPendingReferralCode] across the first `await` so a
/// parallel boot bind cannot read prefs after memory was claimed.
bool _takingPendingReferralCode = false;

/// Invalidates an in-flight prefs write after take/clear/discard so a late
/// write cannot resurrect a code that was already bound.
int _stashGeneration = 0;

PendingReferral? _normalized(PendingReferral? entry) {
  if (entry == null) return null;
  final code = referralCodeFromInput(entry.code);
  if (code == null) return null;
  return PendingReferral(code: code, kind: entry.kind, confirmed: entry.confirmed);
}

PendingReferral? _readPrefs(SharedPreferences prefs) {
  final code = referralCodeFromInput(prefs.getString(pendingReferralCodeKey));
  if (code == null) return null;
  ReferralLinkKind? kind;
  var confirmed = false;
  try {
    final meta = jsonDecode(prefs.getString(pendingReferralMetaKey) ?? 'null');
    if (meta is Map<String, dynamic> && meta['code'] == code) {
      kind = ReferralLinkKind.values.asNameMap()[meta['kind']];
      confirmed = meta['confirmed'] == true;
    }
  } on FormatException {
    // An unreadable record counts as none: the code stays unconfirmed.
  }
  return PendingReferral(code: code, kind: kind, confirmed: confirmed);
}

Future<void> _writePrefs(SharedPreferences prefs, PendingReferral entry) async {
  await prefs.setString(
    pendingReferralMetaKey,
    jsonEncode({'code': entry.code, 'kind': entry.kind?.name, 'confirmed': entry.confirmed}),
  );
  await prefs.setString(pendingReferralCodeKey, entry.code);
}

Future<void> _removePrefs(SharedPreferences prefs) async {
  await prefs.remove(pendingReferralCodeKey);
  await prefs.remove(pendingReferralMetaKey);
}

/// Persist [code] for the bind after unlock or after KYC.
///
/// Sources: custom-scheme / https App Links and the Play install referrer
/// (unconfirmed: the user is asked before any bind), and the registration
/// field after Continue ([confirmed] true). If iOS drops the first open after
/// a fresh install, the user re-taps the invite link and this stash is filled
/// again — that re-tap path is intentional.
Future<void> stashPendingReferralCode(
  String code, {
  ReferralLinkKind? kind,
  bool confirmed = false,
}) async {
  final entry = _normalized(PendingReferral(code: code, kind: kind, confirmed: confirmed));
  if (entry == null) return;
  final gen = ++_stashGeneration;
  _pending = entry;
  final prefs = await SharedPreferences.getInstance();
  if (gen != _stashGeneration || _pending != entry) return;
  await _writePrefs(prefs, entry);
  if (gen != _stashGeneration || _pending != entry) {
    if (_readPrefs(prefs) == entry) {
      await _removePrefs(prefs);
    }
    final live = _normalized(_pending);
    if (live != null) {
      await _writePrefs(prefs, live);
    }
  }
}

/// Read-only peek (memory first, then SharedPreferences). Does not clear.
Future<PendingReferral?> peekPendingReferral() async {
  final live = _normalized(_pending);
  if (live != null) return live;
  final prefs = await SharedPreferences.getInstance();
  return _readPrefs(prefs);
}

/// The stashed code (see [peekPendingReferral]).
Future<String?> peekPendingReferralCode() async => (await peekPendingReferral())?.code;

/// Returns and clears the pending code (memory + SharedPreferences), but only
/// when the user confirmed it. An unconfirmed code stays stashed and null is
/// returned.
Future<String?> takeConfirmedPendingReferralCode() async {
  if (_takingPendingReferralCode) return null;
  _takingPendingReferralCode = true;
  try {
    final pause = debugPendingReferralBeforePrefs;
    if (pause != null) await pause();
    final prefs = await SharedPreferences.getInstance();
    final current = _normalized(_pending) ?? _readPrefs(prefs);
    if (current == null || !current.confirmed) return null;
    _pending = null;
    _stashGeneration++;
    await _removePrefs(prefs);
    return current.code;
  } finally {
    _takingPendingReferralCode = false;
  }
}

/// Marks the stash as confirmed by the user if it still holds [code]. A newer
/// distinct code that arrived meanwhile stays unconfirmed.
Future<void> confirmPendingReferralCodeIfEqual(String code) async {
  final current = await peekPendingReferral();
  if (current == null || current.code != code || current.confirmed) return;
  if (!pendingReferralCodeIsCurrent(code)) return;
  await stashPendingReferralCode(code, kind: current.kind, confirmed: true);
}

/// Changes with every [revokePendingReferralConfirmation] and
/// [clearPendingReferralCode]. A bind that is under way has taken the code out
/// of the stash; it compares this count to see whether the confirmation it read
/// still holds.
int get referralConfirmationRevocations => _revocations;
int _revocations = 0;

/// Keeps the stashed code but takes the user's confirmation back, so the code
/// is offered in a prompt again before it is bound. For a change to another
/// wallet: the user confirmed the code for the one they leave.
Future<void> revokePendingReferralConfirmation() async {
  _revocations++;
  try {
    final pause = debugPendingReferralBeforePrefs;
    if (pause != null) await pause();
    final current = await peekPendingReferral();
    if (current == null || !current.confirmed) return;
    if (!pendingReferralCodeIsCurrent(current.code)) return;
    await stashPendingReferralCode(current.code, kind: current.kind);
  } finally {
    // Again at the end: a bind that began meanwhile may still have read the
    // confirmation.
    _revocations++;
  }
}

/// Clears any stashed code without returning it.
Future<void> clearPendingReferralCode() async {
  _pending = null;
  _takingPendingReferralCode = false;
  _stashGeneration++;
  _revocations++;
  final prefs = await SharedPreferences.getInstance();
  await _removePrefs(prefs);
}

/// Drop the stash only if it still equals [code]. A newer distinct code
/// that landed after a successful bind is left for the next take.
Future<void> discardPendingReferralCodeIfEqual(String code) async {
  final capped = referralCodeFromInput(code);
  if (capped == null) return;
  if (_takingPendingReferralCode) return;
  _takingPendingReferralCode = true;
  try {
    final inMemory = _normalized(_pending)?.code;
    if (inMemory != null && inMemory != capped) return;
    final pause = debugPendingReferralBeforePrefs;
    if (pause != null) await pause();
    final prefs = await SharedPreferences.getInstance();
    final latest = _normalized(_pending)?.code;
    if (latest != null && latest != capped) return;
    final current = latest ?? _readPrefs(prefs)?.code;
    if (current != capped) return;
    _pending = null;
    _stashGeneration++;
    await _removePrefs(prefs);
  } finally {
    _takingPendingReferralCode = false;
  }
}

/// True when the in-memory stash is empty or already [code].
/// Deeplink writes hit memory before prefs, so this sees a newer code
/// that [peekPendingReferralCode] may still miss.
bool pendingReferralCodeIsCurrent(String code) {
  final live = _normalized(_pending)?.code;
  return live == null || live == code;
}

/// Test-only: seed the in-memory stash without touching SharedPreferences.
@visibleForTesting
void debugSetPendingReferralCodeSync(String? code, {bool confirmed = false}) {
  _pending = code == null ? null : PendingReferral(code: code, confirmed: confirmed);
  _takingPendingReferralCode = false;
  _stashGeneration++;
}

/// Test-only: pause take/discard after the in-process lock, or a revoke, before
/// prefs I/O.
@visibleForTesting
Future<void> Function()? debugPendingReferralBeforePrefs;
