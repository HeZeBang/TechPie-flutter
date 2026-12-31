import 'package:flutter/material.dart';

import '../components/components.dart';
import '../services/activity_venue_service.dart';
import '../services/campus/campus_errors.dart';
import '../theme/theme.dart';
import '../utils/tg_springs.dart';

Future<bool?> showActivityVenueApplicationsDialog(
  BuildContext context,
  ActivityVenueBookingService service,
  Listenable accountChanges, {
  Map<String, String> knownVenueNames = const {},
  Set<String> confirmedNumbers = const {},
  ValueChanged<String>? onSubmitted,
}) =>
    showTgMorphDialog<bool>(
      context: context,
      builder: (_) => _ActivityVenueApplicationsDialog(
        service: service,
        accountChanges: accountChanges,
        knownVenueNames: knownVenueNames,
        confirmedNumbers: confirmedNumbers,
        onSubmitted: onSubmitted,
      ),
    );

class _ActivityVenueApplicationsDialog extends StatefulWidget {
  const _ActivityVenueApplicationsDialog({
    required this.service,
    required this.accountChanges,
    required this.knownVenueNames,
    required this.confirmedNumbers,
    required this.onSubmitted,
  });

  final ActivityVenueBookingService service;
  final Listenable accountChanges;
  final Map<String, String> knownVenueNames;
  final Set<String> confirmedNumbers;
  final ValueChanged<String>? onSubmitted;

  @override
  State<_ActivityVenueApplicationsDialog> createState() => _ActivityVenueApplicationsDialogState();
}

class _ActivityVenueApplicationsDialogState extends State<_ActivityVenueApplicationsDialog> {
  List<ActivityVenueApplication> _applications = const [];
  String? _readError;
  final _results = <String, String>{};
  final _visibleNumbers = <String>{};
  String? _checking;
  int _accountGeneration = 0;

  @override
  void initState() {
    super.initState();
    _readLocal();
    widget.accountChanges.addListener(_accountChanged);
  }

  @override
  void dispose() {
    widget.accountChanges.removeListener(_accountChanged);
    super.dispose();
  }

  void _accountChanged() => setState(() {
        _accountGeneration++;
        _checking = null;
        _readLocal();
      });

  void _readLocal() {
    try {
      _applications = widget.service
          .recentApplications()
          .where((application) => !widget.confirmedNumbers.contains(application.number))
          .toList();
      _readError = null;
    } on CampusRequestException catch (error) {
      _applications = const [];
      _results.clear();
      _visibleNumbers.clear();
      _readError = error.message;
    }
  }

  String _dateLabel(String day) {
    final date = DateTime.tryParse(day);
    return date == null ? day : '${date.year}年${date.month}月${date.day}日';
  }

  Future<void> _check(String number) async {
    if (_checking != null || _readError != null) return;
    final generation = _accountGeneration;
    setState(() => _checking = number);
    String result;
    try {
      final status = await widget.service.checkApplication(number);
      if (!mounted || generation != _accountGeneration) return;
      if (status == ActivityVenueApplicationStatus.submitted) widget.onSubmitted?.call(number);
      result = switch (status) {
        ActivityVenueApplicationStatus.submitted => '已找到提交记录，返回「我的预约」即可查看审核状态。',
        ActivityVenueApplicationStatus.detailSaved => '已找到预约明细。若时段仍可申请，可以按原填写内容重新核对后继续提交。',
        ActivityVenueApplicationStatus.awaitingConfirmation => '学校暂未显示提交结果。请稍后核对，或在 Egate「我的借用」查看。',
        ActivityVenueApplicationStatus.notFound => '暂未找到申请记录。请稍后核对，避免重复提交。',
      };
    } on CampusRequestException catch (error) {
      result = '暂时无法核对。${error.message}';
    } catch (_) {
      result = '暂时无法核对，请稍后重试。';
    }
    if (!mounted || generation != _accountGeneration) return;
    setState(() {
      _results[number] = result;
      _checking = null;
    });
  }

  @override
  Widget build(BuildContext context) => TpDialog(
        title: '待核对申请',
        scrollable: true,
        maxWidth: 460,
        content: _applications.isEmpty
            ? Text(_readError ?? '当前没有待核对的申请。')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final application in _applications)
                    Padding(
                      padding: const EdgeInsets.only(bottom: TpTokens.space3),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.knownVenueNames[application.venueId] ??
                                application.venueName ??
                                '活动场馆预约',
                            style: TpTypography.cardTitle(context.tpColors),
                          ),
                          Text('预约日期 ${_dateLabel(application.day)}'),
                          if (_results[application.number] case final result?)
                            Semantics(liveRegion: true, child: Text(result)),
                          Wrap(
                            spacing: TpTokens.space2,
                            children: [
                              TpButton(
                                variant: TpButtonVariant.text,
                                size: TpButtonSize.small,
                                onPressed: _checking == null
                                    ? () => _check(application.number)
                                    : null,
                                label: _checking == application.number
                                    ? '正在核对…'
                                    : '查询学校记录',
                              ),
                              TpButton(
                                variant: TpButtonVariant.text,
                                size: TpButtonSize.small,
                                onPressed: () => setState(() {
                                  if (!_visibleNumbers.remove(application.number)) {
                                    _visibleNumbers.add(application.number);
                                  }
                                }),
                                label: _visibleNumbers.contains(application.number)
                                    ? '收起编号'
                                    : '查看编号',
                              ),
                            ],
                          ),
                          if (_visibleNumbers.contains(application.number)) ...[
                            const Text('Egate 申请编号'),
                            SelectableText(application.number),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
        actions: [
          const TpDialogAction(
            label: '关闭',
            result: false,
          ),
          TpDialogAction(
            label: '打开 Egate',
            isDefault: true,
            enabled: _readError == null,
            result: true,
          ),
        ],
      );
}
