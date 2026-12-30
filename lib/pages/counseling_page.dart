import 'dart:async';

import 'package:flutter/material.dart';

import '../components/components.dart';
import '../models/counseling_reservation.dart';
import '../models/feature.dart';
import '../services/campus/campus_errors.dart';
import '../services/campus/emap_client.dart';
import '../services/counseling_service.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import '../utils/tg_springs.dart';
import '../widgets/adaptive_alert_dialog.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_segmented_control.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/egate_visit.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import '../widgets/page_refresh.dart';
import 'generic_webview_page.dart';

class CounselingPage extends StatelessWidget {
  const CounselingPage({super.key});
  @override
  Widget build(BuildContext context) => EgateVisit(
        title: '心理咨询',
        dropWhenInactive: true,
        builder: (client, studentId) =>
            CounselingPanels(client: client, studentId: studentId),
      );
}

class CounselingPanels extends StatefulWidget {
  const CounselingPanels({
    super.key,
    required this.client,
    required this.studentId,
  });
  final EmapClient client;
  final String studentId;
  @override
  State<CounselingPanels> createState() => _CounselingPanelsState();
}

class _CounselingPanelsState extends State<CounselingPanels> {
  late final service = CounselingService(widget.client, widget.studentId);
  String? selectedDate;
  int tab = 0;
  int _bookingRevision = 0;
  int _refreshNonce = 0;

  @override
  void dispose() {
    service.dispose();
    super.dispose();
  }

  void changeTab(int next) {
    setState(() {
      tab = next;
      selectedDate = null;
    });
  }

  void selectDate(String date) {
    setState(() {
      selectedDate = date;
    });
  }

  Future<void> _refresh() async {
    setState(() {
      _refreshNonce++;
    });
  }

  void _openWebFallback() {
    unawaited(
      pushAdaptivePage<void>(
        context,
        builder: (_) => const GenericWebViewPage(
          title: '校园心理咨询',
          url: CounselingService.webUrl,
          cookieType: CookieType.egateApp,
        ),
      ),
    );
  }

  Future<void> _openBookingDialog(String date, CounselingSlot slot) async {
    final booked = await showTgMorphDialog<bool>(
      context: context,
      builder: (_) => _CounselingBookingDialog(
        service: service,
        date: date,
        slot: slot,
        onOpenWeb: _openWebFallback,
      ),
    );
    if (!mounted || booked != true) return;
    showAdaptiveFeedback(
      context: context,
      message: '心理咨询预约已提交',
      style: AdaptiveFeedbackStyle.success,
    );
    setState(() {
      _bookingRevision++;
      tab = 0;
      selectedDate = null;
    });
  }

  Widget scheduleList(List<CounselingSlot> items) => TpCard(
        child: Column(
          children: [
            if (items.isEmpty) const TpCell(title: '当日暂无排班'),
            for (final item in items)
              TpCell(
                title: [item.periodLabel, item.name]
                    .where((v) => v.isNotEmpty)
                    .join('　'),
                subtitle: [item.time, item.place, item.displayStatus, item.bio]
                    .where((v) => v.isNotEmpty)
                    .join('\n'),
                subtitleMaxLines: null,
                trailing: item.isBookable && selectedDate != null
                    ? TpButton(
                        variant: TpButtonVariant.text,
                        size: TpButtonSize.small,
                        onPressed: () =>
                            _openBookingDialog(selectedDate!, item),
                        label: '预约',
                      )
                    : null,
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final topInset = AdaptiveNavigationScaffold.contentTopInsetOf(context);
    return AdaptiveNavigationScaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar:
          AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: '心理咨询',
          leadingItems: const [
            IosNativeNavigationBarItem(
              id: 'back',
              title: '返回',
              sfSymbol: 'chevron.left',
              accessibilityLabel: '返回',
              placementGroup: 'leading-main',
            ),
          ],
          trailingItems: const [
            IosNativeNavigationBarItem(
              id: 'refresh',
              sfSymbol: 'arrow.clockwise',
              accessibilityLabel: '刷新',
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            } else if (id == 'refresh') {
              unawaited(_refresh());
            }
          },
        ),
        material: () => BlurredAppBar(
          title: const Text('心理咨询'),
          actions: [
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
      body: PageRefreshIndicator(
        onRefresh: _refresh,
        child: EgateVisitBody(
          topInset: topInset,
          children: [
            AdaptiveSegmentedControl(
              value: tab,
              segments: const ['我的预约', '日期排班'],
              onChanged: changeTab,
            ),
            TpButton(
              variant: TpButtonVariant.secondary,
              onPressed: _openWebFallback,
              icon: TpIcons.externalLink,
              label: '在校园网页中预约',
            ),
            if (tab == 0)
              EgateQueryResult(
                key: ValueKey(('my', _bookingRevision, _refreshNonce)),
                load: service.myReservations,
                builder: (items) => TpCard(
                  child: Column(
                    children: [
                      if (items.isEmpty)
                        TpCell(
                          title: '暂无预约',
                          trailing: TpButton(
                            variant: TpButtonVariant.text,
                            size: TpButtonSize.small,
                            onPressed: () => changeTab(1),
                            label: '查看排班',
                          ),
                        ),
                      for (final b in items)
                        TpCell(
                          title: [b.date, b.period]
                              .where((v) => v.isNotEmpty)
                              .join('　'),
                          subtitle: [b.name, b.place, b.bio, b.contact]
                              .where((v) => v.isNotEmpty)
                              .join('\n'),
                          subtitleMaxLines: null,
                        ),
                    ],
                  ),
                ),
              ),
            if (tab == 1)
              EgateQueryResult(
                key: ValueKey(('dates', _refreshNonce)),
                load: service.dates,
                builder: (items) => items.isEmpty
                    ? const TpCard(child: TpCell(title: '暂无可预约日期'))
                    : Wrap(
                        spacing: TpTokens.space2,
                        runSpacing: TpTokens.space2,
                        children: [
                          for (final date in items)
                            TpChip(
                              label: date,
                              selected: selectedDate == date,
                              variant: TpChipVariant.choice,
                              onTap: () => selectDate(date),
                            ),
                        ],
                      ),
              ),
            if (tab == 1 && selectedDate != null)
              EgateQueryResult(
                key: ValueKey((selectedDate, _refreshNonce)),
                load: () => service.slots(selectedDate!),
                builder: scheduleList,
              ),
          ],
        ),
      ),
    );
  }
}

class _CounselingBookingDialog extends StatefulWidget {
  const _CounselingBookingDialog({
    required this.service,
    required this.date,
    required this.slot,
    required this.onOpenWeb,
  });

  final CounselingService service;
  final String date;
  final CounselingSlot slot;
  final VoidCallback onOpenWeb;

  @override
  State<_CounselingBookingDialog> createState() =>
      _CounselingBookingDialogState();
}

class _CounselingBookingDialogState extends State<_CounselingBookingDialog> {
  final _formKey = GlobalKey<FormState>();
  final phoneCtrl = TextEditingController();
  final noteCtrl = TextEditingController();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    phoneCtrl.dispose();
    noteCtrl.dispose();
    super.dispose();
  }

  String _maskPhone(String input) {
    final value = input.trim();
    if (value.length == 11) {
      return '${value.substring(0, 3)}****${value.substring(7)}';
    }
    return '****';
  }

  Future<void> _submit() async {
    if (busy) return;
    if (!_formKey.currentState!.validate()) return;
    final phone = phoneCtrl.text.trim();
    final confirm = await showAdaptiveAlertDialog<bool>(
      context: context,
      title: '确认提交心理咨询预约？',
      message: [
        '日期：${widget.date}',
        if (widget.slot.periodLabel.isNotEmpty || widget.slot.time.isNotEmpty)
          '时段：${[widget.slot.periodLabel, widget.slot.time].where((v) => v.isNotEmpty).join(' ')}',
        if (widget.slot.name.isNotEmpty) '咨询师：${widget.slot.name}',
        '手机号：${_maskPhone(phone)}',
      ].join('\n'),
      actions: const [
        AdaptiveAlertAction(label: '取消', value: false),
        AdaptiveAlertAction(label: '确认预约', value: true, isDefault: true),
      ],
    );
    if (confirm != true || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.service.bookSlot(
        date: widget.date,
        slot: widget.slot,
        phone: phone,
        note: noteCtrl.text,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on CampusRequestException catch (e) {
      if (mounted) setState(() => error = e.message);
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = '预约提交失败，请检查网络或前往校园网页办理');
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
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: TpDialog(
        maxWidth: 440,
        title: '预约心理咨询',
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
                        [
                          widget.date,
                          widget.slot.periodLabel,
                          widget.slot.name,
                        ].where((v) => v.isNotEmpty).join(' · '),
                      ),
                      const SizedBox(height: TpTokens.space3),
                      TpTextFormField(
                        key: const ValueKey('counseling-phone'),
                        controller: phoneCtrl,
                        keyboardType: TextInputType.phone,
                        label: '手机号（11 位）',
                        validator: (v) =>
                            CounselingService.validPhone(v ?? '') ? null : '请输入 11 位中国大陆手机号',
                      ),
                      const SizedBox(height: TpTokens.space2),
                      TpTextFormField(
                        key: const ValueKey('counseling-note'),
                        controller: noteCtrl,
                        minLines: 2,
                        maxLines: 4,
                        label: '咨询简述（选填）',
                      ),
                      const SizedBox(height: TpTokens.space2),
                      Text(
                        '仅本次访问内存保留，离开页面或换号自动清空',
                        style: TpTypography.itemMeta(colors),
                      ),
                      if (error != null) ...[
                        const SizedBox(height: TpTokens.space2),
                        Text(error!, style: TextStyle(color: colors.dangerRed)),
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
                  onPressed: busy ? null : () => Navigator.of(context).pop(false),
                  label: '取消',
                ),
                TpButton(
                  variant: TpButtonVariant.text,
                  size: TpButtonSize.small,
                  onPressed: busy
                      ? null
                      : () {
                          Navigator.of(context).pop(false);
                          widget.onOpenWeb();
                        },
                  label: '网页完整预约',
                ),
                TpButton(
                  variant: TpButtonVariant.primary,
                  size: TpButtonSize.small,
                  onPressed: busy ? null : _submit,
                  label: busy ? '提交中…' : '提交预约',
                ),
              ],
            ),
          ],
        ),
        actions: const [],
      ),
    );
  }
}
