// @no-integration-test: opening a file in another app goes through the
// platform (an Android intent, the iOS document controller) and can only be
// exercised on a real device; no integration_test/ harness exists in this repo
// yet. The Dart side is covered by pdf_document_test.dart.
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:open_file/open_file.dart';
import 'package:realunit_wallet/packages/io/documents_directory_port.dart';

/// Directory below the temporary directory that holds the PDFs the app hands
/// to a viewer app. On Android it is the only directory the document file
/// provider shares (`android/app/src/main/res/xml/document_paths.xml`).
const String pdfDocumentsDirectoryName = 'documents';

/// Channel of the Android document viewer in `MainActivity.kt`.
const MethodChannel pdfDocumentChannel = MethodChannel('swiss.realunit.app/documents');

/// Names of the PDFs that earlier app versions wrote directly into the
/// temporary directory (receipts and balance reports).
final RegExp _legacyPdfDocumentName = RegExp(r'^(receipt|balance_report)(_[^/]*)?\.pdf$');

/// Returns the file [fileName] in the PDF documents directory, after it
/// removed every earlier document there: only the newest document is kept.
///
/// When it creates the documents directory, it first removes the PDFs that
/// earlier app versions left directly in the temporary directory.
Future<File> newPdfDocumentFile(DocumentsDirectoryPort directory, String fileName) async {
  final temporary = await directory.getTemporaryDirectory();
  final documents = Directory('${temporary.path}/$pdfDocumentsDirectoryName');
  if (await documents.exists()) {
    await for (final entry in documents.list()) {
      await _delete(entry, recursive: true);
    }
  } else {
    await for (final entry in temporary.list()) {
      final name = entry.uri.pathSegments.last;
      if (entry is File && _legacyPdfDocumentName.hasMatch(name)) await _delete(entry);
    }
    // Not recursive: a missing temporary directory is an error of the caller.
    await documents.create();
  }
  return File('${documents.path}/$fileName');
}

Future<void> _delete(FileSystemEntity entry, {bool recursive = false}) async {
  try {
    await entry.delete(recursive: recursive);
  } on FileSystemException catch (e) {
    developer.log('Could not remove an earlier document: $e', name: 'pdf_document');
  }
}

/// Opens the PDF at [path] in a viewer app.
///
/// On Android the viewer the user picks gets read access to this one file
/// through the intent that opens it, and no other app gets access. Other
/// platforms use `package:open_file`.
Future<void> openPdfDocument(String path) async {
  if (defaultTargetPlatform == TargetPlatform.android) {
    try {
      await pdfDocumentChannel.invokeMethod<bool>('viewPdf', {'path': path});
    } on PlatformException catch (e) {
      developer.log('Could not open the document: ${e.code}', name: 'pdf_document');
    }
    return;
  }
  await OpenFile.open(path);
}
