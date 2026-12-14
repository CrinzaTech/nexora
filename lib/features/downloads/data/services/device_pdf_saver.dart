import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

/// Downloads a PDF and lets the learner choose where on the phone to keep
/// it, through the system's own "save" screen — so no storage permission is
/// needed. Returns false when they back out of that screen.
Future<bool> savePdfToDevice({required String url, required String title}) async {
  final response = await Dio().get<List<int>>(
    url,
    options: Options(
      responseType: ResponseType.bytes,
      receiveTimeout: const Duration(minutes: 5),
    ),
  );
  final path = await FilePicker.platform.saveFile(
    fileName: pdfFileName(title),
    type: FileType.custom,
    allowedExtensions: const ['pdf'],
    bytes: Uint8List.fromList(response.data!),
  );
  return path != null;
}

@visibleForTesting
String pdfFileName(String title) {
  final clean = title
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '')
      .trim();
  final short = clean.length > 100 ? clean.substring(0, 100).trim() : clean;
  return '${short.isEmpty ? 'document' : short}.pdf';
}
