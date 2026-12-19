import 'package:flutter/material.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/widgets/buttons/app_filled_button.dart';

/// Asks before a code that arrived from outside the app (a link, an intent,
/// the install referrer) is bound. Pops `true` only from the apply action;
/// Not now, the system back button and a lost route pop nothing, and nothing
/// is bound then.
///
/// The body names the code and, when the link said so, whether it is an
/// invitation or a promo code. Not now has the keyboard focus so a stray
/// Enter does not redeem the code.
class ReferralConfirmCodeDialog extends StatelessWidget {
  final String code;
  final ReferralLinkKind? kind;

  const ReferralConfirmCodeDialog({super.key, required this.code, this.kind});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final body = switch (kind) {
      ReferralLinkKind.invite => s.referralConfirmBodyInvite(code),
      ReferralLinkKind.promo => s.referralConfirmBodyPromo(code),
      null => s.referralConfirmBodyCode(code),
    };
    return AlertDialog(
      title: Text(s.referralConfirmTitle),
      content: SingleChildScrollView(child: Text(body)),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(s.referralConfirmLater),
        ),
        AppFilledButton(
          label: s.referralConfirmApply,
          fullWidth: false,
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }
}
