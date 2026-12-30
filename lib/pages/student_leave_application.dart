import 'package:flutter/material.dart';

import '../components/components.dart';
import '../models/student_leave.dart';
import '../services/campus/campus_errors.dart';
import '../services/student_leave_service.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_date_picker.dart';
import '../widgets/adaptive_select.dart';
import 'student_leave_editor.dart';

export 'student_leave_editor.dart' show openStudentLeaveEditor;

/// Mounted inside the account-scoped history so draft selections expire with it.
class StudentLeaveApplication extends StatefulWidget {
  const StudentLeaveApplication({super.key, required this.service, required this.schoolFormButton});
  final StudentLeaveService service;

  final Widget schoolFormButton;

  @override
  State<StudentLeaveApplication> createState() => _StudentLeaveApplicationState();
}

class _StudentLeaveApplicationState extends State<StudentLeaveApplication> {
  late final revision = widget.service.revision;
  Future<LeaveApplicationInfo>? info;
  String? property;
  Future<List<LeaveKind>>? types;
  LeaveKind? kind;
  DateTimeRange? dates;
  Future<String>? courses;

  void loadInfo() {
    final pending = widget.service.applicationInfo(revision);
    setState(() {
      info = pending;
    });
  }

  void selectProperty(String? value) {
    if (value == null) return;
    setState(() {
      property = value;
      types = widget.service.leaveTypes(value, revision);
      kind = null;
      dates = null;
      courses = null;
    });
  }

  Future<void> selectDates() async {
    final currentKind = kind;
    if (currentKind == null) return;
    final today = DateTime.now();
    final maxYear = [
      today.year + 2,
      if (dates != null) dates!.end.year + 1,
    ].reduce((a, b) => a > b ? a : b);
    final selected = await showAdaptiveDateRangePicker(
      context: context,
      initialDateRange: dates,
      firstDate: currentKind.earliestStart(today),
      lastDate: DateTime(maxYear, 12, 31),
      title: '选择请假日期',
    );
    if (!mounted || selected == null || widget.service.revision != revision) return;
    setState(() {
      dates = selected;
      courses = widget.service.affectedCourses(selected.start, selected.end, revision);
    });
  }

  Widget retry(Object? error, VoidCallback action) => Row(
        children: [
          Expanded(child: Text(error is CampusRequestException ? error.message : '查询失败')),
          TpButton(
            variant: TpButtonVariant.text,
            size: TpButtonSize.small,
            onPressed: action,
            label: '重试',
          ),
        ],
      );

  @override
  Widget build(BuildContext context) => TpCard(
        child: TpExpansionTile(
          title: '请假申请',
          subtitle: '查看申请资格、假种和请假期间的课程',
          onExpansionChanged: (open) {
            if (open && info == null) {
              loadInfo();
            }
          },
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (info != null)
                    FutureBuilder<LeaveApplicationInfo>(
                      future: info,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const TpProgressBar();
                        }
                        if (snapshot.hasError) {
                          return retry(
                            snapshot.error,
                            loadInfo,
                          );
                        }
                        final data = snapshot.requireData;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text('本学期已请假 ${data.daysUsed} 天'),
                            const SizedBox(height: 8),
                            if (!data.eligible)
                              Text(data.reason.isEmpty ? '当前无法申请请假' : data.reason)
                            else ...[
                              AdaptiveSelect(
                                label: '请假性质',
                                width: double.infinity,
                                value: data.properties.containsKey(property)
                                    ? property
                                    : null,
                                placeholder: '请选择请假性质',
                                options: [
                                  for (final entry in data.properties.entries)
                                    AdaptiveSelectOption(
                                      value: entry.key,
                                      label: entry.value,
                                    ),
                                ],
                                onChanged: selectProperty,
                              ),
                              const SizedBox(height: TpTokens.space3),
                              if (types != null)
                                FutureBuilder<List<LeaveKind>>(
                                  future: types,
                                  builder: (context, result) {
                                    if (result.connectionState != ConnectionState.done) {
                                      return const TpProgressBar();
                                    }
                                    if (result.hasError) {
                                      return retry(result.error, () => selectProperty(property));
                                    }
                                    if (result.requireData.isEmpty) {
                                      return const Text('当前性质下没有可选假种');
                                    }
                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: TpTokens.space3),
                                      child: AdaptiveSelect(
                                        key: ValueKey(property),
                                        label: '请假类型',
                                        width: double.infinity,
                                        value: result.requireData
                                                .any((item) => item.id == kind?.id)
                                            ? kind?.id
                                            : null,
                                        placeholder: '请选择请假类型',
                                        options: [
                                          for (final item in result.requireData)
                                            AdaptiveSelectOption(
                                              value: item.id,
                                              label: item.label,
                                            ),
                                        ],
                                        onChanged: (value) {
                                          final matched = result.requireData
                                              .where((item) => item.id == value)
                                              .firstOrNull;
                                          setState(() {
                                            kind = matched;
                                            dates = null;
                                            courses = null;
                                          });
                                        },
                                      ),
                                    );
                                  },
                                ),
                              if (kind != null)
                                TpButton(
                                  variant: TpButtonVariant.secondary,
                                  icon: TpIcons.calendar,
                                  onPressed: selectDates,
                                  label: dates == null
                                      ? '选择请假日期'
                                      : '${_day(dates!.start)} 至 ${_day(dates!.end)}',
                                ),
                              if (courses != null)
                                FutureBuilder<String>(
                                  future: courses,
                                  builder: (context, result) {
                                    if (result.connectionState != ConnectionState.done) {
                                      return const TpProgressBar();
                                    }
                                    if (result.hasError) {
                                      return retry(
                                        result.error,
                                        () => setState(() {
                                          courses = widget.service
                                              .affectedCourses(dates!.start, dates!.end, revision);
                                        }),
                                      );
                                    }
                                    return Text(
                                      result.requireData.isEmpty
                                          ? '所选日期没有课程'
                                          : '涉及课程：${result.requireData}',
                                    );
                                  },
                                ),
                              if (dates != null && kind != null)
                                TpButton(
                                  variant: TpButtonVariant.primary,
                                  onPressed: () => openStudentLeaveEditor(
                                    context,
                                    widget.service,
                                    initial: {
                                      'QJXZ': property!,
                                      'QJXZ_DISPLAY': data.properties[property!]!,
                                      'QJLX': kind!.id,
                                      'QJLX_DISPLAY': kind!.label,
                                      'QJKSRQ': _day(dates!.start),
                                      'QJJSRQ': _day(dates!.end),
                                    },
                                  ),
                                  label: '填写申请',
                                ),
                            ],
                          ],
                        );
                      },
                    ),
                  widget.schoolFormButton,
                ],
              ),
            ),
          ],
        ),
      );

  String _day(DateTime date) => date.toIso8601String().substring(0, 10);
}
