import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../components/components.dart';
import '../services/campus/campus_file_share.dart';
import '../services/debug_logger.dart';
import '../services/service_provider.dart';
import '../services/storage_service.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import '../widgets/adaptive_alert_dialog.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_switch.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';

class DebugLogPage extends StatefulWidget {
  const DebugLogPage({super.key});

  @override
  State<DebugLogPage> createState() => _DebugLogPageState();
}

class _DebugLogPageState extends State<DebugLogPage> {
  late final TpFloatingSearchController _search = TpFloatingSearchController()
    ..addListener(_onSearchStateChanged);
  bool _exporting = false;
  String _filter = '';
  final _expandedIds = <int>{};

  void _onSearchStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _search
      ..removeListener(_onSearchStateChanged)
      ..dispose();
    super.dispose();
  }

  bool _matchesFilter(LogEntry entry) =>
      entry.method.toLowerCase().contains(_filter) ||
      entry.url.toLowerCase().contains(_filter) ||
      (entry.tag?.toLowerCase().contains(_filter) ?? false) ||
      (entry.statusCode?.toString().contains(_filter) ?? false);

  Future<String> _buildExportText(DebugLogger logger) async {
    var version = '';
    try {
      final info = await PackageInfo.fromPlatform();
      version = info.buildNumber.isEmpty
          ? info.version
          : '${info.version}+${info.buildNumber}';
    } catch (_) {}
    return logger.formatForExport(
      appVersion: version,
      platform: kIsWeb ? 'web' : defaultTargetPlatform.name.toLowerCase(),
    );
  }

  Future<void> _copyLogs(DebugLogger logger) async {
    if (logger.entryCount == 0) return;
    final text = await _buildExportText(logger);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showAdaptiveFeedback(
      context: context,
      message: '已复制 ${logger.entryCount} 条脱敏诊断日志',
      style: AdaptiveFeedbackStyle.success,
    );
  }

  Future<void> _exportLogs(DebugLogger logger) async {
    if (_exporting || logger.entryCount == 0) return;
    setState(() => _exporting = true);
    try {
      final text = await _buildExportText(logger);
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.]'), '-')
          .split('T')
          .first;
      final result = await CampusFileShare.openOrShare(
        scope: 'diagnostics',
        filename: 'techpie-diagnostics-$stamp.log',
        bytes: utf8.encode(text),
        mimeType: 'text/plain',
        preferShare: isIos() || isAndroid(),
      );
      if (!mounted) return;
      final msg = switch (result.status) {
        CampusFileOpenStatus.shared => '已打开系统分享面板',
        CampusFileOpenStatus.opened ||
        CampusFileOpenStatus.downloaded =>
          '诊断日志已导出',
        CampusFileOpenStatus.savedOnly => '日志已保存至 ${result.path ?? '临时目录'}',
      };
      showAdaptiveFeedback(
        context: context,
        message: msg,
        style: AdaptiveFeedbackStyle.success,
      );
    } catch (_) {
      if (!mounted) return;
      showAdaptiveFeedback(
        context: context,
        message: '导出失败，请使用「复制日志」',
        style: AdaptiveFeedbackStyle.error,
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _confirmClearLogs(DebugLogger logger) async {
    if (logger.entryCount == 0) return;
    final confirmed = await showAdaptiveAlertDialog<bool>(
      context: context,
      title: '清空所有诊断日志？',
      message: '仅清理当前内存中的诊断记录，此操作无法撤销。',
      actions: const [
        AdaptiveAlertAction<bool>(label: '取消', value: false),
        AdaptiveAlertAction<bool>(
          label: '清空',
          value: true,
          isDestructive: true,
        ),
      ],
    );
    if (confirmed == true) {
      logger.clear();
      _search.closeFloating(clearQuery: true);
    }
  }

  Future<void> _toggleLogging(
    StorageService storage,
    DebugLogger logger,
    bool value,
  ) async {
    logger.enabled = value;
    await storage.setDiagnosticsLoggingEnabled(value);
    if (!kReleaseMode) {
      await storage.setDebugMode(value);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final sp = ServiceProvider.of(context);
    final logger = sp.debugLogger;
    final storage = sp.storageService;
    final topInset = AdaptiveNavigationScaffold.contentTopInsetOf(
      context,
      extra: TpTokens.space3,
    );

    return ListenableBuilder(
      listenable: logger,
      builder: (context, _) {
        final snapshot = logger.entries;
        final hasEntries = snapshot.isNotEmpty;
        if (hasEntries) {
          final oldestId = snapshot.first.id;
          _expandedIds.removeWhere((id) => id < oldestId);
        } else {
          _expandedIds.clear();
          _filter = '';
        }
        final entries = (_filter.isEmpty
                ? snapshot.reversed
                : snapshot.reversed.where(_matchesFilter))
            .toList();
        final indicesById = {
          for (var index = 0; index < entries.length; index++)
            entries[index].id: index + 1,
        };

        return AdaptiveNavigationScaffold(
          backgroundColor: colors.canvas,
          extendBodyBehindAppBar:
              AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
          appBar: AdaptiveNavigationScaffold.adaptiveBar(
            ios: () => IosNativeNavigationBar(
              title: '诊断日志',
              leadingItems: const [
                IosNativeNavigationBarItem(
                  id: 'back',
                  title: '返回',
                  sfSymbol: 'chevron.left',
                  accessibilityLabel: '返回上一页',
                  placementGroup: 'leading-main',
                ),
              ],
              trailingItems: [
                IosNativeNavigationBarItem(
                  id: 'search',
                  sfSymbol: 'magnifyingglass',
                  accessibilityLabel: '搜索诊断日志',
                  hidden: !hasEntries || !_search.showAppBarAction,
                  placementGroup: 'trailing-main',
                ),
                IosNativeNavigationBarItem(
                  id: 'copy',
                  sfSymbol: 'doc.on.doc',
                  accessibilityLabel: '复制日志',
                  enabled: hasEntries,
                  placementGroup: 'trailing-main',
                ),
                IosNativeNavigationBarItem(
                  id: 'share',
                  sfSymbol: 'square.and.arrow.up',
                  accessibilityLabel: '导出日志',
                  enabled: hasEntries && !_exporting,
                  placementGroup: 'trailing-main',
                ),
                IosNativeNavigationBarItem(
                  id: 'clear',
                  sfSymbol: 'trash',
                  role: IosNativeNavigationBarItemRole.destructive,
                  accessibilityLabel: '清空日志',
                  enabled: hasEntries,
                  placementGroup: 'trailing-secondary',
                ),
              ],
              onItemPressed: (id) {
                switch (id) {
                  case 'back':
                    unawaited(maybePopAdaptivePage<void>(context));
                  case 'search':
                    _search.openFloating();
                  case 'copy':
                    unawaited(_copyLogs(logger));
                  case 'share':
                    unawaited(_exportLogs(logger));
                  case 'clear':
                    unawaited(_confirmClearLogs(logger));
                }
              },
            ),
            material: () => BlurredAppBar(
              title: const Text('诊断日志'),
              actions: [
                if (hasEntries)
                  TpFloatingSearchAction(
                    controller: _search,
                    tooltip: '搜索诊断日志',
                  ),
                TpIconButton(
                  key: const ValueKey('diagnostics.copy'),
                  icon: TpIcons.copy,
                  onPressed:
                      hasEntries ? () => unawaited(_copyLogs(logger)) : null,
                  tooltip: '复制日志',
                ),
                TpIconButton(
                  key: const ValueKey('diagnostics.export'),
                  icon: TpIcons.share,
                  onPressed: hasEntries && !_exporting
                      ? () => unawaited(_exportLogs(logger))
                      : null,
                  tooltip: '导出日志',
                ),
                TpIconButton(
                  key: const ValueKey('diagnostics.clear'),
                  icon: TpIcons.delete,
                  onPressed: hasEntries
                      ? () => unawaited(_confirmClearLogs(logger))
                      : null,
                  tooltip: '清空日志',
                ),
              ],
            ),
          ),
          body: TpFloatingSearchHost(
            controller: _search,
            maxWidth: TpTokens.singleColumnMaxWidth,
            hintText: '搜索诊断日志（域名、方法、标记或状态码）',
            onChanged: (text) => setState(
              () => _filter = text.trim().toLowerCase(),
            ),
            onClear: () => setState(() => _filter = ''),
            child: ListView.custom(
            padding: EdgeInsets.fromLTRB(
              TpTokens.pageHorizontalPadding,
              topInset,
              TpTokens.pageHorizontalPadding,
              AppShellMetrics.bottomContentPaddingOf(context) + TpTokens.space4,
            ),
            childrenDelegate: SliverChildBuilderDelegate(
              (context, index) {
                if (index == 0) {
                  return TpPageBody(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TpCard(
                          child: TpCell(
                            key: const ValueKey('diagnostics.toggle'),
                            icon: TpIcons.bug,
                            iconColor: colors.textSecondary,
                            title: '记录脱敏诊断日志',
                            subtitle:
                                '仅在内存保留最近 500 条请求域名、状态码与耗时，不含密码、Cookie 与个人内容',
                            trailing: AdaptiveSwitch(
                              value: logger.enabled,
                              onChanged: (value) => unawaited(
                                _toggleLogging(storage, logger, value),
                              ),
                            ),
                            onTap: () => unawaited(
                              _toggleLogging(storage, logger, !logger.enabled),
                            ),
                          ),
                        ),
                        const SizedBox(height: TpTokens.sectionGap),
                        if (!hasEntries)
                          TpStateCard.empty(
                            icon: TpIcons.document,
                            title: logger.enabled ? '暂无诊断记录' : '诊断记录未开启',
                            message: logger.enabled
                                ? '触发一次刷新或操作后，请求状态与耗时将显示在此处。'
                                : '遇到网络或同步异常时可临时开启，复现问题后导出或复制给开发者排查。',
                          ),
                        if (hasEntries) ...[
                          TpFloatingSearchInline(
                            controller: _search,
                            fieldKey: const ValueKey('diagnostics.filter'),
                            hintText: '搜索诊断日志（域名、方法、标记或状态码）',
                            onChanged: (text) => setState(
                              () => _filter = text.trim().toLowerCase(),
                            ),
                            onClear: () => setState(() => _filter = ''),
                          ),
                          const SizedBox(height: TpTokens.space3),
                          if (entries.isEmpty)
                            const TpStateCard.empty(
                              icon: TpIcons.search,
                              title: '没有匹配的诊断日志',
                              message: '请修改搜索内容。',
                            )
                          else
                            Padding(
                              padding: const EdgeInsets.only(
                                bottom: TpTokens.space2,
                              ),
                              child: Text(
                                '最近记录（${entries.length}）',
                                style: TpTypography.cardTitle(colors),
                              ),
                            ),
                        ],
                      ],
                    ),
                  );
                }

                final entry = entries[index - 1];
                return TpPageBody(
                  key: ValueKey(entry.id),
                  child: SizedBox(
                    width: double.infinity,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: TpTokens.space1),
                      child: TpCard(
                        child: _LogTile(
                          entry: entry,
                          expanded: _expandedIds.contains(entry.id),
                          onExpansionChanged: (expanded) {
                            if (expanded) {
                              _expandedIds.add(entry.id);
                            } else {
                              _expandedIds.remove(entry.id);
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                );
              },
              childCount: entries.length + 1,
              findChildIndexCallback: (key) =>
                  key is ValueKey<int> ? indicesById[key.value] : null,
            ),
          ),
          ),
        );
      },
    );
  }
}

class _LogTile extends StatelessWidget {
  const _LogTile({
    required this.entry,
    required this.expanded,
    required this.onExpansionChanged,
  });

  final LogEntry entry;
  final bool expanded;
  final ValueChanged<bool> onExpansionChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final hasError = entry.error != null && entry.error!.isNotEmpty;
    final ok = !hasError &&
        entry.statusCode != null &&
        entry.statusCode! >= 200 &&
        entry.statusCode! < 300;
    final tone = hasError
        ? TpBadgeTone.danger
        : ok
            ? TpBadgeTone.success
            : TpBadgeTone.muted;
    final timeStr = '${entry.timestamp.hour.toString().padLeft(2, '0')}:'
        '${entry.timestamp.minute.toString().padLeft(2, '0')}:'
        '${entry.timestamp.second.toString().padLeft(2, '0')}';
    final durationStr = entry.durationMicros == null
        ? null
        : '${(entry.durationMicros! / 1000).round()}ms'
            '${entry.prepMicros == null ? '' : ' (准备 ${(entry.prepMicros! / 1000).round()}ms)'}';

    final hasDetails =
        entry.requestBody != null || entry.responseBody != null || hasError;
    final metaParts = <String>[
      if (entry.tag != null && entry.tag!.isNotEmpty) entry.tag!,
      if (durationStr != null) durationStr,
      timeStr,
    ];

    return TpExpansionTile(
      initiallyExpanded: expanded,
      onExpansionChanged: onExpansionChanged,
      leading: TpBadge(label: entry.method, tone: tone),
      title: entry.url,
      subtitle: metaParts.join(' · '),
      trailing: entry.statusCode != null
          ? Text(
              'HTTP ${entry.statusCode}',
              style: TpTypography.itemMeta(colors).copyWith(
                color: hasError
                    ? colors.dangerRed
                    : ok
                        ? colors.successGreen
                        : colors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            )
          : null,
      children: hasDetails
          ? [
              if (entry.requestBody != null)
                _DetailSection(title: '请求摘要', content: entry.requestBody!),
              if (entry.responseBody != null)
                _DetailSection(title: '响应摘要', content: entry.responseBody!),
              if (hasError)
                _DetailSection(title: '错误信息', content: entry.error!),
            ]
          : const [],
    );
  }
}

class _DetailSection extends StatelessWidget {
  const _DetailSection({required this.title, required this.content});

  final String title;
  final String content;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        TpTokens.cardPaddingHorizontal,
        0,
        TpTokens.cardPaddingHorizontal,
        TpTokens.space3,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: TpTypography.itemMeta(colors).copyWith(
              color: colors.brandInk,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.all(TpTokens.space2),
            decoration: BoxDecoration(
              color: colors.surfaceSubtle,
              borderRadius: BorderRadius.circular(TpTokens.radiusS),
            ),
            child: SelectableText(
              content,
              style: TpTypography.itemMeta(colors).copyWith(
                fontFamily: 'monospace',
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
