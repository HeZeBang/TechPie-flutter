import 'dart:async';

import 'package:flutter/material.dart';
import 'package:html/parser.dart' as html;

import '../components/components.dart';
import '../models/feature.dart';
import '../services/egate_app_service.dart';
import '../theme/theme.dart';
import '../utils/tg_springs.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_segmented_control.dart';
import 'emap_action_dialog.dart';
import 'generic_webview_page.dart';

class EgateDiscovery extends StatefulWidget {
  const EgateDiscovery({
    super.key,
    required this.service,
    required this.onChanged,
  });
  final EgateAppService service;
  final Future<void> Function() onChanged;
  @override
  State<EgateDiscovery> createState() => EgateDiscoveryState();
}

class EgateDiscoveryState extends State<EgateDiscovery> {
  static const int _maxSearchPages = 10;

  Future<void> refresh() => _load();

  bool recent = true,
      busy = false,
      hasNext = false,
      registering = false,
      searchCapped = false;
  int page = 0, request = 0;
  String search = '';
  final query = TextEditingController();
  Timer? _searchDebounce;
  late List<EgateActivity> rows = widget.service.recent;
  String? error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    query.dispose();
    super.dispose();
  }

  String _friendlyError(Object e) {
    final text =
        e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
    return text.isEmpty ? '请求失败，请稍后重试' : text;
  }

  Future<void> _load({bool next = false}) async {
    final serial = ++request;
    setState(() {
      busy = true;
      error = null;
      searchCapped = false;
    });
    var target = next ? page + 1 : 1;
    try {
      late List<EgateActivity> matches;
      var more = false;
      var capped = false;
      if (recent) {
        matches = await widget.service.fetchRecentActivities();
      } else {
        // The activity model supports pagination. Search those pages without
        // assuming a server-side query operator for the activity name.
        final needle = search.toLowerCase();
        var scanned = 0;
        while (true) {
          final batch = await widget.service.fetchAllActivities(target);
          if (!mounted || request != serial) return;
          scanned++;
          matches = needle.isEmpty
              ? batch.rows
              : batch.rows
                  .where((row) => row.name.toLowerCase().contains(needle))
                  .toList();
          more = batch.hasNext && batch.rows.isNotEmpty;
          if (matches.isNotEmpty || !more || needle.isEmpty) break;
          if (scanned >= _maxSearchPages) {
            capped = true;
            break;
          }
          target++;
        }
      }
      if (!mounted || request != serial) return;
      setState(() {
        rows = next ? [...rows, ...matches] : matches;
        page = target;
        hasNext = more;
        searchCapped = capped;
      });
    } catch (e) {
      if (mounted && request == serial) {
        setState(() => error = _friendlyError(e));
      }
    } finally {
      if (mounted && request == serial) setState(() => busy = false);
    }
  }

  String actionLabel(EgateActivity activity) => activity.registered
      ? '已报名'
      : activity.canRegister
          ? '报名'
          : '前往网页版';

  Future<void> register(EgateActivity activity) async {
    if (!activity.canRegister) {
      await pushAdaptivePage<void>(
        context,
        builder: (_) => const GenericWebViewPage(
          title: '学生活动',
          url: 'https://egate.shanghaitech.edu.cn/xsfw/sys/xshdapp/*default/index.do',
          cookieType: CookieType.egateApp,
        ),
      );
      return;
    }
    final rev = widget.service.revision;
    if (registering ||
        !await confirmEmapAction(
          context,
          '报名',
          [
            activity.name,
            activity['HDSJ'],
            activity['HDDD'],
          ].where((v) => v.isNotEmpty).join('\n'),
        ) ||
        !mounted) {
      return;
    }
    setState(() => registering = true);
    try {
      widget.service.check(rev);
      final reply = await widget.service.registerActivity(activity);
      if (!mounted) return;
      showAdaptiveFeedback(
        context: context,
        message: reply,
        style: EgateAppService.actionConfirmed(reply)
            ? AdaptiveFeedbackStyle.success
            : AdaptiveFeedbackStyle.info,
      );
      await Future.wait([_load(), widget.onChanged()]);
    } catch (e) {
      if (mounted) {
        showAdaptiveFeedback(
          context: context,
          message: _friendlyError(e),
          style: AdaptiveFeedbackStyle.error,
        );
      }
    } finally {
      if (mounted) setState(() => registering = false);
    }
  }

  Future<void> detail(EgateActivity activity) async {
    final service = widget.service;
    final rev = service.revision;
    final apply = await showTgMorphDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder: (dialog) {
        final colors = dialog.tpColors;
        return ListenableBuilder(
          listenable: service,
          builder: (_, __) {
            if (service.revision != rev) {
              return const TpDialog(
                message: '账号已变更',
                actions: <TpDialogAction>[
                  TpDialogAction(label: '关闭'),
                ],
              );
            }
            final description = html.parseFragment(activity['HDJS']).text ?? '';
            return TpDialog(
              title: activity.name,
              scrollable: true,
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final v in [
                    activity['HDSJ'],
                    activity['HDDD'],
                    activity['HDLX_DISPLAY'],
                    activity['HDJB_DISPLAY'],
                    activity.status,
                  ])
                    if (v.isNotEmpty)
                      Text(
                        v,
                        style: TpTypography.itemTitle(colors).copyWith(
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                  if (activity['HDRS'].isNotEmpty)
                    Text(
                      '报名人数 ${activity["CJRS"]} / ${activity["HDRS"]}',
                      style: TpTypography.itemMeta(colors),
                    ),
                  if (description.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: TpTokens.space3),
                      child: Text(
                        description,
                        style: TpTypography.itemMeta(colors).copyWith(
                          color: colors.textSecondary,
                          height: 1.45,
                        ),
                      ),
                    ),
                ],
              ),
              actions: <TpDialogAction>[
                const TpDialogAction(label: '关闭'),
                TpDialogAction(
                  label: actionLabel(activity),
                  isDefault: true,
                  enabled: !activity.registered,
                  result: true,
                ),
              ],
            );
          },
        );
      },
    );
    if (mounted && apply == true && service.revision == rev) {
      await register(activity);
    }
  }

  @override
  Widget build(BuildContext context) {
    final needle = search.toLowerCase();
    final visible = recent
        ? rows.where((r) => r.name.toLowerCase().contains(needle))
        : rows;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AdaptiveSegmentedControl(
          value: recent ? 0 : 1,
          segments: const ['近期活动', '全部活动'],
          onChanged: (index) {
            final nextRecent = index == 0;
            if (nextRecent == recent) return;
            _searchDebounce?.cancel();
            setState(() {
              recent = nextRecent;
              rows = recent ? widget.service.recent : widget.service.all;
              search = '';
              query.clear();
              hasNext = false;
              searchCapped = false;
            });
            unawaited(_load());
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: TpTokens.space3),
          child: TpTextField(
            controller: query,
            hintText: '搜索活动名称',
            textInputAction: TextInputAction.search,
            showClearButton: false,
            suffix: TpIconButton(
              tooltip: '搜索',
              size: 28,
              iconSize: TpTokens.iconS,
              icon: TpIcons.search,
              onPressed: () => _search(query.text),
            ),
            onChanged: (v) {
              if (recent) {
                setState(() => search = v.trim());
                return;
              }
              _searchDebounce?.cancel();
              _searchDebounce = Timer(const Duration(milliseconds: 350), () {
                if (mounted && !recent) _search(v);
              });
            },
            onSubmitted: _search,
          ),
        ),
        if (busy) const TpProgressBar(),
        if (error != null)
          TpCell(
            title: error!,
            trailing: TpButton(
              variant: TpButtonVariant.text,
              size: TpButtonSize.small,
              onPressed: _load,
              label: '重试',
            ),
          ),
        if (!busy && error == null && visible.isEmpty)
          TpCell(
            title: searchCapped ? '已连续翻页搜索，暂未找到匹配活动' : '暂无活动',
          ),
        for (final activity in visible) ...[
          TpCard(
            child: TpCell(
              onTap: () => detail(activity),
              title: activity.name,
              subtitle: [activity['HDSJ'], activity['HDDD'], activity.status]
                  .where((s) => s.isNotEmpty)
                  .join(' · '),
              trailing: TpButton(
                variant: TpButtonVariant.text,
                size: TpButtonSize.small,
                onPressed: registering || activity.registered
                    ? null
                    : () => register(activity),
                label: actionLabel(activity),
              ),
            ),
          ),
          const SizedBox(height: TpTokens.space2),
        ],
        if (!recent && hasNext)
          Center(
            child: TpButton(
              variant: TpButtonVariant.text,
              size: TpButtonSize.small,
              onPressed: busy ? null : () => _load(next: true),
              label: '加载更多',
            ),
          ),
      ],
    );
  }

  void _search(String value) {
    _searchDebounce?.cancel();
    setState(() => search = value.trim());
    if (!recent) unawaited(_load());
  }
}
