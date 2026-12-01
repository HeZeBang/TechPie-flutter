import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../utils/platform.dart';
import 'ics_file_saver.dart';

Future<SavedIcsFile> saveIcsFileImpl(
  String fileName,
  String content, {
  required IcsSaveLocation location,
}) async {
  final directory = switch (location) {
    IcsSaveLocation.temporary => await getTemporaryDirectory(),
    IcsSaveLocation.downloads => await getDownloadsDirectory(),
  };
  if (directory == null) {
    throw FileSystemException('$location directory is unavailable');
  }

  final file = File('${directory.path}${Platform.pathSeparator}$fileName');
  await file.writeAsString(content);
  return SavedIcsFileResult(
    fileName: fileName,
    filePath: file.path,
    launchUri: isOhos() ? await _ohosLaunchUri(file.path) : Uri.file(file.path),
  );
}

Future<Uri?> _ohosLaunchUri(String path) async {
  try {
    // The OHOS URL launcher resolves file URLs relative to the app's filesDir.
    final root = await getExternalStorageDirectory();
    if (root == null || !path.startsWith('${root.path}${Platform.pathSeparator}')) {
      return null;
    }
    return Uri.file(path.substring(root.path.length));
  } catch (_) {
    return null;
  }
}
