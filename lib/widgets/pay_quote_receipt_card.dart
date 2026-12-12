import 'package:flutter/material.dart';
import 'package:realunit_wallet/styles/colors.dart';

class PayQuoteReceiptCard extends StatelessWidget {
  final List<Widget> children;

  const PayQuoteReceiptCard({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      rows.add(children[i]);
      if (i < children.length - 1) {
        rows.add(
          const Divider(
            height: 1,
            indent: 16,
            endIndent: 16,
            color: RealUnitColors.neutral200,
          ),
        );
      }
    }
    return Container(
      decoration: BoxDecoration(
        color: RealUnitColors.neutral50,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(children: rows),
    );
  }
}
