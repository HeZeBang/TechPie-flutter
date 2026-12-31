import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../components/components.dart';
import '../services/announcement_service.dart';
import '../theme/theme.dart';

/// Present unread announcements on a non-dismissible DialogRoute. Removing
/// that route (for example, on withdrawal) does not acknowledge the notice.
class AnnouncementReader extends StatefulWidget {
  const AnnouncementReader({
    super.key,
    required this.announcement,
    required this.onConfirm,
    this.history = false,
  });

  final AppAnnouncement announcement;
  final Future<void> Function() onConfirm;
  final bool history;

  @override
  State<AnnouncementReader> createState() => _AnnouncementReaderState();
}

class _AnnouncementReaderState extends State<AnnouncementReader> with WidgetsBindingObserver {
  final _scroll = ScrollController();
  final _visibleTime = WidgetsBinding.instance.samplingClock.stopwatch();
  Timer? _tick;
  bool _current = false;
  bool _laidOut = false;
  bool _readToEnd = false;
  bool _saving = false;
  String? _error;

  bool get _required => !widget.history && widget.announcement.minReadSeconds > 0;
  int get _remaining => widget.announcement.minReadSeconds - _visibleTime.elapsed.inSeconds;
  bool get _canConfirm => !_saving && (!_required || (_remaining <= 0 && _readToEnd));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_checkBottom);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _laidOut = true;
      _syncTimer();
      _checkBottom();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _current = ModalRoute.isCurrentOf(context) ?? false;
    _syncTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncTimer();

  void _syncTimer() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (_required &&
        _laidOut &&
        _current &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        _remaining > 0) {
      _visibleTime.start();
      _tick ??= Timer(Duration(milliseconds: 1000 - _visibleTime.elapsedMilliseconds % 1000), () {
        _tick = null;
        _syncTimer();
        setState(() {});
      });
    } else {
      _visibleTime.stop();
      _tick?.cancel();
      _tick = null;
    }
  }

  void _checkBottom() {
    if (!_required || !_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    if (!_readToEnd &&
        _scroll.position.extentAfter <= 1 &&
        _scroll.position.viewportDimension > 0) {
      setState(() => _readToEnd = true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _visibleTime.stop();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    if (!_canConfirm) return;
    if (widget.history) {
      Navigator.of(context).pop();
      return;
    }
    final route = ModalRoute.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onConfirm();
    } catch (error) {
      if (error is! Exception && error is! StateError) rethrow;
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '未能保存已读状态，请检查网络后重试。';
        });
      }
      return;
    }
    if (!mounted || route == null || !route.isActive) return;
    if (route.isCurrent) {
      Navigator.of(context).pop();
    } else {
      route.navigator?.removeRoute(route);
    }
  }

  Future<void> _openLink(String? href) async {
    final uri = Uri.tryParse(href ?? '');
    final valid = uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
    if (valid) {
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
      } on MissingPluginException {
        // The launcher is unavailable on this platform.
      } on PlatformException {
        // Show the same inline message if the device has no handler.
      }
    }
    if (mounted) setState(() => _error = valid ? '设备未能打开此链接。' : '仅支持 HTTP 和 HTTPS 网页链接。');
  }

  @override
  Widget build(BuildContext context) {
    final announcement = widget.announcement;
    final colors = context.tpColors;
    final maxScrollHeight =
        (MediaQuery.sizeOf(context).height * 0.44).clamp(120.0, 440.0);
    final hints = [
      if (_required && _remaining > 0) '还需阅读 $_remaining 秒',
      if (_required && !_readToEnd) '请滚动至文末',
    ];
    return PopScope(
      canPop: widget.history,
      child: TpDialog(
        maxWidth: 548,
        title: announcement.title,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxScrollHeight),
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (notification) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _checkBottom();
                  });
                  return false;
                },
                child: SingleChildScrollView(
                  controller: _scroll,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MarkdownBody(
                        data: announcement.markdown,
                        onTapLink: (text, href, title) => _openLink(href),
                        imageBuilder: (uri, title, alt) => Text(alt ?? ''),
                      ),
                      if (announcement.buttons.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: TpTokens.space4),
                          child: Wrap(
                            spacing: TpTokens.space2,
                            runSpacing: TpTokens.space2,
                            children: [
                              for (final link in announcement.buttons)
                                TpButton(
                                  label: link.label,
                                  icon: TpIcons.externalLink,
                                  variant: TpButtonVariant.secondary,
                                  size: TpButtonSize.small,
                                  onPressed: () => _openLink(link.url),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: TpTokens.space4),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: TpTokens.space2,
                runSpacing: TpTokens.space1,
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (_error != null)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _error!,
                        style: TpTypography.itemMeta(colors)
                            .copyWith(color: colors.dangerRed),
                      ),
                    ),
                  if (hints.isNotEmpty)
                    Text(
                      hints.join(' · '),
                      style: TpTypography.itemMeta(colors),
                    ),
                  TpButton(
                    label: widget.history
                        ? '关闭'
                        : _saving
                            ? '正在确认…'
                            : '确认已读',
                    variant: TpButtonVariant.primary,
                    size: TpButtonSize.small,
                    onPressed: _canConfirm ? _close : null,
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: const <TpDialogAction>[],
      ),
    );
  }
}
