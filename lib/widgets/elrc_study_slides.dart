part of 'elrc_study.dart';

extension _StudySlides on _ElrcStudyPanelState {
  Widget _slide(ElrcSlide slide, int index, bool active) {
    final colors = context.tpColors;
    final page = (_filtering ? _data.slides.indexOf(slide) : index) + 1;
    final showText = _filtering
        ? slide.ocr.toLowerCase().contains(_query) != _searchCollapsed.contains(slide)
        : _session._expandedSlides.contains(slide.time);
    final time = studyClock(slide.time);
    final link = slide.image;
    final blocked = _store.needsLogin || _issue?.needsPageReload == true;
    final retry = blocked
        ? widget.onRelogin
        : () => unawaited(_store.refreshSlides(_course, _lesson, force: true));
    final label = 'P.${page.toString().padLeft(2, '0')} · $time';
    return TpCard(
      borderColor: active ? colors.brand : null,
      borderWidth: active ? 1.5 : .75,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _SlideImage(
                  key: ObjectKey(slide),
                  image: link == null ? null : () => _store.slideImage(link),
                  retry: retry,
                  loading: _waiting,
                  login: blocked,
                ),
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 6,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: _overlayLabel(
                          label,
                          '第 $page 页，跳转到 $time',
                          () => widget.seek(slide.time),
                        ),
                      ),
                      if (slide.ocr.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        Flexible(
                          child: _overlayLabel(
                            '页面文字',
                            showText ? '收起页面文字' : '展开页面文字',
                            () => _toggleSlide(slide),
                            expanded: showText,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (slide.description.isNotEmpty)
            InkWell(
              onTap: () => widget.seek(slide.time),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(
                        color: colors.surfaceSubtle,
                        borderRadius: BorderRadius.circular(TpTokens.radiusXs),
                      ),
                      child: Text(
                        'PPT 摘要',
                        style: TpTypography.badge(colors.textMuted).copyWith(fontSize: 10.5),
                      ),
                    ),
                    const SizedBox(height: 4),
                    ElrcStudyText(
                      slide.description,
                      query: _query,
                      style: TpTypography.itemMeta(colors)
                          .copyWith(color: colors.textSecondary, height: 1.6),
                    ),
                  ],
                ),
              ),
            ),
          if (slide.ocr.isNotEmpty)
            _fold(
              context,
              child: !showText
                  ? const SizedBox.shrink()
                  : Container(
                      margin: const EdgeInsets.all(10),
                      padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
                      decoration: BoxDecoration(
                        color: colors.surfaceSubtle,
                        borderRadius: BorderRadius.circular(TpTokens.radiusS),
                      ),
                      width: double.infinity,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text('系统识别文字', style: TpTypography.badge(colors.textSecondary)),
                              TextButton.icon(
                                onPressed: () => unawaited(_copy(context, slide.ocr)),
                                icon: const Icon(TpIcons.copy, size: 14),
                                label: const Text('复制文字'),
                                style: TextButton.styleFrom(
                                  foregroundColor: colors.brandInk,
                                  textStyle: TpTypography.badge(colors.brandInk),
                                ),
                              ),
                            ],
                          ),
                          ElrcStudyText(
                            slide.ocr,
                            query: _query,
                            style: TpTypography.itemMeta(colors).copyWith(
                              fontSize: 11.5,
                              color: colors.textSecondary,
                              height: 1.6,
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
        ],
      ),
    );
  }

  Future<void> _copy(BuildContext context, String value) async {
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (context.mounted) showAdaptiveFeedback(context: context, message: '页面文字已复制');
    } on Object {
      if (context.mounted) showAdaptiveFeedback(context: context, message: '暂时无法复制文字');
    }
  }
}

Widget _overlayLabel(String label, String semantics, VoidCallback onTap, {bool? expanded}) =>
    Semantics(
      button: true,
      expanded: expanded,
      label: semantics,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: Colors.black.withValues(alpha: .68),
        borderRadius: BorderRadius.circular(TpTokens.radiusXs),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, style: TpTypography.badge(Colors.white).copyWith(fontSize: 10.5)),
                  if (expanded != null)
                    Icon(
                      expanded ? TpIcons.expandLess : TpIcons.expandMore,
                      size: 14,
                      color: Colors.white,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

class _SlideImage extends StatefulWidget {
  const _SlideImage({
    super.key,
    required this.image,
    required this.retry,
    required this.loading,
    required this.login,
  });
  final Future<Uint8List?> Function()? image;
  final VoidCallback? retry;
  final bool loading;
  final bool login;

  @override
  State<_SlideImage> createState() => _SlideImageState();
}

class _SlideImageState extends State<_SlideImage> {
  late final _image = widget.image?.call();

  void _preview(Uint8List bytes) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: SafeArea(
            child: Stack(
              fit: StackFit.expand,
              children: [
                InteractiveViewer(
                  maxScale: 8,
                  child: Image.memory(
                    bytes,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const Center(
                      child: Text('图片暂时无法显示', style: TextStyle(color: Colors.white)),
                    ),
                  ),
                ),
                Positioned(
                  right: 8,
                  top: 8,
                  child: IconButton(
                    tooltip: '关闭预览',
                    color: Colors.white,
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(TpIcons.close),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget retry() => Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: TextButton(
              onPressed: widget.retry,
              child: Text(widget.login ? '重新登录' : '重新加载图片'),
            ),
          ),
        );
    return ColoredBox(
      color: context.tpColors.surfaceSubtle,
      child: FutureBuilder<Uint8List?>(
        future: _image,
        builder: (context, result) {
          if (result.connectionState == ConnectionState.waiting ||
              result.data == null && widget.loading) {
            return const TpSkeleton();
          }
          final bytes = result.data;
          if (bytes == null) return retry();
          return Tooltip(
            message: '放大查看',
            child: InkWell(
              onTap: () => _preview(bytes),
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                cacheWidth: 720,
                frameBuilder: (_, image, frame, sync) =>
                    sync || frame != null ? image : const TpSkeleton(),
                errorBuilder: (_, __, ___) => retry(),
              ),
            ),
          );
        },
      ),
    );
  }
}
