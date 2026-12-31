import 'dart:async';

import 'package:flutter/material.dart';

import '../components/components.dart';
import '../models/feature.dart';
import '../models/pnp_and_minor.dart';
import '../services/campus/campus_errors.dart';
import '../services/pnp_minor_service.dart';
import '../services/service_provider.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import '../widgets/adaptive_alert_dialog.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_segmented_control.dart';
import '../widgets/adaptive_select.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/campus_prerequisite_view.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import '../widgets/page_refresh.dart';
import 'generic_webview_page.dart';

class PnpMinorPage extends StatelessWidget {
  const PnpMinorPage({
    super.key,
    this.service,
    this.initialTab = AcademicApplicationTab.pnp,
  });
  final PnpMinorService? service;
  final AcademicApplicationTab initialTab;

  @override
  Widget build(BuildContext context) {
    final data = service ??
        context
            .dependOnInheritedWidgetOfExactType<ServiceProvider>()
            ?.pnpMinor;
    if (data == null) {
      return AdaptiveNavigationScaffold(
        backgroundColor: context.tpColors.canvas,
        extendBodyBehindAppBar:
            AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
        appBar: AdaptiveNavigationScaffold.adaptiveBar(
          ios: () => IosNativeNavigationBar(
            title: 'P/NP 与辅修',
            leadingItems: const [
              IosNativeNavigationBarItem(
                id: 'back',
                title: '返回',
                sfSymbol: 'chevron.left',
                accessibilityLabel: '返回',
                placementGroup: 'leading-main',
              ),
            ],
            onItemPressed: (_) => unawaited(maybePopAdaptivePage<void>(context)),
          ),
          material: () => const BlurredAppBar(title: Text('P/NP 与辅修')),
        ),
        body: const CampusPrerequisiteView(
          icon: TpIcons.pnpMinor,
          title: 'P/NP 与辅修',
          fallbackText: '请登录并绑定学校账号',
        ),
      );
    }
    return ListenableBuilder(
      listenable: data,
      builder: (context, _) => _Applications(
        key: ValueKey(data.generation),
        service: data,
        initialTab: initialTab,
      ),
    );
  }
}

class _Applications extends StatefulWidget {
  const _Applications({
    super.key,
    required this.service,
    required this.initialTab,
  });
  final PnpMinorService service;
  final AcademicApplicationTab initialTab;

  @override
  State<_Applications> createState() => _ApplicationsState();
}

class _ApplicationsState extends State<_Applications> {
  late AcademicApplicationTab tab = widget.initialTab;
  bool busy = false;
  String? error;
  int _request = 0;

  bool _isGraduateAccount() {
    final sp = context
        .getElementForInheritedWidgetOfExactType<ServiceProvider>()
        ?.widget as ServiceProvider?;
    final schedule = sp?.scheduleService;
    return schedule != null &&
        (schedule.hasGraduateIdentity || schedule.isGraduate);
  }

  @override
  void initState() {
    super.initState();
    if (widget.service.ready) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isGraduateAccount()) unawaited(refresh());
      });
    }
  }

  Future<void> refresh({String? term}) async {
    if (_isGraduateAccount()) return;
    final rev = ++_request;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.service.refresh(tab, semester: term);
    } catch (e) {
      if (mounted && rev == _request) {
        error = e is CampusRequestException ? e.message : '教务数据读取失败';
      }
    } finally {
      if (mounted && rev == _request) setState(() => busy = false);
    }
  }

  Future<void> confirmRevoke(AcademicApplicationRow row) async {
    if (busy) return;
    final service = widget.service;
    final version = service.generation;
    final term = service.semesters[service.selected];
    final confirmed = await showAdaptiveAlertDialog<bool>(
      context: context,
      title: '撤销这项申请？',
      message: [
        if (term != null) term,
        '将向教务系统申请撤销《${row.title}》的 P/NP 申请。',
      ].join('\n'),
      actions: const [
        AdaptiveAlertAction(label: '取消', value: false, isDefault: true),
        AdaptiveAlertAction(label: '确认撤销', value: true, isDestructive: true),
      ],
    );
    if (confirmed != true ||
        !mounted ||
        busy ||
        version != service.generation) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final message = await service.revoke(row);
      if (mounted && version == service.generation) {
        showAdaptiveFeedback(
          context: context,
          message: message,
          style: AdaptiveFeedbackStyle.success,
        );
      }
    } catch (e) {
      if (mounted && version == service.generation) {
        final msg = e is CampusRequestException ? e.message : '撤销失败，请刷新核对';
        setState(() => error = msg);
        showAdaptiveFeedback(
          context: context,
          message: msg,
          style: AdaptiveFeedbackStyle.error,
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final s = widget.service;
    final pnp = tab == AcademicApplicationTab.pnp;
    final window = s.windows[tab] ?? ApplicationWindow.unknown;
    final schedule = context
        .dependOnInheritedWidgetOfExactType<ServiceProvider>()
        ?.scheduleService;
    final isGraduate = schedule != null &&
        (schedule.hasGraduateIdentity || schedule.isGraduate);
    final topInset = AdaptiveNavigationScaffold.contentTopInsetOf(context);

    return AdaptiveNavigationScaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar:
          AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: 'P/NP 与辅修',
          leadingItems: const [
            IosNativeNavigationBarItem(
              id: 'back',
              title: '返回',
              sfSymbol: 'chevron.left',
              accessibilityLabel: '返回',
              placementGroup: 'leading-main',
            ),
          ],
          trailingItems: [
            IosNativeNavigationBarItem(
              id: 'refresh',
              sfSymbol: 'arrow.clockwise',
              accessibilityLabel: '刷新',
              enabled: !busy && s.ready,
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            } else if (id == 'refresh') {
              unawaited(refresh());
            }
          },
        ),
        material: () => BlurredAppBar(
          title: const Text('P/NP 与辅修'),
          actions: [
            PageRefreshButton(
              onRefresh: () => refresh(),
              enabled: s.ready,
              refreshing: busy,
            ),
            if (!isDesktop())
              TpIconButton(
                tooltip: '刷新',
                icon: TpIcons.refresh,
                onPressed: busy || !s.ready ? null : () => refresh(),
              ),
          ],
        ),
      ),
      body: !s.ready
          ? const CampusPrerequisiteView(
              icon: TpIcons.pnpMinor,
              title: 'P/NP 与辅修',
              fallbackText: '请登录并绑定学校账号',
            )
          : isGraduate
              ? const TpChromeSafeBody(
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.all(TpTokens.pageHorizontalPadding),
                      child: TpPageBody(
                        maxWidth: 520,
                        child: TpStateCard.empty(
                          icon: TpIcons.graduation,
                          title: '仅支持本科生办理 P/NP 与辅修',
                          message:
                              '当前绑定为研究生账号，P/NP 与本科辅修申请仅面向本科生开放。',
                        ),
                      ),
                    ),
                  ),
                )
              : PageRefreshIndicator(
              onRefresh: () => refresh(),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  TpTokens.pageHorizontalPadding,
                  topInset + TpTokens.space4,
                  TpTokens.pageHorizontalPadding,
                  AppShellMetrics.bottomContentPaddingOf(context),
                ),
                children: [
                  TpPageBody(
                    maxWidth: 880,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AdaptiveSegmentedControl(
                          value:
                              tab == AcademicApplicationTab.minor ? 1 : 0,
                          segments: const ['P/NP', '辅修'],
                          onChanged: (idx) {
                            setState(
                              () => tab = idx == 1
                                  ? AcademicApplicationTab.minor
                                  : AcademicApplicationTab.pnp,
                            );
                            unawaited(refresh());
                          },
                        ),
                        if (busy) ...[
                          const SizedBox(height: TpTokens.space2),
                          const TpProgressBar(),
                        ],
                        if (error != null) ...[
                          const SizedBox(height: TpTokens.space3),
                          TpStateCard.error(
                            title: '操作异常',
                            message: error,
                            compact: true,
                            onPrimaryAction: () => refresh(),
                          ),
                        ],
                        const SizedBox(height: TpTokens.space3),
                        TpCard(
                          child: TpCell(
                            title: pnp ? 'P/NP 申请窗口' : '辅修报名窗口',
                            subtitle: window.label,
                            trailing: TpBadge(
                              label: window.label,
                              tone: switch (window) {
                                ApplicationWindow.open => TpBadgeTone.success,
                                ApplicationWindow.closed => TpBadgeTone.muted,
                                ApplicationWindow.unknown => TpBadgeTone.warning,
                              },
                            ),
                          ),
                        ),
                        if (pnp && s.semesters.isNotEmpty) ...[
                          const SizedBox(height: TpTokens.space2),
                          AdaptiveSelect(
                            width: double.infinity,
                            enabled: !busy,
                            value: s.semesters.containsKey(s.selected)
                                ? s.selected
                                : null,
                            placeholder: '选择学期',
                            options: [
                              for (final e in s.semesters.entries)
                                AdaptiveSelectOption(
                                  value: e.key,
                                  label: e.value,
                                ),
                            ],
                            onChanged: (v) => refresh(term: v),
                          ),
                        ],
                        if (window != ApplicationWindow.closed) ...[
                          const SizedBox(height: TpTokens.space3),
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: window == ApplicationWindow.open
                                ? TpButton(
                                    variant: TpButtonVariant.primary,
                                    icon: TpIcons.externalLink,
                                    label: pnp
                                        ? '前往 EAMS 办理 P/NP'
                                        : '前往 EAMS 办理辅修报名',
                                    onPressed: () => pushAdaptivePage<void>(
                                      context,
                                      builder: (_) => GenericWebViewPage(
                                        title: pnp ? 'P/NP 申请' : '辅修报名',
                                        url:
                                            'https://eams.shanghaitech.edu.cn${pnp ? PnpMinorService.pnp : PnpMinorService.minor}.action',
                                        cookieType: CookieType.eams,
                                      ),
                                    ),
                                  )
                                : TpButton(
                                    variant: TpButtonVariant.secondary,
                                    icon: TpIcons.externalLink,
                                    label: '前往 EAMS 查看或办理',
                                    onPressed: () => pushAdaptivePage<void>(
                                      context,
                                      builder: (_) => GenericWebViewPage(
                                        title: pnp ? 'P/NP 申请' : '辅修报名',
                                        url:
                                            'https://eams.shanghaitech.edu.cn${pnp ? PnpMinorService.pnp : PnpMinorService.minor}.action',
                                        cookieType: CookieType.eams,
                                      ),
                                    ),
                                  ),
                          ),
                        ],
                        for (final label in pnp
                            ? ['本学期申请', 'P/NP 历史申请']
                            : ['可报名专业', '我的辅修申请', '已退选', '辅修培养方案'])
                          if (s.sections.containsKey(label) ||
                              s.sectionErrors.containsKey(label)) ...[
                            Padding(
                              padding: const EdgeInsets.only(
                                top: TpTokens.space5,
                                bottom: TpTokens.space2,
                              ),
                              child: Text(
                                label,
                                style: TpTypography.cardTitle(colors),
                              ),
                            ),
                            if (s.sectionErrors[label] != null)
                              TpCard(
                                padding: const EdgeInsets.all(TpTokens.space3),
                                child: Text(
                                  '${s.sectionErrors[label]}（不影响其他板块显示）',
                                  style: TpTypography.itemMeta(colors),
                                ),
                              )
                            else if (s.sections[label]!.isEmpty)
                              TpCard(
                                padding: const EdgeInsets.all(TpTokens.space3),
                                child: Text(
                                  label == '辅修培养方案'
                                      ? '暂无已绑定的辅修培养方案'
                                      : '暂无记录',
                                  style: TpTypography.itemMeta(colors),
                                ),
                              ),
                            for (final r in s.sections[label] ??
                                const <AcademicApplicationRow>[])
                              Padding(
                                padding: const EdgeInsets.only(
                                  bottom: TpTokens.space2,
                                ),
                                child: TpCard(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      TpCell(
                                        title: r.title,
                                        subtitle: r.fields.isEmpty
                                            ? null
                                            : r.fields.entries
                                                .map(
                                                  (f) => '${f.key} · ${f.value}',
                                                )
                                                .join('\n'),
                                        subtitleMaxLines: null,
                                      ),
                                      if (label == '本学期申请' && s.canRevoke(r))
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            TpTokens.space3,
                                            0,
                                            TpTokens.space3,
                                            TpTokens.space2,
                                          ),
                                          child: Align(
                                            alignment:
                                                AlignmentDirectional.centerEnd,
                                            child: TpButton(
                                              variant: TpButtonVariant.text,
                                              size: TpButtonSize.small,
                                              foregroundColor: colors.dangerRed,
                                              onPressed: busy
                                                  ? null
                                                  : () => confirmRevoke(r),
                                              label: '撤销申请',
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
