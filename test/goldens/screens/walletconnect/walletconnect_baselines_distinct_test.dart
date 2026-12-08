// Every WalletConnect surface has its own baseline, and that baseline is its
// handbook screenshot (CONTRIBUTING, golden rule). Two surfaces that render
// the same picture are one surface covered twice: the scanning baseline once
// showed the camera-permission message because its test never granted the
// permission. This test fails when two baselines are byte-identical.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no two WalletConnect baselines are the same picture', () {
    final directory = Directory('test/goldens/screens/walletconnect/goldens/macos');
    final baselines = directory.listSync().whereType<File>().where((file) => file.path.endsWith('.png')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    expect(baselines, isNotEmpty);

    final bytes = {for (final file in baselines) file.path: file.readAsBytesSync()};
    final duplicates = <String>[];
    for (var i = 0; i < baselines.length; i++) {
      for (var j = i + 1; j < baselines.length; j++) {
        final a = baselines[i].path;
        final b = baselines[j].path;
        if (listEquals(bytes[a], bytes[b])) duplicates.add('$a == $b');
      }
    }
    expect(duplicates, isEmpty);
  });
}
