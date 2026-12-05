import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';

import '../../utils/platform.dart';
import '../campus/campus_file_share.dart';
import 'ics_file_saver.dart';

@visibleForTesting
Future<Directory?> Function(IcsSaveLocation location)? debugIcsDirectoryOverride;

String _sanitizeIcsFileName(String fileName) {
  var safeName = CampusFileShare.sanitizeFilename(
    fileName,
    fallback: 'calendar.ics',
  );
  // Strip Windows shell metacharacters (e.g., for cmd /c start) and separators.
  safeName = safeName.replaceAll(RegExp(r'[&^%!;`$]'), '_').trim();
  while (safeName.startsWith('.')) {
    safeName = safeName.substring(1);
  }
  if (safeName.isEmpty ||
      safeName == '.' ||
      safeName == '..' ||
      safeName.contains('/') ||
      safeName.contains(r'\')) {
    return 'calendar.ics';
  }
  return safeName;
}

Future<SavedIcsFile> saveIcsFileImpl(
  String fileName,
  String content, {
  required IcsSaveLocation location,
}) async {
  final directory = await (debugIcsDirectoryOverride?.call(location) ??
      switch (location) {
        IcsSaveLocation.temporary => getTemporaryDirectory(),
        IcsSaveLocation.downloads => getDownloadsDirectory(),
      });
  if (directory == null) {
    throw FileSystemException('$location directory is unavailable');
  }

  await directory.create(recursive: true);
  final safeName = _sanitizeIcsFileName(fileName);
  final sep = Platform.pathSeparator;
  final dirPath = directory.path.endsWith(sep)
      ? directory.path.substring(0, directory.path.length - 1)
      : directory.path;
  final file = File('$dirPath$sep$safeName');
  if (file.parent.path != dirPath) {
    throw FileSystemException('Resolved ICS path escapes target directory', file.path);
  }
  await file.writeAsString(content, flush: true);
  return SavedIcsFileResult(
    fileName: safeName,
    filePath: file.path,
    // Pinned url_launcher_ohos mis-parses file:/// URIs and unconditionally
    // returns true; expose null so OHOS surfaces the saved path cleanly.
    launchUri: isOhos() ? null : Uri.file(file.path),
  );
}
