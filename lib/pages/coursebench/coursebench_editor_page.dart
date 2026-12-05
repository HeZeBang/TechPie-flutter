import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/coursebench_models.dart';
import '../../services/coursebench_service.dart';
import '../../services/service_provider.dart';
import '../../theme/theme.dart';
import '../../widgets/adaptive_button.dart';
import '../../widgets/adaptive_feedback.dart';
import '../../widgets/adaptive_navigation_scaffold.dart';
import '../../widgets/adaptive_page_navigation.dart';
import '../../widgets/adaptive_segmented_control.dart';
import '../../widgets/adaptive_select.dart';
import '../../widgets/adaptive_switch.dart';
import '../../widgets/blurred_app_bar.dart';
import '../../widgets/coursebench/coursebench_connect_dialog.dart';
import '../../widgets/coursebench/coursebench_markdown.dart';
import '../../widgets/design_system/design_system.dart';
import '../../widgets/ios/ios_native_navigation_bar.dart';

/// Page for creating or editing a CourseBench review with 4-dimension ratings,
/// Markdown preview, anonymous toggle, and debounced per-user draft saving.
class CourseBenchEditorPage extends StatefulWidget {
  const CourseBenchEditorPage({
    super.key,
    required this.course,
    required this.groups,
    this.initialGroupId,
    this.existingComment,
  });

  final CourseBenchCourse course;
  final List<CourseBenchCourseGroup> groups;
  final int? initialGroupId;
  final CourseBenchComment? existingComment;

  @override
  State<CourseBenchEditorPage> createState() => _CourseBenchEditorPageState();
}

class _CourseBenchEditorPageState extends State<CourseBenchEditorPage> {
  final _titleCtrl = TextEditingController();
  final _contentCtrl = TextEditingController();
  late final List<int> _semesters = CourseBenchSemester.availableSemesters();

  late int _groupId;
  late int _semester;
  late List<int> _scores;
  bool _isAnonymous = true;
  int _editorMode = 0; // 0 = 编辑, 1 = 预览
  bool _submitting = false;
  bool _checkingWriteReady = false;
  CourseBenchDraft? _pendingDraft;
  Timer? _draftTimer;
  CourseBenchService? _service;
  bool _draftChecked = false;

  bool get _isEditing => widget.existingComment != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingComment;
    if (existing != null) {
      _groupId = existing.group?.id ?? widget.initialGroupId ?? widget.groups.firstOrNull?.id ?? 0;
      _semester = existing.semester > 0 ? existing.semester : CourseBenchSemester.defaultSemester();
      if (!_semesters.contains(_semester)) {
        _semesters.insert(0, _semester);
      }
      _scores = [
        for (var i = 0; i < CourseBenchScore.dimensionCount; i++)
          (i < existing.scores.length ? existing.scores[i].round().clamp(1, 5) : 3),
      ];
      _isAnonymous = existing.isAnonymous;
      _titleCtrl.text = existing.title;
      _contentCtrl.text = existing.content;
    } else {
      _groupId = widget.initialGroupId ?? widget.groups.firstOrNull?.id ?? 0;
      _semester = CourseBenchSemester.defaultSemester();
      _scores = List<int>.filled(CourseBenchScore.dimensionCount, 4);
    }

    _titleCtrl.addListener(_scheduleDraftSave);
    _contentCtrl.addListener(_scheduleDraftSave);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ServiceProvider.of(context).courseBenchService;
    if (!identical(next, _service)) {
      _service = next;
      if (!_isEditing && !_draftChecked && next != null && _groupId > 0) {
        _draftChecked = true;
        _pendingDraft = next.loadDraft(_groupId);
      }
    }
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    _titleCtrl.removeListener(_scheduleDraftSave);
    _contentCtrl.removeListener(_scheduleDraftSave);
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    super.dispose();
  }

  void _scheduleDraftSave() {
    if (_isEditing || _groupId <= 0) return;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 800), _saveDraftNow);
  }

  void _saveDraftNow() {
    final service = _service;
    if (service == null || _isEditing || _groupId <= 0) return;
    unawaited(
      service.saveDraft(
        CourseBenchDraft(
          groupId: _groupId,
          title: _titleCtrl.text,
          content: _contentCtrl.text,
          semester: _semester,
          isAnonymous: _isAnonymous,
          scores: List<int>.unmodifiable(_scores),
          updatedAt: DateTime.now(),
        ),
      ),
    );
  }

  void _applyDraft() {
    final draft = _pendingDraft;
    if (draft == null) return;
    setState(() {
      _titleCtrl.text = draft.title;
      _contentCtrl.text = draft.content;
      if (_semesters.contains(draft.semester)) {
        _semester = draft.semester;
      }
      _isAnonymous = draft.isAnonymous;
      for (var i = 0; i < CourseBenchScore.dimensionCount && i < draft.scores.length; i++) {
        _scores[i] = draft.scores[i].clamp(1, 5);
      }
      _pendingDraft = null;
    });
  }

  void _discardDraft() {
    final service = _service;
    setState(() => _pendingDraft = null);
    if (service != null && _groupId > 0) {
      unawaited(service.clearDraft(_groupId));
    }
  }

  void _onGroupChanged(int nextGroupId) {
    setState(() {
      _groupId = nextGroupId;
      _pendingDraft = _isEditing ? null : _service?.loadDraft(nextGroupId);
    });
  }

  Future<void> _submit() async {
    final service = _service;
    if (service == null) return;
    final title = _titleCtrl.text.trim();
    final content = _contentCtrl.text.trim();
    if (title.isEmpty) {
      showAdaptiveFeedback(
        context: context,
        message: '请输入评教标题',
        style: AdaptiveFeedbackStyle.error,
      );
      return;
    }
    if (title.length > 200) {
      showAdaptiveFeedback(
        context: context,
        message: '标题长度不能超过 200 字',
        style: AdaptiveFeedbackStyle.error,
      );
      return;
    }
    if (content.isEmpty) {
      showAdaptiveFeedback(
        context: context,
        message: '请输入评教正文内容',
        style: AdaptiveFeedbackStyle.error,
      );
      return;
    }
    if (!_isEditing && _groupId <= 0) {
      showAdaptiveFeedback(
        context: context,
        message: '请选择授课组',
        style: AdaptiveFeedbackStyle.error,
      );
      return;
    }

    if (_checkingWriteReady || _submitting) return;
    _checkingWriteReady = true;
    final ready = await ensureCourseBenchWriteReady(context, service);
    _checkingWriteReady = false;
    if (!ready || !mounted) return;

    setState(() => _submitting = true);
    bool? success;
    try {
      success = await runCourseBenchWrite<bool>(
        context,
        service,
        () async {
          if (_isEditing) {
            await service.updateComment(
              commentId: widget.existingComment!.id,
              title: title,
              content: content,
              semester: _semester,
              isAnonymous: _isAnonymous,
              scores: List<int>.from(_scores),
            );
          } else {
            await service.postComment(
              groupId: _groupId,
              title: title,
              content: content,
              semester: _semester,
              isAnonymous: _isAnonymous,
              scores: List<int>.from(_scores),
            );
            await service.clearDraft(_groupId);
          }
          return true;
        },
        errorPrefix: _isEditing ? '更新评教失败' : '发布评教失败',
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
    if (!mounted) return;

    if (success == true) {
      showAdaptiveFeedback(
        context: context,
        message: _isEditing ? '评教已更新' : '评教发布成功',
        style: AdaptiveFeedbackStyle.success,
      );
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final topInset = AdaptiveNavigationScaffold.contentTopInsetOf(
      context,
      extra: TpTokens.pageHorizontalPadding,
    );
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Scaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar: AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: _isEditing ? '编辑评教' : '写评教',
          leadingItems: const [
            IosNativeNavigationBarItem(
              id: 'back',
              title: '取消',
              sfSymbol: 'chevron.left',
              accessibilityLabel: '取消并返回',
              placementGroup: 'leading-main',
            ),
          ],
          trailingItems: [
            IosNativeNavigationBarItem(
              id: 'submit',
              title: _submitting ? '提交中' : '发布',
              role: IosNativeNavigationBarItemRole.done,
              enabled: !_submitting,
              accessibilityLabel: '提交评教',
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<bool>(context));
            } else if (id == 'submit') {
              unawaited(_submit());
            }
          },
        ),
        material: () => BlurredAppBar(
          title: Text(_isEditing ? '编辑评教 · ${widget.course.code}' : '写评教 · ${widget.course.code}'),
        ),
      ),
      body: TpPageBody(
        maxWidth: 740,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            TpTokens.pageHorizontalPadding,
            topInset,
            TpTokens.pageHorizontalPadding,
            TpTokens.space6 + bottomInset,
          ),
          children: [
            if (_pendingDraft != null) ...[
              TpCard(
                color: colors.brandSoft,
                padding: const EdgeInsets.all(TpTokens.space3),
                child: Row(
                  children: [
                    Icon(TpIcons.document, size: TpTokens.iconM, color: colors.brandInk),
                    const SizedBox(width: TpTokens.space3),
                    Expanded(
                      child: Text(
                        '发现上次未发布的本地草稿，是否恢复？',
                        style: TpTypography.itemTitle(colors).copyWith(color: colors.brandInk),
                      ),
                    ),
                    TextButton(
                      onPressed: _discardDraft,
                      child: const Text('丢弃'),
                    ),
                    TextButton(
                      onPressed: _applyDraft,
                      child: const Text('恢复'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: TpTokens.space3),
            ],
            TpCard(
              title: '${widget.course.code} ${widget.course.name}',
              leadingIcon: TpIcons.courseBench,
              padding: const EdgeInsets.fromLTRB(
                TpTokens.space4,
                TpTokens.space1,
                TpTokens.space4,
                TpTokens.space4,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_isEditing && widget.groups.isNotEmpty) ...[
                    AdaptiveSelect(
                      label: '授课组',
                      width: double.infinity,
                      value: '$_groupId',
                      options: [
                        for (final g in widget.groups)
                          AdaptiveSelectOption(
                            value: '${g.id}',
                            label: g.teacherDisplay,
                          ),
                      ],
                      onChanged: (raw) {
                        final parsed = int.tryParse(raw);
                        if (parsed != null && parsed != _groupId) {
                          _onGroupChanged(parsed);
                        }
                      },
                    ),
                    const SizedBox(height: TpTokens.space3),
                  ],
                  AdaptiveSelect(
                    label: '修读学期',
                    width: double.infinity,
                    value: '$_semester',
                    options: [
                      for (final sem in _semesters)
                        AdaptiveSelectOption(
                          value: '$sem',
                          label: CourseBenchSemester.format(sem),
                        ),
                    ],
                    onChanged: (raw) {
                      final parsed = int.tryParse(raw);
                      if (parsed != null) {
                        setState(() => _semester = parsed);
                        _scheduleDraftSave();
                      }
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: TpTokens.space3),
            TpCard(
              title: '四维评分',
              leadingIcon: TpIcons.star,
              padding: const EdgeInsets.fromLTRB(
                TpTokens.space4,
                TpTokens.space1,
                TpTokens.space4,
                TpTokens.space4,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var dim = 0; dim < CourseBenchScore.dimensionCount; dim++) ...[
                    _buildScoreRow(context, dim),
                    if (dim < CourseBenchScore.dimensionCount - 1)
                      const SizedBox(height: TpTokens.space3),
                  ],
                ],
              ),
            ),
            const SizedBox(height: TpTokens.space3),
            TpCard(
              title: '评教内容',
              leadingIcon: TpIcons.edit,
              trailing: AdaptiveSegmentedControl(
                value: _editorMode,
                segments: const ['编辑', '预览'],
                shrinkWrap: true,
                height: 30,
                onChanged: (idx) => setState(() => _editorMode = idx),
              ),
              padding: const EdgeInsets.fromLTRB(
                TpTokens.space4,
                TpTokens.space2,
                TpTokens.space4,
                TpTokens.space4,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _titleCtrl,
                    enabled: !_submitting,
                    maxLength: 200,
                    decoration: const InputDecoration(
                      labelText: '标题',
                      hintText: '一句话概括你的上课体验',
                    ),
                  ),
                  const SizedBox(height: TpTokens.space3),
                  if (_editorMode == 0)
                    TextField(
                      controller: _contentCtrl,
                      enabled: !_submitting,
                      minLines: 6,
                      maxLines: 14,
                      keyboardType: TextInputType.multiline,
                      decoration: const InputDecoration(
                        labelText: '正文（支持 Markdown）',
                        hintText: '可以从课程内容、作业工作量、给分与考核方式等方面分享…',
                        alignLabelWithHint: true,
                      ),
                    )
                  else
                    Container(
                      constraints: const BoxConstraints(minHeight: 140),
                      padding: const EdgeInsets.all(TpTokens.space3),
                      decoration: BoxDecoration(
                        color: colors.surfaceSubtle,
                        borderRadius: BorderRadius.circular(TpTokens.radiusS),
                      ),
                      child: _contentCtrl.text.trim().isEmpty
                          ? Text('暂无正文预览', style: TpTypography.itemMeta(colors))
                          : CourseBenchMarkdown(data: _contentCtrl.text),
                    ),
                  const SizedBox(height: TpTokens.space3),
                  AdaptiveSwitchRow(
                    title: '匿名发表',
                    subtitle: '隐藏你的昵称、邮箱与个人主页关联',
                    value: _isAnonymous,
                    enabled: !_submitting,
                    onChanged: (val) {
                      setState(() => _isAnonymous = val);
                      _scheduleDraftSave();
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: TpTokens.space4),
            AdaptiveButton(
              onPressed: _submitting ? null : () => unawaited(_submit()),
              icon: TpIcons.send,
              sfSymbol: 'paperplane.fill',
              label: _isEditing ? '保存修改' : '发布评教',
              role: AdaptiveButtonRole.prominent,
              loading: _submitting,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScoreRow(BuildContext context, int dim) {
    final colors = context.tpColors;
    final val = _scores[dim];
    final (scaleLabel, activeColor) = CourseBenchScore.dimensionInfo(dim, val);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(CourseBenchScore.dimensionLabels[dim], style: TpTypography.itemTitle(colors)),
            const Spacer(),
            Text(
              '${CourseBenchScore.ratingEmojis[val - 1]} $val 分 · $scaleLabel',
              style: TpTypography.itemMeta(colors).copyWith(
                color: activeColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: TpTokens.space2),
        Row(
          children: [
            for (var v = 1; v <= 5; v++) ...[
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(TpTokens.radiusS),
                  onTap: _submitting
                      ? null
                      : () {
                          setState(() => _scores[dim] = v);
                          _scheduleDraftSave();
                        },
                  child: Container(
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: val == v
                          ? CourseBenchScore.scaleColors[v - 1]
                              .withValues(alpha: colors.isDark ? 0.25 : 0.16)
                          : colors.surfaceSubtle,
                      borderRadius: BorderRadius.circular(TpTokens.radiusS),
                      border: Border.all(
                        color: val == v ? CourseBenchScore.scaleColors[v - 1] : colors.divider,
                        width: val == v ? 1.25 : 0.75,
                      ),
                    ),
                    child: Text(
                      '$v',
                      style: TpTypography.itemTitle(colors).copyWith(
                        color: val == v
                            ? CourseBenchScore.scaleColors[v - 1]
                            : colors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
              if (v < 5) const SizedBox(width: TpTokens.space1),
            ],
          ],
        ),
      ],
    );
  }
}
