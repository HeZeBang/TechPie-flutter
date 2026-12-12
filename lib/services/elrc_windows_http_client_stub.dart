import 'package:http/http.dart' as http;

class ElrcWindowsHttpClient extends http.BaseClient {
  ElrcWindowsHttpClient({String? proxy});

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Future.error(UnsupportedError('WinHTTP is unavailable'));
}
