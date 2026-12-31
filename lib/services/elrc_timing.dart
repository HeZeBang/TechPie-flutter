import 'debug_logger.dart';

/// Fixed labels only. Never attach a course, URL, cookie or payload to these
/// timings. Media headers are a part of initialization, not an extra delay.
enum ElrcStage {
  session('会话准备至录播页就绪'),
  courses('课程列表请求'),
  lessons('课次列表请求'),
  cameras('机位信息请求'),
  files('播放地址请求'),
  media('首个媒体请求至响应头'),
  initialize('播放器初始化'),
  ready('打开课次至播放器就绪');

  const ElrcStage(this.label);
  final String label;

  ElrcTiming? start(DebugLogger? logger) =>
      logger != null && logger.enabled ? ElrcTiming._(logger, this) : null;
}

class ElrcTiming {
  ElrcTiming._(this._logger, this._stage);
  final DebugLogger _logger;
  final ElrcStage _stage;
  final _clock = Stopwatch()..start();

  bool get running => _clock.isRunning;

  void finish({int? status, bool failed = false}) {
    if (!running) return;
    _clock.stop();
    _logger.log(
      method: 'PLAYER',
      operation: _stage.label,
      tag: 'ELRC',
      statusCode: status,
      durationMicros: _clock.elapsedMicroseconds,
      error: failed ? '未完成' : null,
    );
  }
}
