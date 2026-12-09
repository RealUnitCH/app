import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/wallet/exceptions/signing_cancelled_exception.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_service.dart';
import 'package:realunit_wallet/setup/di.dart';
import 'package:realunit_wallet/styles/colors.dart';
import 'package:realunit_wallet/widgets/scrollable_actions_layout.dart';

/// How long the buttons wait after a newer prompt replaced the shown one.
const walletConnectPromptSettle = Duration(milliseconds: 800);

/// Destination of a WalletConnect QR / deeplink pairing. A session lives only
/// while this page is open: it is the one place that can show a request, so
/// leaving it disconnects.
class WalletConnectSessionPage extends StatefulWidget {
  final String? pairingUri;
  final WalletConnectUserPrompt? initialPrompt;

  /// Origin of an already approved session; starts the page in its connected
  /// state.
  final String? initialConnectedOrigin;

  const WalletConnectSessionPage({
    super.key,
    this.pairingUri,
    this.initialPrompt,
    this.initialConnectedOrigin,
  });

  @override
  State<WalletConnectSessionPage> createState() => _WalletConnectSessionPageState();
}

class _WalletConnectSessionPageState extends State<WalletConnectSessionPage> {
  // Read once: dispose must not look the service up again.
  final WalletConnectService _service = getIt<WalletConnectService>();

  StreamSubscription<WalletConnectUserPrompt>? _prompts;
  StreamSubscription<WalletConnectServiceError>? _errors;
  WalletConnectUserPrompt? _prompt;
  String? _connectedOrigin;
  bool _busy = false;

  /// The prompt [_approve] or [_reject] is answering right now.
  WalletConnectUserPrompt? _answering;

  /// True for a moment after a newer prompt replaced the shown one, so a tap
  /// meant for the old prompt cannot answer the new one.
  bool _settling = false;
  Timer? _settleTimer;


  @override
  void initState() {
    super.initState();
    _prompt = widget.initialPrompt;
    _connectedOrigin = widget.initialConnectedOrigin;
    _prompts = _service.prompts.listen((prompt) {
      if (!mounted) return;
      if (_closeWhenShown) {
        // This page is about to close and shows nothing: answer the prompt
        // now instead of leaving the dApp waiting until the page is gone.
        unawaited(_service.rejectPrompt(prompt).catchError((Object _) {}));
        return;
      }
      final replaced = _prompt;
      final isReplacement = replaced != null && !identical(replaced, prompt);
      setState(() {
        _prompt = prompt;
        if (isReplacement) _settling = true;
      });
      if (isReplacement) {
        _settleTimer?.cancel();
        _settleTimer = Timer(walletConnectPromptSettle, () {
          if (mounted) setState(() => _settling = false);
        });
      }
      // Only one prompt is shown: answer the one it replaces instead of
      // leaving it to expire on the dApp side.
      if (replaced != null && !identical(replaced, prompt) && !identical(replaced, _answering)) {
        unawaited(_service.rejectPrompt(replaced).catchError((Object _) {}));
      }
    });
    _errors = _service.errors.listen((error) {
      if (!mounted) return;
      final message = switch (error.type) {
        WalletConnectServiceErrorType.unsupportedProvider =>
          S.of(context).walletConnectUnsupportedProvider,
        WalletConnectServiceErrorType.invalidVerification =>
          S.of(context).walletConnectInvalidVerification,
        WalletConnectServiceErrorType.unsupportedMethod =>
          S.of(context).walletConnectUnsupportedMethod,
        WalletConnectServiceErrorType.sendTransactionUnsupported =>
          S.of(context).walletConnectSendTransactionUnsupported,
        WalletConnectServiceErrorType.signingFailed => S.of(context).walletConnectSigningFailed,
        WalletConnectServiceErrorType.sessionEnded => S.of(context).walletConnectSessionEnded,
      };
      _showError(message);
      if (error.type == WalletConnectServiceErrorType.unsupportedProvider ||
          error.type == WalletConnectServiceErrorType.invalidVerification ||
          error.type == WalletConnectServiceErrorType.sessionEnded) {
        _close();
      }
    });
    final uri = widget.pairingUri;
    if (uri != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_pair(uri));
      });
    } else if (_prompt == null && _connectedOrigin == null) {
      // Opened without a pairing, for example restored by its location after
      // a re-lock: its session ended with the earlier page, nothing arrives.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _close();
      });
    }
  }

  /// Set when the page must close while another route covers it.
  bool _closeWhenShown = false;

  /// Closes this page. Covered by another route, it closes once it is on top
  /// again: popping now would close the covering screen, and removing a
  /// router page lets the router build it again, which would pair again.
  void _close() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || route.isCurrent) {
      unawaited(Navigator.of(context).maybePop());
      return;
    }
    setState(() {
      _closeWhenShown = true;
      _prompt = null;
      _connectedOrigin = null;
    });
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: RealUnitColors.status.red600,
      ),
    );
  }

  Future<void> _pair(String uri) async {
    try {
      await _service.pair(uri);
    } on FormatException {
      if (!mounted) return;
      _showError(S.of(context).walletConnectInvalidUri);
      _close();
    } catch (_) {
      if (!mounted) return;
      _showError(S.of(context).walletConnectPairingFailed);
      _close();
    }
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    unawaited(_prompts?.cancel());
    unawaited(_errors?.cancel());
    // Without this page no request can be shown, so the session ends here.
    unawaited(_service.reset().catchError((Object _) {}));
    super.dispose();
  }

  Future<void> _approve() async {
    // A tap can land in the frame before the replaced prompt's buttons are
    // rebuilt as disabled; it must not answer the newer prompt.
    if (_settling) return;
    final prompt = _prompt;
    if (prompt == null) return;
    _answering = prompt;
    setState(() => _busy = true);
    try {
      await _service.approvePrompt(prompt);
      // A newer prompt may have arrived while approve awaited unlock/relay.
      if (mounted && identical(_prompt, prompt)) {
        setState(() {
          _connectedOrigin = prompt.originUrl ?? _connectedOrigin;
          _prompt = null;
        });
      }
    } on SigningCancelledException {
      if (!mounted) return;
      if (identical(_prompt, prompt)) {
        _close();
      }
    } catch (_) {
      if (!mounted) return;
      _showError(S.of(context).walletConnectApproveFailed);
    } finally {
      _answering = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reject() async {
    if (_settling) return;
    final prompt = _prompt;
    if (prompt == null) {
      _close();
      return;
    }
    _answering = prompt;
    setState(() => _busy = true);
    try {
      await _service.rejectPrompt(prompt);
      if (mounted && identical(_prompt, prompt)) {
        _close();
      }
    } catch (_) {
      // The relay did not take the answer; the page closes either way and
      // the dApp's request expires.
      if (mounted && identical(_prompt, prompt)) {
        _close();
      }
    } finally {
      _answering = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // ModalRoute.of rebuilds this page when it becomes the top route again.
    if (_closeWhenShown && (ModalRoute.of(context)?.isCurrent ?? false)) {
      _closeWhenShown = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(Navigator.of(context).maybePop());
      });
    }
    final prompt = _prompt;
    final connectedOrigin = _connectedOrigin;
    return Scaffold(
      appBar: AppBar(title: Text(S.of(context).walletConnectConnect)),
      body: SafeArea(
        child: switch ((prompt, connectedOrigin)) {
          (null, null) => const Center(child: CupertinoActivityIndicator()),
          (null, final String origin) => ScrollableActionsLayout(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            body: _connectedBody(context, origin),
            actions: [
              OutlinedButton(
                // Leaving the page ends the session (see dispose).
                onPressed: _close,
                child: Text(S.of(context).walletConnectDisconnect),
              ),
            ],
          ),
          (final WalletConnectUserPrompt prompt, _) => ScrollableActionsLayout(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            body: _promptBody(context, prompt),
            actions: [
              FilledButton(
                onPressed: _busy || _settling ? null : _approve,
                child: Text(
                  prompt is WalletConnectRequestPrompt
                      ? S.of(context).walletConnectSign
                      : S.of(context).walletConnectApprove,
                ),
              ),
              OutlinedButton(
                onPressed: _busy || _settling ? null : _reject,
                child: Text(S.of(context).walletConnectReject),
              ),
            ],
          ),
        },
      ),
    );
  }

  Widget _connectedBody(BuildContext context, String origin) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text(
          S.of(context).walletConnectConnectedTitle,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        Text(origin),
        Text(S.of(context).walletConnectConnectedInfo),
      ],
    );
  }

  Widget _promptBody(BuildContext context, WalletConnectUserPrompt prompt) {
    switch (prompt) {
      case WalletConnectProposalPrompt():
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(
              S.of(context).walletConnectProposalTitle(prompt.proposal.proposerName),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text(prompt.proposal.originUrl ?? ''),
            Text(S.of(context).walletConnectConfirmOnlyOwn),
          ],
        );
      case WalletConnectRequestPrompt():
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(
              S.of(context).walletConnectSignTitle,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text(prompt.originUrl ?? ''),
            Text(prompt.messagePreview),
            Text(S.of(context).walletConnectConfirmOnlyOwn),
          ],
        );
    }
  }
}
