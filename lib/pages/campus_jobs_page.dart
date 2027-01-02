import 'dart:async';

import 'package:flutter/material.dart';

import '../components/components.dart';
import '../models/campus_job.dart';
import '../models/feature.dart';
import '../services/campus/campus_errors.dart';
import '../services/campus/emap_client.dart';
import '../services/campus_job_service.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import '../utils/tg_springs.dart';
import '../widgets/adaptive_alert_dialog.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_segmented_control.dart';
import '../widgets/adaptive_switch.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/egate_visit.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import '../widgets/page_refresh.dart';
import 'generic_webview_page.dart';

class CampusJobsPage extends StatelessWidget {
  const CampusJobsPage({
    super.key,
    this.initialProgram = CampusJobProgram.workStudy,
  });

  final CampusJobProgram initialProgram;

  @override
  Widget build(BuildContext context) => EgateVisit(
        title: '校园岗位',
        dropWhenInactive: true,
        builder: (client, studentId) => CampusJobPanels(
          client: client,
          studentId: studentId,
          initialProgram: initialProgram,
        ),
      );
}

class CampusJobPanels extends StatefulWidget {
  const CampusJobPanels({
    super.key,
    required this.client,
    required this.studentId,
    this.initialProgram = CampusJobProgram.workStudy,
  });

  final EmapClient client;
  final String studentId;
  final CampusJobProgram initialProgram;

  @override
  State<CampusJobPanels> createState() => _CampusJobPanelsState();
}

class _CampusJobPanelsState extends State<CampusJobPanels>
    with WidgetsBindingObserver {
  late final service = CampusJobService(widget.client, widget.studentId);
  late final TpFloatingSearchController _search = TpFloatingSearchController()
    ..addListener(_onSearchStateChanged);
  late CampusJobProgram program = widget.initialProgram;
  int panel = 0;
  int _refreshNonce = 0;
  bool showPay = false;
  String _query = '';
  CampusJobOpening? selected;

  void _onSearchStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (showPay && state != AppLifecycleState.resumed) {
      setState(() => showPay = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _search
      ..removeListener(_onSearchStateChanged)
      ..dispose();
    service.dispose();
    super.dispose();
  }

  void load(int next, CampusJobProgram target) {
    _search.enabled = next == 0;
    _search.resetScroll();
    setState(() {
      panel = next;
      program = target;
      showPay = false;
      selected = null;
    });
  }

  Future<void> _refresh() async {
    setState(() {
      _refreshNonce++;
      selected = null;
    });
  }

  void openWeb([CampusJobProgram? target]) {
    final current = target ?? program;
    unawaited(
      pushAdaptivePage<void>(
        context,
        builder: (_) => GenericWebViewPage(
          title: current.label,
          url: current.webUrl,
          cookieType: CookieType.egateApp,
        ),
      ),
    );
  }

  void toggleDetail(CampusJobOpening opening) {
    setState(() {
      selected = identical(selected, opening) ? null : opening;
    });
  }

  Future<void> _openApplyDialog(CampusJobOpening job) async {
    final currentProgram = program;
    final submittedMessage = await showTgMorphDialog<String>(
      context: context,
      builder: (_) => _JobApplyDialog(
        service: service,
        program: currentProgram,
        job: job,
        onWeb: () => openWeb(currentProgram),
      ),
    );
    if (!mounted || submittedMessage == null) return;
    showAdaptiveFeedback(
      context: context,
      message: submittedMessage,
      style: AdaptiveFeedbackStyle.success,
    );
    load(1, currentProgram);
  }

  String _formatFields(Map<String, String> values) => [
        for (final entry in values.entries)
          if (entry.value.isNotEmpty) '${entry.key}　${entry.value}',
      ].join('\n');

  Widget fields(Map<String, String> values) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final entry in values.entries)
            if (entry.value.isNotEmpty) Text('${entry.key}　${entry.value}'),
        ],
      );

  Widget jobCard(CampusJobOpening job) => TpCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TpCell(
              title: job.title,
              subtitle: _formatFields({
                '单位': job.unit.isEmpty ? job.unitCode : job.unit,
                '学年': job.year,
                '学期': job.term,
                '类别': job.category,
              }),
              subtitleMaxLines: null,
              trailing:
                  Icon(selected == job ? TpIcons.expandLess : TpIcons.expandMore),
              onTap: () => toggleDetail(job),
            ),
            if (selected == job)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: TpTokens.space4,
                  vertical: TpTokens.space2,
                ),
                child: EgateQueryResult(
                  key: ObjectKey(job),
                  load: () => service.detail(program, job),
                  builder: (detail) {
                    final merged = job.merge(detail);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (detail == null)
                          const Text('详细要求请在校园网页查看')
                        else
                          fields({
                            '岗位': detail.title,
                            '单位': detail.unit,
                            '需求人数': detail.headcount,
                            '报酬标准': detail.rate,
                            '结算单位': detail.basis,
                            if (program == CampusJobProgram.teachingAssistant)
                              '每四周报酬': detail.fourWeekPay,
                            '月度上限': detail.monthlyLimit,
                          }),
                        const SizedBox(height: TpTokens.space2),
                        TpButton(
                          onPressed: () => _openApplyDialog(merged),
                          icon: TpIcons.document,
                          label: '申请岗位',
                        ),
                      ],
                    );
                  },
                ),
              ),
          ],
        ),
      );

  Widget record(CampusJobRecord item) => TpCell(
        title: item.job.isNotEmpty
            ? item.job
            : (item.reference.isEmpty ? '岗位记录' : item.reference),
        subtitle: _formatFields({
          '单位': item.unit,
          '申请日期': item.applied,
          '审核状态': item.status,
          '申请理由': item.reason,
          '开始日期': item.start,
          '结束日期': item.end,
        }),
        subtitleMaxLines: null,
      );

  Widget payPanel(CampusJobEmployment data) {
    String amount(String value) => value.isEmpty
        ? ''
        : showPay
            ? value
            : '••••';
    final canTogglePay = data.totalError == null || data.payments.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TpCard(
          child: TpCell(
            title: '累计发放',
            subtitle: data.totalError ??
                (data.total.isEmpty ? '暂无金额' : amount(data.total)),
            subtitleMaxLines: null,
            trailing: !canTogglePay
                ? null
                : TpIconButton(
                    tooltip: showPay ? '隐藏金额' : '显示金额',
                    icon: showPay ? TpIcons.eyeOff : TpIcons.eye,
                    onPressed: () => setState(() => showPay = !showPay),
                  ),
          ),
        ),
        const SizedBox(height: TpTokens.space3),
        TpCard(
          title: '上岗记录',
          child: Column(
            children: [
              if (data.positionsError != null)
                TpCell(title: data.positionsError!)
              else if (data.positions.isEmpty)
                const TpCell(title: '暂无上岗记录'),
              ...data.positions.map(record),
            ],
          ),
        ),
        const SizedBox(height: TpTokens.space3),
        TpCard(
          title: '月度薪资',
          child: Column(
            children: [
              if (data.paymentsError != null)
                TpCell(title: data.paymentsError!)
              else if (data.payments.isEmpty)
                const TpCell(title: '暂无发放记录'),
              for (final pay in data.payments)
                TpCell(
                  title: pay.month.isEmpty ? '发放记录' : pay.month,
                  subtitle: _formatFields({
                    '工时': pay.hours,
                    '报酬标准': amount(pay.rate),
                    '结算金额': amount(pay.calculated),
                    '实发金额': amount(pay.paid),
                  }),
                  subtitleMaxLines: null,
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final topInset = AdaptiveNavigationScaffold.contentTopInsetOf(context);
    final query = _query.trim().toLowerCase();
    return AdaptiveNavigationScaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar:
          AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: '校园岗位',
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
              id: 'search',
              sfSymbol: 'magnifyingglass',
              accessibilityLabel: '搜索岗位',
              hidden: !_search.showAppBarAction,
              placementGroup: 'trailing-main',
            ),
            const IosNativeNavigationBarItem(
              id: 'refresh',
              sfSymbol: 'arrow.clockwise',
              accessibilityLabel: '刷新',
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            } else if (id == 'search') {
              _search.openFloating();
            } else if (id == 'refresh') {
              unawaited(_refresh());
            }
          },
        ),
        material: () => BlurredAppBar(
          title: const Text('校园岗位'),
          actions: [
            TpFloatingSearchAction(
              controller: _search,
              tooltip: '搜索岗位',
            ),
            PageRefreshButton(onRefresh: _refresh),
            if (!isDesktop())
              TpIconButton(
                tooltip: '刷新',
                icon: TpIcons.refresh,
                onPressed: () => unawaited(_refresh()),
              ),
          ],
        ),
      ),
      body: TpFloatingSearchHost(
        controller: _search,
        maxWidth: 880,
        hintText: '搜索岗位、用工单位或类别',
        onChanged: (v) => setState(() => _query = v),
        onClear: () => setState(() => _query = ''),
        child: PageRefreshIndicator(
          onRefresh: _refresh,
          child: EgateVisitBody(
            topInset: topInset,
            children: [
              AdaptiveSegmentedControl(
                value: program.index,
                segments: [for (final p in CampusJobProgram.values) p.label],
                onChanged: (i) => load(0, CampusJobProgram.values[i]),
              ),
              Wrap(
                spacing: TpTokens.space2,
                children: [
                  for (final (i, label) in [
                    '可申请岗位',
                    '我的申请',
                    if (program == CampusJobProgram.workStudy) '在岗薪资',
                  ].indexed)
                    TpChip(
                      selected: panel == i,
                      label: label,
                      variant: TpChipVariant.choice,
                      onTap: () => load(i, program),
                    ),
                ],
              ),
              if (panel == 0)
                TpFloatingSearchInline(
                  controller: _search,
                  hintText: '搜索岗位、用工单位或类别',
                  onChanged: (v) => setState(() => _query = v),
                  onClear: () => setState(() => _query = ''),
                ),
            TpButton(
              variant: TpButtonVariant.secondary,
              onPressed: openWeb,
              icon: TpIcons.externalLink,
              label: '前往${program.label}网页办理',
            ),
            if (panel == 0)
              EgateQueryResult(
                key: ValueKey((program, _refreshNonce)),
                load: () => service.openings(program),
                builder: (jobs) {
                  final filtered = query.isEmpty
                      ? jobs
                      : jobs
                          .where(
                            (j) =>
                                '${j.title} ${j.unit} ${j.unitCode} ${j.category}'
                                    .toLowerCase()
                                    .contains(query),
                          )
                          .toList();
                  if (filtered.isEmpty) {
                    return TpStateCard.empty(
                      icon: TpIcons.briefcase,
                      title: jobs.isEmpty ? '暂无可申请岗位' : '没有匹配的岗位',
                      compact: true,
                    );
                  }
                  return Column(
                    children: [
                      for (final job in filtered)
                        Padding(
                          padding:
                              const EdgeInsets.only(bottom: TpTokens.space2),
                          child: jobCard(job),
                        ),
                    ],
                  );
                },
              ),
            if (panel == 1)
              EgateQueryResult(
                key: ValueKey(('apps', program, _refreshNonce)),
                load: () => service.applications(program),
                builder: (items) => TpCard(
                  child: Column(
                    children: [
                      if (items.isEmpty) const TpCell(title: '暂无申请记录'),
                      ...items.map(record),
                    ],
                  ),
                ),
              ),
              if (panel == 2)
                EgateQueryResult(
                  key: ValueKey(('pay', _refreshNonce)),
                  load: service.employment,
                  builder: payPanel,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _JobApplyDialog extends StatefulWidget {
  const _JobApplyDialog({
    required this.service,
    required this.program,
    required this.job,
    required this.onWeb,
  });

  final CampusJobService service;
  final CampusJobProgram program;
  final CampusJobOpening job;
  final VoidCallback onWeb;

  @override
  State<_JobApplyDialog> createState() => _JobApplyDialogState();
}

class _JobApplyDialogState extends State<_JobApplyDialog> {
  final _formKey = GlobalKey<FormState>();
  final reasonCtrl = TextEditingController();
  final introCtrl = TextEditingController();
  final phoneCtrl = TextEditingController();
  bool acceptAdjustment = true;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    reasonCtrl.dispose();
    introCtrl.dispose();
    phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (busy) return;
    if (!_formKey.currentState!.validate()) return;
    final ta = widget.program == CampusJobProgram.teachingAssistant;
    final confirm = await showAdaptiveAlertDialog<bool>(
      context: context,
      title: '确认提交岗位申请？',
      message: [
        '项目：${widget.program.label}',
        '岗位：${widget.job.title}',
        if (widget.job.unit.isNotEmpty) '单位：${widget.job.unit}',
        if (!ta) '联系电话：${phoneCtrl.text.trim()}',
        if (!ta) '服从跨部门调剂：${acceptAdjustment ? '是' : '否'}',
        '申请理由：${reasonCtrl.text.trim()}',
      ].join('\n'),
      actions: const [
        AdaptiveAlertAction(label: '取消', value: false),
        AdaptiveAlertAction(label: '确认提交', value: true, isDefault: true),
      ],
    );
    if (confirm != true || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = ta
          ? await widget.service.applyTeachingAssistant(
              job: widget.job,
              reason: reasonCtrl.text,
              intro: introCtrl.text,
            )
          : await widget.service.applyWorkStudy(
              job: widget.job,
              reason: reasonCtrl.text,
              phone: phoneCtrl.text,
              acceptAdjustment: acceptAdjustment,
              intro: introCtrl.text,
            );
      if (mounted) Navigator.of(context).pop(result);
    } on CampusRequestException catch (e) {
      if (mounted) setState(() => error = e.message);
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = '申请提交失败，请检查网络或前往网页申请');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final media = MediaQuery.of(context);
    final maxScrollHeight =
        (media.size.height - media.viewInsets.bottom - media.padding.vertical - 220)
            .clamp(120.0, 480.0);
    final ta = widget.program == CampusJobProgram.teachingAssistant;
    return TpDialog(
      maxWidth: 460,
      title: '申请${widget.job.title}',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxScrollHeight),
              child: SingleChildScrollView(
                child: Form(
                  key: _formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        ta ? '最多可申请 3 个助教岗位；申请理由不少于 20 字' : '请核对岗位与联系方式后提交申请',
                        style: TpTypography.itemMeta(colors),
                      ),
                      const SizedBox(height: TpTokens.space3),
                      if (!ta) ...[
                        TpTextFormField(
                          key: const ValueKey('job-apply-phone'),
                          controller: phoneCtrl,
                          keyboardType: TextInputType.phone,
                          label: '联系电话',
                          validator: (v) =>
                              (v ?? '').trim().isEmpty ? '请填写联系电话' : null,
                        ),
                        const SizedBox(height: TpTokens.space2),
                      ],
                      TpTextFormField(
                        key: const ValueKey('job-apply-reason'),
                        controller: reasonCtrl,
                        minLines: 3,
                        maxLines: 6,
                        label: ta ? '申请理由（不少于 20 字）' : '申请理由',
                        validator: (v) {
                          final text = (v ?? '').trim();
                          if (text.isEmpty) return '请填写申请理由';
                          if (ta && text.length < 20) return '申请理由不少于 20 字';
                          return null;
                        },
                      ),
                      const SizedBox(height: TpTokens.space2),
                      TpTextFormField(
                        key: const ValueKey('job-apply-intro'),
                        controller: introCtrl,
                        minLines: 2,
                        maxLines: 4,
                        label: '自我介绍（选填）',
                      ),
                      if (!ta)
                        AdaptiveSwitchRow(
                          title: '服从跨部门调剂',
                          value: acceptAdjustment,
                          enabled: !busy,
                          onChanged: (v) => setState(() => acceptAdjustment = v),
                        ),
                      if (error != null) ...[
                        const SizedBox(height: TpTokens.space2),
                        Text(
                          error!,
                          style: TextStyle(color: colors.dangerRed),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: TpTokens.space3),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: TpTokens.space2,
              runSpacing: TpTokens.space1,
              children: [
                TpButton(
                  variant: TpButtonVariant.text,
                  size: TpButtonSize.small,
                  onPressed: busy ? null : () => Navigator.of(context).pop(),
                  label: '取消',
                ),
                TpButton(
                  variant: TpButtonVariant.text,
                  size: TpButtonSize.small,
                  onPressed: busy
                      ? null
                      : () {
                          Navigator.of(context).pop();
                          widget.onWeb();
                        },
                  label: '网页申请',
                ),
                TpButton(
                  variant: TpButtonVariant.primary,
                  size: TpButtonSize.small,
                  onPressed: busy ? null : _submit,
                  label: busy ? '提交中…' : '提交申请',
                ),
              ],
            ),
          ],
        ),
        actions: const [],
    );
  }
}
