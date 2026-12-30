import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/generated/i18n.dart';

const _imagePickerChannel = MethodChannel('plugins.flutter.io/image_picker');

/// Writes a small PNG into a temporary directory and returns its path; the
/// directory is removed when the test ends.
String writeTempImage() {
  final dir = Directory.systemTemp.createTempSync('pick_image_test_');
  addTearDown(() => dir.deleteSync(recursive: true));
  final file = File('${dir.path}/proof.png')
    ..writeAsBytesSync(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  return file.path;
}

/// Picks [path] through [field] the way a user does: tap the field, choose the
/// photo library in the source sheet, and let the image picker return the
/// file. The picker's platform channel answers with [path].
Future<void> pickImageThrough(WidgetTester tester, Finder field, String path) async {
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    _imagePickerChannel,
    (call) async => call.method == 'pickImage' ? path : null,
  );
  addTearDown(() => messenger.setMockMethodCallHandler(_imagePickerChannel, null));

  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(S.current.choosePhotoLibrary));
  await tester.pumpAndSettle();
}
