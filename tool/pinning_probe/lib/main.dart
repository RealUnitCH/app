import 'package:flutter/widgets.dart';

/// The probe has no UI of its own: the on-device test in
/// `integration_test/` drives the pinning library directly.
void main() {
  runApp(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: Text('pinning probe')),
    ),
  );
}
