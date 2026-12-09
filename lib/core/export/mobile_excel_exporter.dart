import 'dart:io';

import 'package:flutter/services.dart';

class MobileExcelExportResult {
  const MobileExcelExportResult({
    required this.fileName,
    required this.savedPath,
    required this.shared,
  });

  final String fileName;
  final String savedPath;
  final bool shared;
}

class MobileExcelExporter {
  static const MethodChannel _channel = MethodChannel(
    'id.kosmanage.kos_manage_mobile/file_export',
  );

  /// Exports `.xlsx` bytes safely for Android 13-16 without requesting broad
  /// legacy storage permissions: delegates to native MediaStore / FileProvider
  /// share sheet when available, with a safe temp-file fallback on desktop/tests.
  static Future<MobileExcelExportResult> saveAndShareXlsx({
    required String fileName,
    required Uint8List bytes,
  }) async {
    if (Platform.isAndroid) {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'exportXlsx',
        <String, dynamic>{
          'fileName': fileName,
          'bytes': bytes,
          'mimeType': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        },
      );
      return MobileExcelExportResult(
        fileName: fileName,
        savedPath: (result?['path'] as String?) ?? fileName,
        shared: (result?['shared'] as bool?) ?? true,
      );
    }

    final file = File('${Directory.systemTemp.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return MobileExcelExportResult(
      fileName: fileName,
      savedPath: file.path,
      shared: false,
    );
  }
}
