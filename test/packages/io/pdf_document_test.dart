import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/io/documents_directory_port.dart';
import 'package:realunit_wallet/packages/io/pdf_document.dart';

class _TempDirectoryPort implements DocumentsDirectoryPort {
  _TempDirectoryPort(this.directory);

  final Directory directory;

  @override
  Future<Directory> getTemporaryDirectory() async => directory;

  @override
  Future<Directory> getApplicationDocumentsDirectory() async => directory;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const openFileChannel = MethodChannel('open_file');
  late List<MethodCall> documentCalls;
  late List<MethodCall> openFileCalls;

  TestDefaultBinaryMessenger messenger() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    documentCalls = [];
    openFileCalls = [];
    messenger().setMockMethodCallHandler(pdfDocumentChannel, (call) async {
      documentCalls.add(call);
      return true;
    });
    messenger().setMockMethodCallHandler(openFileChannel, (call) async {
      openFileCalls.add(call);
      return '{"type":0,"message":"done"}';
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger().setMockMethodCallHandler(pdfDocumentChannel, null);
    messenger().setMockMethodCallHandler(openFileChannel, null);
  });

  group('openPdfDocument', () {
    test('Android opens the file through the app document viewer only', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;

      await openPdfDocument('/cache/documents/receipt.pdf');

      expect(documentCalls, hasLength(1));
      expect(documentCalls.single.method, 'viewPdf');
      expect(documentCalls.single.arguments, {'path': '/cache/documents/receipt.pdf'});
      expect(openFileCalls, isEmpty);
    });

    test('Android keeps going when the viewer cannot open the file', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      messenger().setMockMethodCallHandler(pdfDocumentChannel, (call) async {
        throw PlatformException(code: 'invalid_path');
      });

      await expectLater(openPdfDocument('/elsewhere/receipt.pdf'), completes);
      expect(openFileCalls, isEmpty);
    });

    test('iOS opens the file with open_file', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

      await openPdfDocument('/tmp/documents/receipt.pdf');

      expect(documentCalls, isEmpty);
      expect(openFileCalls, hasLength(1));
      expect(
        (openFileCalls.single.arguments as Map)['file_path'],
        '/tmp/documents/receipt.pdf',
      );
    });
  });

  group('newPdfDocumentFile', () {
    late Directory temp;

    setUp(() async => temp = await Directory.systemTemp.createTemp('pdf_document_'));

    tearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    test('places the file in the documents directory', () async {
      final file = await newPdfDocumentFile(_TempDirectoryPort(temp), 'receipt.pdf');

      expect(file.path, '${temp.path}/$pdfDocumentsDirectoryName/receipt.pdf');
      expect(await file.parent.exists(), isTrue);
    });

    test('keeps only the newest document', () async {
      final port = _TempDirectoryPort(temp);
      final first = await newPdfDocumentFile(port, 'balance_report_31_12_2025.pdf');
      await first.writeAsBytes([1, 2, 3]);
      final outside = File('${temp.path}/other.txt')..writeAsStringSync('x');

      final second = await newPdfDocumentFile(port, 'receipt.pdf');
      await second.writeAsBytes([4]);

      expect(await first.exists(), isFalse);
      expect(await second.exists(), isTrue);
      expect(await outside.exists(), isTrue);
    });

    test('removes the PDFs earlier versions left in the temporary directory once', () async {
      final legacy = [
        'receipt.pdf',
        'receipt_123.pdf',
        'receipt_exchange_456.pdf',
        'receipt_payment_789.pdf',
        'balance_report_31_12_2025.pdf',
      ].map((name) => File('${temp.path}/$name')..writeAsBytesSync([1])).toList();
      final unrelated = [
        File('${temp.path}/other.pdf')..writeAsBytesSync([1]),
        File('${temp.path}/receipt.txt')..writeAsStringSync('x'),
      ];
      final port = _TempDirectoryPort(temp);

      await newPdfDocumentFile(port, 'receipt.pdf');

      for (final file in legacy) {
        expect(file.existsSync(), isFalse, reason: file.path);
      }
      for (final file in unrelated) {
        expect(file.existsSync(), isTrue, reason: file.path);
      }

      // Only while the documents directory is new: later files in the
      // temporary directory are not touched.
      final later = File('${temp.path}/receipt_999.pdf')..writeAsBytesSync([1]);
      await newPdfDocumentFile(port, 'receipt.pdf');
      expect(later.existsSync(), isTrue);
    });

    test('goes on when an earlier document cannot be removed', () async {
      final undeletable = _Entry(fails: true);
      final deletable = _Entry(fails: false);
      final documents = _DocumentsDirectory(
        '${temp.path}/$pdfDocumentsDirectoryName',
        [undeletable, deletable],
      );

      final file = await IOOverrides.runZoned(
        () => newPdfDocumentFile(_TempDirectoryPort(temp), 'receipt.pdf'),
        createDirectory: (_) => documents,
      );

      expect(undeletable.deleteCalls, 1);
      expect(deletable.deleteCalls, 1);
      expect(file.path, '${documents.path}/receipt.pdf');
    });
  });
}

class _DocumentsDirectory extends Fake implements Directory {
  _DocumentsDirectory(this.path, this.entries);

  @override
  final String path;

  final List<FileSystemEntity> entries;

  @override
  Future<bool> exists() async => true;

  @override
  Stream<FileSystemEntity> list({bool recursive = false, bool followLinks = true}) =>
      Stream.fromIterable(entries);
}

class _Entry extends Fake implements File {
  _Entry({required this.fails});

  final bool fails;
  int deleteCalls = 0;

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async {
    deleteCalls++;
    if (fails) throw const FileSystemException('Permission denied');
    return this;
  }
}
