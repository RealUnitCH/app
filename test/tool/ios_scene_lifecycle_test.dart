// Guards the iOS UIScene lifecycle wiring.
//
// Apps built with the iOS 27 SDK must adopt the UIScene lifecycle, or they
// crash at launch. Under that lifecycle the scene owns the window, so the app
// delegate has no `rootViewController` at launch: the plugins, the backup
// exclusion channel and the seed key channel are registered on the implicit
// engine instead (Flutter 3.41.6 app template). Deep links, also on a cold
// start, reach the framework through `FlutterSceneDelegate` only while
// `FlutterDeepLinkingEnabled` is set. None of this runs in `flutter test`, so
// this test reads the checked-in native files and fails when the wiring drifts.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const infoPlistPath = 'ios/Runner/Info.plist';
const appDelegatePath = 'ios/Runner/AppDelegate.swift';
const sceneDelegatePath = 'ios/Runner/SceneDelegate.swift';
const pbxprojPath = 'ios/Runner.xcodeproj/project.pbxproj';
const podfilePath = 'ios/Podfile';

String readRepoFile(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    fail('$path is missing');
  }
  return file.readAsStringSync();
}

String withoutWhitespace(String text) => text.replaceAll(RegExp(r'\s+'), '');

/// Drops Swift `//` and `///` comment lines, so the checks read code only.
String withoutLineComments(String source) => source
    .split('\n')
    .where((line) => !line.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  test(
    'Info.plist declares one Flutter window scene with the SceneDelegate',
    () {
      final plist = withoutWhitespace(readRepoFile(infoPlistPath));

      expect(plist, contains('<key>UIApplicationSceneManifest</key>'));
      expect(
        plist,
        contains('<key>UIApplicationSupportsMultipleScenes</key><false/>'),
      );
      expect(
        plist,
        contains(
          '<key>UISceneClassName</key><string>UIWindowScene</string>'
          '<key>UISceneConfigurationName</key><string>flutter</string>'
          '<key>UISceneDelegateClassName</key>'
          r'<string>$(PRODUCT_MODULE_NAME).SceneDelegate</string>'
          '<key>UISceneStoryboardFile</key><string>Main</string>',
        ),
      );
    },
  );

  test('Info.plist keeps deep linking and the URL schemes', () {
    final plist = withoutWhitespace(readRepoFile(infoPlistPath));

    expect(plist, contains('<key>FlutterDeepLinkingEnabled</key><true/>'));
    expect(plist, contains('<string>realunit-wallet</string>'));
    expect(plist, contains('<string>wc</string>'));
  });

  test('SceneDelegate is a FlutterSceneDelegate compiled into Runner', () {
    expect(
      readRepoFile(sceneDelegatePath),
      contains('class SceneDelegate: FlutterSceneDelegate'),
    );
    final pbxproj = readRepoFile(pbxprojPath);
    expect(
      pbxproj,
      contains('/* SceneDelegate.swift */ = {isa = PBXFileReference;'),
    );
    expect(
      pbxproj,
      contains('/* SceneDelegate.swift in Sources */ = {isa = PBXBuildFile;'),
    );
    expect(
      RegExp(r'/\* SceneDelegate\.swift in Sources \*/,').allMatches(pbxproj),
      hasLength(1),
      reason:
          'SceneDelegate.swift must be in the Sources build phase of Runner',
    );
  });

  test('AppDelegate registers plugins and channels on the implicit engine', () {
    final source = withoutLineComments(readRepoFile(appDelegatePath));

    expect(
      source,
      contains('FlutterAppDelegate, FlutterImplicitEngineDelegate'),
    );
    expect(
      source,
      contains(
        'func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge)',
      ),
    );
    expect(
      source,
      contains(
        'GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)',
      ),
    );
    expect(source, contains('engineBridge.applicationRegistrar.messenger()'));
    expect(source, contains('SeedKeyChannel.register(with: messenger)'));
    expect(source, contains('registerBackupExclusionChannel(with: messenger)'));
    expect(source, contains('"swiss.realunit.app/backup_exclusion"'));
    expect(
      source,
      isNot(contains('rootViewController')),
      reason:
          'the scene owns the window; the app delegate has no root view controller at launch',
    );
    expect(
      source,
      isNot(contains('GeneratedPluginRegistrant.register(with: self)')),
      reason:
          'plugins are registered on the implicit engine, not on the app delegate',
    );
  });

  test('Podfile raises pod deployment targets to the platform floor', () {
    final podfile = readRepoFile(podfilePath);
    final platform = RegExp(
      "platform :ios, '([^']+)'",
    ).firstMatch(podfile)?.group(1);
    final floor = RegExp(
      "IOS_DEPLOYMENT_TARGET_FLOOR = '([^']+)'",
    ).firstMatch(podfile)?.group(1);

    expect(
      platform,
      isNotNull,
      reason: 'no `platform :ios` line in $podfilePath',
    );
    expect(
      floor,
      platform,
      reason: 'the pod floor must equal the platform line',
    );
    expect(
      podfile,
      contains(
        "config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = IOS_DEPLOYMENT_TARGET_FLOOR",
      ),
    );
  });
}
