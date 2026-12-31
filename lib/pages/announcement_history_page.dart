import 'dart:async';

import 'package:flutter/material.dart';

import '../components/components.dart';
import '../services/announcement_service.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/announcement_reader.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';

class AnnouncementHistoryPage extends StatefulWidget {
  const AnnouncementHistoryPage({super.key, required this.service});
  final AnnouncementService service;

  @override
  State<AnnouncementHistoryPage> createState() => _AnnouncementHistoryPageState();
}

class _AnnouncementHistoryPageState extends State<AnnouncementHistoryPage>
    with WidgetsBindingObserver {
  DialogRoute<void>? _detail;
  int? _detailId;
  late int _generation = widget.service.generation;
  Timer? _timer;
  bool _verified = false;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.service.addListener(_changed);
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (!mounted || !_foreground) return;
    final generation = widget.service.generation;
    final ok = await widget.service.refresh();
    if (!mounted || generation != widget.service.generation) return;
    setState(() => _verified = ok);
    _timer?.cancel();
    if (_foreground) _timer = Timer(const Duration(seconds: 30), _refresh);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _timer?.cancel();
    if (_foreground) {
      setState(() => _verified = false);
      unawaited(_refresh());
    }
  }

  void _changed() {
    final service = widget.service;
    final accountChanged = _generation != service.generation;
    if (accountChanged || (!service.failed && !service.items.any((n) => n.id == _detailId))) {
      final route = _detail;
      _detail = null;
      if (route != null && route.isActive) route.navigator?.removeRoute(route);
    }
    if (accountChanged) {
      _generation = service.generation;
      _verified = false;
      unawaited(_refresh());
    }
    if (mounted) setState(() {});
  }

  Future<void> _open(AppAnnouncement selected) async {
    final generation = widget.service.generation;
    if (!await widget.service.refresh() ||
        !mounted ||
        !_foreground ||
        _detail != null ||
        generation != widget.service.generation ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    final item = widget.service.items.where((a) => a.id == selected.id).firstOrNull;
    if (item == null) return;
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AnnouncementReader(announcement: item, history: true, onConfirm: () async {}),
    );
    _detail = route;
    _detailId = item.id;
    await Navigator.of(context, rootNavigator: true).push(route);
    if (_detail == route) {
      _detail = null;
      _detailId = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.service.removeListener(_changed);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notices = widget.service.items.reversed.toList();
    return AdaptiveNavigationScaffold(
      extendBodyBehindAppBar:
          AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      insetBodyTop: true,
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: '历史公告',
          trailingItems: const [
            IosNativeNavigationBarItem(
              id: 'refresh',
              sfSymbol: 'arrow.clockwise',
              accessibilityLabel: '刷新公告',
            ),
          ],
          onItemPressed: (_) => unawaited(_refresh()),
        ),
        material: () => BlurredAppBar(
          title: const Text('历史公告'),
          actions: [
            TpIconButton(
              tooltip: '刷新公告',
              onPressed: _refresh,
              icon: TpIcons.refresh,
            ),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: Builder(
          builder: (context) {
            if (widget.service.failed) {
              return Center(
                child: TpButton(
                  variant: TpButtonVariant.text,
                  size: TpButtonSize.small,
                  onPressed: _refresh,
                  label: '公告加载失败，点击重试',
                ),
              );
            }
            return TpSkeletonTransition(
              loading: !_verified,
              semanticLabel: '正在加载公告',
              skeleton: const _AnnouncementHistorySkeleton(),
              child: notices.isEmpty
                  ? const Center(child: Text('暂无公告'))
                  : ListView.separated(
                      itemCount: notices.length,
                      separatorBuilder: (_, index) => const TpDivider(height: 1),
                      itemBuilder: (_, i) {
                        final n = notices[i];
                        final time = DateTime.fromMillisecondsSinceEpoch(n.publishedAt);
                        return TpCell(
                          title: n.title,
                          subtitle: MaterialLocalizations.of(context).formatMediumDate(time),
                          showChevron: true,
                          onTap: () => _open(n),
                        );
                      },
                    ),
            );
          },
        ),
      ),
    );
  }
}

class _AnnouncementHistorySkeleton extends StatelessWidget {
  const _AnnouncementHistorySkeleton();

  static const _titleFactors = <double>[0.68, 0.52, 0.76, 0.60, 0.48];
  static const _dateFactors = <double>[0.30, 0.26, 0.32, 0.28, 0.25];

  @override
  Widget build(BuildContext context) {
    return TpSkeletonScope(
      child: ListView.separated(
        physics: const NeverScrollableScrollPhysics(),
        itemCount: _titleFactors.length,
        separatorBuilder: (_, __) => const TpDivider(height: 1),
        itemBuilder: (_, i) => TpCellSkeleton(
          hasLeading: false,
          hasSubtitle: true,
          showChevron: true,
          titleWidthFactor: _titleFactors[i],
          subtitleWidthFactor: _dateFactors[i],
        ),
      ),
    );
  }
}
