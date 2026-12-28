import 'dart:async';

import 'package:alchemist/alchemist.dart';
import 'package:realunit_wallet/styles/themes.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  return AlchemistConfig.runWithConfig(
    config: AlchemistConfig(
      theme: realUnitTheme,
      platformGoldensConfig: PlatformGoldensConfig(
        enabled: true,
        // Linux renders the committed baselines in CI. macOS stays in the set
        // because the golden files do not load on a host without a variant.
        platforms: {HostPlatform.linux, HostPlatform.macOS},
        // One folder for every host. It keeps the name of the former render
        // host, because the handbook and its scripts name these paths, see
        // `docs/visual-regression-tests.md`.
        filePathResolver: (fileName, _) => 'goldens/macos/$fileName.png',
        renderShadows: true,
      ),
      ciGoldensConfig: const CiGoldensConfig(enabled: false),
    ),
    run: () async => testMain(),
  );
}
