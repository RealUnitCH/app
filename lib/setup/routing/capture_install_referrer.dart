import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:realunit_wallet/packages/io/install_referrer_port.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// SharedPreferences flag: the Play referrer has been read for this install.
const String installReferrerConsumedKey = 'install_referrer_consumed';

/// Reads the Play install referrer once per install and stashes an invite
/// or promo code, unconfirmed, for the confirmation after unlock.
///
/// A null read (Play not ready, the native 3s timeout) and a hung read (timed
/// out in Dart so [finishSetup] cannot stall) leave the consumed flag unset so
/// the next cold start can retry. Any other failure of the read, and every
/// referrer that was read, sets the flag: a referrer that cannot be read or
/// stashed must not break each later app start again.
///
/// [stash] is replaced in tests to make storing the code fail.
Future<void> captureInstallReferrer({
  required SharedPreferences prefs,
  required InstallReferrerPort port,
  @visibleForTesting
  Future<void> Function(String code, {ReferralLinkKind? kind}) stash = stashPendingReferralCode,
}) async {
  if (prefs.getBool(installReferrerConsumedKey) == true) return;

  final String? raw;
  try {
    // Native already replies null after 3s. A Dart budget slightly above
    // that unsticks finishSetup if the channel never returns.
    raw = await port.readInstallReferrer().timeout(
      const Duration(seconds: 4),
    );
  } on TimeoutException {
    return;
  } catch (_) {
    await _markConsumed(prefs);
    return;
  }

  // Native replies null on timeout / Play not ready. Do not consume — the
  // next cold start must retry or a late referrer is lost forever.
  if (raw == null) return;

  try {
    final result = readInstallReferrer(raw);
    final code = result.code;
    if (code != null) {
      await stash(code, kind: result.kind);
    }
  } catch (_) {
    // Stashing failed; the referrer is still consumed below.
  }
  await _markConsumed(prefs);
}

Future<void> _markConsumed(SharedPreferences prefs) async {
  try {
    await prefs.setBool(installReferrerConsumedKey, true);
  } catch (_) {
    // A failed write only means the referrer is read again next start.
  }
}
