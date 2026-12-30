import 'dart:async';

import 'package:flutter/material.dart';

import '../components/components.dart';
import '../services/activity_venue_service.dart';
import '../services/campus/campus_errors.dart';
import '../theme/theme.dart';
import '../utils/tg_springs.dart';
import '../widgets/adaptive_alert_dialog.dart';
import '../widgets/adaptive_select.dart';
import '../widgets/egate_visit.dart';

Future<ActivityVenueReceipt?> showActivityVenueBookingDialog(
  BuildContext context, {
  required ActivityVenue venue,
  required DateTime date,
  required List<ActivityVenueSlot> slots,
  required ActivityVenueBookingService service,
  required VoidCallback onOpenWeb,
  Listenable? accountChanges,
  String? initialSlot,
}) =>
    showTgMorphDialog<ActivityVenueReceipt>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ActivityVenueBookingDialog(
        venue: venue,
        date: date,
        slots: slots,
        service: service,
        accountChanges: accountChanges,
        initialSlot: initialSlot,
        onOpenWeb: onOpenWeb,
      ),
    );

class _ActivityVenueBookingDialog extends StatefulWidget {
  const _ActivityVenueBookingDialog({
    required this.venue,
    required this.date,
    required this.slots,
    required this.service,
    required this.accountChanges,
    required this.initialSlot,
    required this.onOpenWeb,
  });

  final ActivityVenue venue;
  final DateTime date;
  final List<ActivityVenueSlot> slots;
  final ActivityVenueBookingService service;
  final Listenable? accountChanges;
  final String? initialSlot;
  final VoidCallback onOpenWeb;

  @override
  State<_ActivityVenueBookingDialog> createState() => _ActivityVenueBookingDialogState();
}

class _ActivityVenueBookingDialogState extends State<_ActivityVenueBookingDialog> {
  static final _wholeNumber = RegExp(r'^[0-9０-９]+$');
  static final _wideDigit = RegExp(r'[０-９]');

  final _form = GlobalKey<FormState>();
  final _errorMessage = GlobalKey();
  final _people = TextEditingController();
  final _reason = TextEditingController();
  final _otherDepartment = TextEditingController();
  late final _selected = <String>{
    if (widget.initialSlot case final id?
        when widget.slots.any((slot) => slot.id == id && slot.available))
      id,
  };
  ActivityVenueDepartment? _department;
  bool _busy = false;
  bool _staleAccount = false;
  String? _error;
  String? _pendingNumber;

  String get _dateLabel => '${widget.date.year}年${widget.date.month}月${widget.date.day}日';

  @override
  void initState() {
    super.initState();
    widget.accountChanges?.addListener(_accountChanged);
  }

  @override
  void didUpdateWidget(covariant _ActivityVenueBookingDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountChanges != widget.accountChanges) {
      oldWidget.accountChanges?.removeListener(_accountChanged);
      widget.accountChanges?.addListener(_accountChanged);
    }
  }

  void _accountChanged() {
    if (!mounted || widget.service.isCurrentOwner) return;
    setState(() => _staleAccount = true);
    if (ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  int? _parsePeople(String? input) {
    final value = input?.trim() ?? '';
    if (!_wholeNumber.hasMatch(value)) return null;
    final normalized = value.replaceAllMapped(
      _wideDigit,
      (match) => String.fromCharCode(match[0]!.codeUnitAt(0) - 0xfee0),
    );
    return int.tryParse(normalized);
  }

  @override
  void dispose() {
    widget.accountChanges?.removeListener(_accountChanged);
    _people.dispose();
    _reason.dispose();
    _otherDepartment.dispose();
    super.dispose();
  }

  void _showError(String message, {String? pendingNumber}) {
    setState(() {
      _error = message;
      _pendingNumber = pendingNumber;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_errorMessage.currentContext case final target?) {
        unawaited(Scrollable.ensureVisible(target, duration: const Duration(milliseconds: 180)));
      }
    });
  }

  Future<void> _submit() async {
    if (_busy || _staleAccount || _form.currentState == null) return;
    if (!widget.service.isCurrentOwner) {
      _accountChanged();
      return;
    }
    if (_error != null) setState(() => _error = null);
    if (_selected.isEmpty) {
      _showError('请至少选择一个时段。');
      return;
    }
    final invalidFields = _form.currentState!.validateGranularly();
    if (invalidFields.isNotEmpty) {
      await Scrollable.ensureVisible(
        invalidFields.first.context,
        alignment: 0.5,
        duration: const Duration(milliseconds: 180),
      );
      return;
    }
    FocusScope.of(context).unfocus();
    final department = _department!;
    final input = ActivityVenueBookingInput(
      date: widget.date,
      slots: widget.slots.where((slot) => _selected.contains(slot.id)).map((slot) => slot.id),
      department: department.id,
      otherDepartment: department.id == '99' ? _otherDepartment.text.trim() : '',
      people: _parsePeople(_people.text)!,
      reason: _reason.text.trim(),
    );
    setState(() {
      _busy = true;
      _error = null;
    });
    ActivityVenueReceipt? receipt;
    try {
      final confirmed = await showAdaptiveAlertDialog<bool>(
        context: context,
        title: '确认提交场馆申请？',
        useNativeDialog: false,
        message: [
          widget.venue.name,
          _dateLabel,
          for (final slot in widget.slots)
            if (input.slots.contains(slot.id)) slot.time,
          '${input.otherDepartment.isEmpty ? department.name : input.otherDepartment} · ${input.people} 人',
          input.reason,
          '提交后无法修改，审批结果以 Egate 为准。',
        ].join('\n'),
        actions: const [
          AdaptiveAlertAction(label: '返回修改', value: false, isCancel: true),
          AdaptiveAlertAction(label: '确认提交', value: true, isDefault: true),
        ],
      );
      if (!mounted) return;
      if (_staleAccount || !widget.service.isCurrentOwner) {
        Navigator.of(context).pop();
        return;
      }
      if (confirmed != true) return;
      receipt = await widget.service.submit(widget.venue, input);
    } on ActivityVenuePendingApplication catch (error) {
      if (mounted) _showError(error.message, pendingNumber: error.number);
    } on CampusRequestException catch (error) {
      if (mounted) _showError(error.message);
    } catch (_) {
      if (mounted) _showError('无法确认申请结果，请先在 Egate「我的借用」核对。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted && receipt != null) Navigator.of(context).pop(receipt);
  }

  Future<void> _checkPendingApplication() async {
    final number = _pendingNumber;
    if (_busy || _staleAccount || number == null) return;
    if (!widget.service.isCurrentOwner) {
      _accountChanged();
      return;
    }
    setState(() => _busy = true);
    var submitted = false;
    try {
      final status = await widget.service.checkApplication(number);
      if (!mounted) return;
      switch (status) {
        case ActivityVenueApplicationStatus.submitted:
          submitted = true;
        case ActivityVenueApplicationStatus.detailSaved:
          _showError('已找到预约明细。请按原填写内容核对后继续提交。');
        case ActivityVenueApplicationStatus.awaitingConfirmation:
        case ActivityVenueApplicationStatus.notFound:
          _showError('学校暂未显示提交结果。请稍后查询，或在 Egate「我的借用」核对。', pendingNumber: number);
      }
    } on CampusRequestException catch (error) {
      if (mounted) _showError(error.message, pendingNumber: number);
    } catch (_) {
      if (mounted) _showError('暂时无法查询学校记录，请稍后重试。', pendingNumber: number);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted && submitted) Navigator.of(context).pop((number: number, existing: true));
  }

  @override
  Widget build(BuildContext context) {
    final awaitingConfirmation = _pendingNumber != null;
    final action = awaitingConfirmation ? _checkPendingApplication : _submit;
    final actionLabel = awaitingConfirmation ? '查询学校记录' : '核对申请';
    final blocked = _busy || _staleAccount;
    final media = MediaQuery.of(context);
    return PopScope(
      canPop: !_busy,
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: TpDialog(
          title: '预约${widget.venue.name}',
          maxWidth: 460,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: EgateQueryResult<List<ActivityVenueDepartment>>(
                    load: () => widget.service.prepareBooking(widget.venue),
                    builder: _fields,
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
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    label: '关闭',
                  ),
                  TpButton(
                    variant: TpButtonVariant.text,
                    size: TpButtonSize.small,
                    onPressed: blocked
                        ? null
                        : () {
                            Navigator.of(context).pop();
                            widget.onOpenWeb();
                          },
                    label: '在 Egate 办理或核对',
                  ),
                  TpButton(
                    variant: TpButtonVariant.primary,
                    size: TpButtonSize.small,
                    onPressed: blocked || (_department == null && !awaitingConfirmation)
                        ? null
                        : action,
                    label: _busy ? '请稍候…' : actionLabel,
                  ),
                ],
              ),
            ],
          ),
          actions: const [],
        ),
      ),
    );
  }

  Widget _fields(List<ActivityVenueDepartment> departments) {
    final fieldsEnabled = !_busy && !_staleAccount && _pendingNumber == null;
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_dateLabel),
          const SizedBox(height: TpTokens.space2),
          Wrap(
            spacing: TpTokens.space2,
            runSpacing: TpTokens.space1,
            children: [
              for (final slot in widget.slots)
                TpChip(
                  label: slot.time,
                  variant: TpChipVariant.filter,
                  selected: _selected.contains(slot.id),
                  enabled: !(_busy || _staleAccount),
                  onTap: () => setState(() {
                    if (!_selected.remove(slot.id)) {
                      _selected.add(slot.id);
                    }
                    _pendingNumber = null;
                    _error = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: TpTokens.space3),
          AdaptiveSelect(
            label: '申请部门',
            placeholder: '请选择申请部门',
            width: double.infinity,
            enabled: fieldsEnabled,
            value: _department?.id,
            options: [
              for (final item in departments)
                AdaptiveSelectOption(value: item.id, label: item.name),
            ],
            onChanged: (id) =>
                setState(() => _department = departments.firstWhere((item) => item.id == id)),
          ),
          if (_department?.id == '99') ...[
            const SizedBox(height: TpTokens.space2),
            TpTextFormField(
              controller: _otherDepartment,
              autovalidateMode: AutovalidateMode.onUserInteractionIfError,
              enabled: fieldsEnabled,
              maxLength: 200,
              label: '其他部门名称',
              validator: (value) => (value ?? '').trim().isEmpty ? '请填写部门名称' : null,
            ),
          ],
          const SizedBox(height: TpTokens.space2),
          TpTextFormField(
            controller: _people,
            autovalidateMode: AutovalidateMode.onUserInteractionIfError,
            enabled: fieldsEnabled,
            keyboardType: TextInputType.number,
            label: '活动人数',
            validator: (value) => (_parsePeople(value) ?? 0) < 1 ? '请输入有效人数' : null,
          ),
          const SizedBox(height: TpTokens.space2),
          TpTextFormField(
            controller: _reason,
            autovalidateMode: AutovalidateMode.onUserInteractionIfError,
            enabled: fieldsEnabled,
            minLines: 2,
            maxLines: 4,
            maxLength: 3000,
            label: '申请理由',
            validator: (value) => (value ?? '').trim().isEmpty ? '请填写申请理由' : null,
          ),
          if (_error case final message?) ...[
            const SizedBox(height: TpTokens.space2),
            Semantics(
              key: _errorMessage,
              liveRegion: true,
              child: Text(message, style: TextStyle(color: context.tpColors.dangerRed)),
            ),
          ],
        ],
      ),
    );
  }
}
