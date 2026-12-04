import 'package:flutter/foundation.dart';

/// One-shot marker that the wallet loaded last was created in this session
/// (create flow: seed generated, written down and verified), not restored from
/// a seed, paired from a BitBox or loaded at boot.
///
/// `HomeBloc` sets it on `LoadWalletEvent(isNewWallet: true)` — dispatched only
/// by the verify-seed step of the create flow — and clears it on every other
/// wallet load and on wallet delete. `applyBootNavAction` takes it at the first
/// post-unlock terminal landing: on the dashboard landing it pushes the KYC
/// flow on top of the dashboard; a restore or stay landing drops it unused.
///
/// It lives in memory only, on purpose: an existing install or any later app
/// start never has it, so neither can be forced into KYC.
bool _kycAfterOnboardingPending = false;

/// Whether the automatic KYC entry of this session has shown the user a real
/// step (its first check settled on anything but a failure). Until then a
/// re-lock restores the entry with its marker, so a failing check after the
/// unlock still closes quietly; afterwards the user was working in the flow
/// and a restore brings back the normal entry (see `resumeCaptureFor`).
bool _onboardingKycStepShown = false;

/// Marks that the next dashboard landing should open the KYC flow.
void markKycAfterOnboarding() {
  _kycAfterOnboardingPending = true;
  _onboardingKycStepShown = false;
}

/// Records that the automatic KYC entry has shown the user a real step.
void markOnboardingKycStepShown() {
  _onboardingKycStepShown = true;
}

/// Whether the automatic KYC entry has shown the user a real step.
bool onboardingKycStepShown() => _onboardingKycStepShown;

/// Resets the step-shown flag (tests only).
@visibleForTesting
void debugResetOnboardingKycStepShown() {
  _onboardingKycStepShown = false;
}

/// Returns whether the marker was set and clears it in the same call.
bool takeKycAfterOnboarding() {
  final pending = _kycAfterOnboardingPending;
  _kycAfterOnboardingPending = false;
  return pending;
}

/// Clears the marker without reading it.
void clearKycAfterOnboarding() {
  _kycAfterOnboardingPending = false;
}

/// Reads the marker without clearing it.
@visibleForTesting
bool peekKycAfterOnboarding() => _kycAfterOnboardingPending;
