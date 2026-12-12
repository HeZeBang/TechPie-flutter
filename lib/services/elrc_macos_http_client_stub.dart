import 'package:http/http.dart' as http;

class ElrcMacosHttpClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Future.error(UnsupportedError('URLSession is unavailable'));
}
