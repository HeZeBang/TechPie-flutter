import 'dart:convert';

import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../utils/platform.dart';
import '../campus/campus_file_share.dart';
import 'ics_file_saver_native_impl.dart'
    if (dart.library.html) 'ics_file_saver_web_impl.dart' as impl;

abstract class SavedIcsFile {
  String get fileName;
  String? get filePath;
  Uri? get launchUri;
}

enum IcsSaveLocation { temporary, downloads }

class SavedIcsFileResult implements SavedIcsFile {
  const SavedIcsFileResult({
    required this.fileName,
    this.filePath,
    this.launchUri,
  });

  @override
  final String fileName;

  @override
  final String? filePath;

  @override
  final Uri? launchUri;
}

Future<SavedIcsFile> saveIcsFile(
  String fileName,
  String content, {
  required IcsSaveLocation location,
}) {
  return impl.saveIcsFileImpl(fileName, content, location: location);
}

const _icsMimeType = 'text/calendar';

/// Returns the saved file on desktop, web and OHOS. A null result means the
/// exported file was handed to the iOS or Android share sheet.
Future<SavedIcsFile?> exportIcsFile(
  String fileName,
  String content, {
  required String shareScope,
}) async {
  if (isIos() || isAndroid()) {
    await CampusFileShare.openOrShare(
      scope: shareScope,
      filename: fileName,
      bytes: utf8.encode(content),
      mimeType: _icsMimeType,
      preferShare: isIos(),
    );
    return null;
  }
  try {
    return await saveIcsFile(fileName, content, location: IcsSaveLocation.downloads);
  } catch (_) {
    return saveIcsFile(fileName, content, location: IcsSaveLocation.temporary);
  }
}

Future<bool> openIcsFile(SavedIcsFile file) async {
  final path = file.filePath;
  if (!isOhos() && path != null) {
    try {
      final result = await OpenFilex.open(path, type: _icsMimeType);
      if (result.type == ResultType.done) return true;
    } catch (_) {}
  }
  final uri = file.launchUri;
  if (uri == null) return false;
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}
