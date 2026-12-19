import 'package:flutter/material.dart';
import 'package:realunit_wallet/styles/colors.dart';

class PayQuoteAmountRow extends StatelessWidget {
  final String label;
  final String realu;
  final String chf;
  final String? also;

  const PayQuoteAmountRow({
    super.key,
    required this.label,
    required this.realu,
    required this.chf,
    this.also,
  });

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.35);
    final fiatStyle = small?.copyWith(color: RealUnitColors.neutral600);
    final Widget fiat = also == null
        ? Text(chf, textAlign: TextAlign.end, softWrap: true, style: fiatStyle)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(chf, textAlign: TextAlign.end, softWrap: true, style: fiatStyle),
              Text(also!, textAlign: TextAlign.end, softWrap: true, style: fiatStyle),
            ],
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          Text(
            label,
            softWrap: true,
            style: small?.copyWith(color: RealUnitColors.neutral500),
          ),
          Row(
            spacing: 12,
            children: [
              Flexible(
                child: Text(
                  realu,
                  softWrap: true,
                  style: small?.copyWith(
                    color: RealUnitColors.realUnitBlack,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Flexible(child: fiat),
            ],
          ),
        ],
      ),
    );
  }
}
