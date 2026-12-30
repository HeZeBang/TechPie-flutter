import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../components/components.dart';
import '../../models/coursebench_models.dart';
import '../../services/coursebench_service.dart';
import '../../theme/theme.dart';
import '../adaptive_alert_dialog.dart';
import '../adaptive_button.dart';
import '../adaptive_feedback.dart';
import '../adaptive_navigation_scaffold.dart';
import '../adaptive_progress_indicator.dart';
import '../adaptive_segmented_control.dart';
import '../adaptive_switch.dart';
import '../adaptive_text_input_dialog.dart';
import 'coursebench_connect_dialog.dart';

/// Opens the modal reply discussion sheet for a CourseBench review.
Future<void> showCourseBenchReplySheet(
  BuildContext context, {
  required CourseBenchService service,
  required CourseBenchComment comment,
}) {
  return AdaptiveNavigationScaffold.showSheet<void>(
    context: context,
    expandable: true,
    scrollBuilder: (sheetContext, scrollController, padding) =>
        _CourseBenchReplySheetBody(
      service: service,
      comment: comment,
      outerPadding: padding,
      scrollController: scrollController,
    ),
  );
}

class _CourseBenchReplySheetBody extends StatefulWidget {
  const _CourseBenchReplySheetBody({
    required this.service,
    required this.comment,
    required this.outerPadding,
    this.scrollController,
  });

  final CourseBenchService service;
  final CourseBenchComment comment;
  final EdgeInsets outerPadding;
  final ScrollController? scrollController;

  @override
  State<_CourseBenchReplySheetBody> createState() => _CourseBenchReplySheetBodyState();
}

class _CourseBenchReplySheetBodyState extends State<_CourseBenchReplySheetBody> {
  static final DateFormat _dateFormat = DateFormat('MM-dd HH:mm');

  final _composerCtrl = TextEditingController();
  bool _loading = true;
  bool _submitting = false;
  String? _error;
  String _sort = 'latest';
  bool _showAll = true;
  bool _isAnonymous = true;
  CourseBenchRepliesResponse? _response;
  CourseBenchReply? _replyingTo;
  final Map<int, CourseBenchReplyChain> _loadedChains = {};
  final Set<int> _loadingChainIds = {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _composerCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.service.getReplies(
        widget.comment.id,
        sort: _sort,
        showAll: _showAll,
      );
      if (!mounted) return;
      setState(() {
        _response = res;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  Future<void> _toggleChain(CourseBenchReply reply) async {
    if (_loadedChains.containsKey(reply.id)) {
      setState(() => _loadedChains.remove(reply.id));
      return;
    }
    setState(() => _loadingChainIds.add(reply.id));
    try {
      final chain = await widget.service.getReplyChain(reply.id);
      if (!mounted) return;
      setState(() {
        _loadedChains[reply.id] = chain;
        _loadingChainIds.remove(reply.id);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loadingChainIds.remove(reply.id));
      showAdaptiveFeedback(
        context: context,
        message: '加载回复上下文失败：$error',
        style: AdaptiveFeedbackStyle.error,
      );
    }
  }

  Future<void> _submitReply() async {
    final text = _composerCtrl.text.trim();
    if (text.isEmpty) {
      showAdaptiveFeedback(
        context: context,
        message: '请输入回复内容',
        style: AdaptiveFeedbackStyle.error,
      );
      return;
    }
    setState(() => _submitting = true);
    final result = await runCourseBenchWrite(
      context,
      widget.service,
      () => widget.service.postReply(
        commentId: widget.comment.id,
        parentReplyId: _replyingTo?.id,
        content: text,
        isAnonymous: _isAnonymous,
      ),
      errorPrefix: '回复失败',
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (result != null) {
      _composerCtrl.clear();
      setState(() => _replyingTo = null);
      showAdaptiveFeedback(
        context: context,
        message: '回复已发送',
        style: AdaptiveFeedbackStyle.success,
      );
      await _load();
    }
  }

  Future<void> _toggleReplyLike(CourseBenchReply reply, int targetStatus) async {
    final viewerId = widget.service.myUserId;
    if (reply.isOwnedBy(viewerId)) {
      showAdaptiveFeedback(
        context: context,
        message: '不能给自己的回复点赞',
      );
      return;
    }
    final nextStatus = reply.likeStatus == targetStatus ? 0 : targetStatus;
    final res = await runCourseBenchWrite(
      context,
      widget.service,
      () async {
        await widget.service.likeReply(replyId: reply.id, status: nextStatus);
        return true;
      },
      errorPrefix: '操作失败',
    );
    if (res == true && mounted) {
      await _load();
    }
  }

  Future<void> _editReply(CourseBenchReply reply) async {
    final updated = await showAdaptiveTextInputDialog(
      context: context,
      title: '编辑回复',
      initialValue: reply.content,
      fieldLabel: '回复内容',
      confirmLabel: '保存',
      trimResult: true,
    );
    if (updated == null || updated.isEmpty || !mounted) return;
    final ok = await runCourseBenchWrite(
      context,
      widget.service,
      () async {
        await widget.service.updateReply(replyId: reply.id, content: updated);
        return true;
      },
      errorPrefix: '更新回复失败',
    );
    if (ok == true && mounted) {
      await _load();
    }
  }

  Future<void> _deleteReply(CourseBenchReply reply) async {
    final confirmed = await showAdaptiveAlertDialog<bool>(
      context: context,
      title: '删除回复',
      message: '确认删除这条回复？此操作不可撤销。',
      actions: const [
        AdaptiveAlertAction<bool>(label: '取消', value: false, isCancel: true),
        AdaptiveAlertAction<bool>(
          label: '删除',
          value: true,
          isDestructive: true,
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    final ok = await runCourseBenchWrite(
      context,
      widget.service,
      () async {
        await widget.service.deleteReply(reply.id);
        return true;
      },
      errorPrefix: '删除失败',
    );
    if (ok == true && mounted) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final replies = _response?.replies ?? const <CourseBenchReply>[];
    final viewerId = widget.service.myUserId;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.outerPadding.left,
        widget.outerPadding.top,
        widget.outerPadding.right,
        widget.outerPadding.bottom,
      ),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '回复讨论${_response != null ? ' (${_response!.totalCount})' : ''}',
                    style: TpTypography.cardTitle(colors).copyWith(fontSize: 17),
                  ),
                ),
                AdaptiveSegmentedControl(
                  value: _sort == 'hottest' ? 1 : 0,
                  segments: const ['最新', '最热'],
                  shrinkWrap: true,
                  height: 32,
                  onChanged: (idx) {
                    final nextSort = idx == 1 ? 'hottest' : 'latest';
                    if (nextSort != _sort) {
                      setState(() => _sort = nextSort);
                      unawaited(_load());
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: TpTokens.space2),
            Row(
              children: [
                Text(
                  _showAll
                      ? '已展示全部回复'
                      : '仅高赞回复 (${_response?.filteredCount ?? 0}/${_response?.totalCount ?? 0})',
                  style: TpTypography.itemMeta(colors),
                ),
                const Spacer(),
                Text('显示全部', style: TpTypography.itemMeta(colors)),
                const SizedBox(width: TpTokens.space2),
                AdaptiveSwitch(
                  value: _showAll,
                  semanticLabel: '显示全部回复',
                  onChanged: (val) {
                    setState(() => _showAll = val);
                    unawaited(_load());
                  },
                ),
              ],
            ),
            const SizedBox(height: TpTokens.space2),
            Expanded(
              child: _loading && _response == null
                  ? TpSkeletonScope(
                      child: ListView.separated(
                        controller: widget.scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        itemCount: 4,
                        separatorBuilder: (_, __) =>
                            const SizedBox(height: TpTokens.space2),
                        itemBuilder: (_, index) =>
                            _ReplyRowSkeleton(index: index),
                      ),
                    )
                  : _error != null && _response == null
                      ? ListView(
                          controller: widget.scrollController,
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            const SizedBox(height: TpTokens.space4),
                            TpStateCard.error(
                              title: '加载回复失败',
                              message: _error,
                              compact: true,
                              onPrimaryAction: () => unawaited(_load()),
                            ),
                          ],
                        )
                      : replies.isEmpty
                          ? ListView(
                              controller: widget.scrollController,
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: const [
                                SizedBox(height: TpTokens.space4),
                                TpStateCard.empty(
                                  title: '暂无回复',
                                  message: '欢迎发表第一条讨论回复',
                                  compact: true,
                                ),
                              ],
                            )
                          : ListView.separated(
                              controller: widget.scrollController,
                              physics: const AlwaysScrollableScrollPhysics(),
                              itemCount: replies.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: TpTokens.space2),
                              itemBuilder: (context, index) => _buildReplyItem(
                                context,
                                replies[index],
                                viewerId,
                              ),
                            ),
            ),
            const TpDivider(height: TpTokens.space4),
            if (_replyingTo != null)
              Padding(
                padding: const EdgeInsets.only(bottom: TpTokens.space2),
                child: Row(
                  children: [
                    Icon(TpIcons.reply, size: TpTokens.iconXs, color: colors.brandInk),
                    const SizedBox(width: TpTokens.space1),
                    Expanded(
                      child: Text(
                        '回复 ${_replyingTo!.isAnonymous ? '匿名同学' : (_replyingTo!.user?.displayName ?? '匿名同学')}: ${_replyingTo!.content}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TpTypography.itemMeta(colors).copyWith(color: colors.brandInk),
                      ),
                    ),
                    TpIconButton(
                      size: 32,
                      iconSize: TpTokens.iconS,
                      icon: TpIcons.close,
                      color: colors.textMuted,
                      onPressed: () => setState(() => _replyingTo = null),
                    ),
                  ],
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: TpTextField(
                    controller: _composerCtrl,
                    minLines: 1,
                    maxLines: 3,
                    enabled: !_submitting,
                    hintText: _replyingTo == null ? '写下你的回复…' : '输入回复内容…',
                    showClearButton: false,
                  ),
                ),
                const SizedBox(width: TpTokens.space2),
                AdaptiveButton(
                  onPressed: _submitting ? null : () => unawaited(_submitReply()),
                  icon: TpIcons.send,
                  sfSymbol: 'paperplane.fill',
                  loading: _submitting,
                  width: 44,
                  height: 40,
                  accessibilityLabel: '发送回复',
                ),
              ],
            ),
            const SizedBox(height: TpTokens.space1),
            Row(
              children: [
                Text('匿名发表', style: TpTypography.itemMeta(colors)),
                const SizedBox(width: TpTokens.space2),
                AdaptiveSwitch(
                  value: _isAnonymous,
                  semanticLabel: '匿名发表回复',
                  onChanged: (v) => setState(() => _isAnonymous = v),
                ),
              ],
            ),
          ],
        ),
      );
  }

  Widget _buildReplyItem(
    BuildContext context,
    CourseBenchReply reply,
    int? viewerId,
  ) {
    final colors = context.tpColors;
    final isOwn = reply.isOwnedBy(viewerId);
    final author = reply.isAnonymous
        ? (isOwn ? '我（匿名）' : '匿名同学')
        : (reply.user?.displayName ?? '匿名同学');
    final timeStr = reply.updateTime > 0
        ? _dateFormat.format(DateTime.fromMillisecondsSinceEpoch(reply.updateTime * 1000))
        : '';
    final chain = _loadedChains[reply.id];
    final loadingChain = _loadingChainIds.contains(reply.id);

    return TpCard(
      padding: const EdgeInsets.all(TpTokens.space3),
      color: colors.surfaceSubtle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(author, style: TpTypography.itemTitle(colors).copyWith(fontSize: 13)),
              if (reply.replyTo != null) ...[
                const SizedBox(width: TpTokens.space1),
                Text(
                  '回复 ${reply.replyTo!.user?.displayName ?? '匿名同学'}',
                  style: TpTypography.itemMeta(colors).copyWith(color: colors.brandInk),
                ),
              ],
              const Spacer(),
              if (timeStr.isNotEmpty)
                Text(timeStr, style: TpTypography.itemMeta(colors).copyWith(fontSize: 11)),
            ],
          ),
          const SizedBox(height: TpTokens.space1),
          Text(
            reply.content,
            style: TpTypography.itemTitle(colors).copyWith(fontWeight: FontWeight.w400),
          ),
          const SizedBox(height: TpTokens.space2),
          Wrap(
            spacing: TpTokens.space2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TpButton(
                label: '${reply.like}',
                icon: TpIcons.thumbsUp,
                variant: TpButtonVariant.text,
                size: TpButtonSize.small,
                foregroundColor:
                    reply.likeStatus == 1 ? colors.brandInk : colors.textMuted,
                onPressed: () => unawaited(_toggleReplyLike(reply, 1)),
              ),
              TpButton(
                label: '${reply.dislike}',
                icon: TpIcons.thumbsDown,
                variant: TpButtonVariant.text,
                size: TpButtonSize.small,
                foregroundColor:
                    reply.likeStatus == 2 ? colors.dangerRed : colors.textMuted,
                onPressed: () => unawaited(_toggleReplyLike(reply, 2)),
              ),
              TpButton(
                label: '回复',
                icon: TpIcons.reply,
                variant: TpButtonVariant.text,
                size: TpButtonSize.small,
                foregroundColor: colors.textSecondary,
                onPressed: () => setState(() => _replyingTo = reply),
              ),
              if (reply.hasSubReplies || reply.parentReplyId != null)
                TpButton(
                  label: chain != null ? '收起上下文' : '查看回复链',
                  variant: TpButtonVariant.text,
                  size: TpButtonSize.small,
                  onPressed: loadingChain ? null : () => unawaited(_toggleChain(reply)),
                ),
              if (isOwn) ...[
                TpButton(
                  label: '编辑',
                  variant: TpButtonVariant.text,
                  size: TpButtonSize.small,
                  onPressed: () => unawaited(_editReply(reply)),
                ),
                TpButton(
                  label: '删除',
                  variant: TpButtonVariant.text,
                  size: TpButtonSize.small,
                  foregroundColor: colors.dangerRed,
                  onPressed: () => unawaited(_deleteReply(reply)),
                ),
              ],
            ],
          ),
          if (loadingChain)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: TpTokens.space1),
              child: AdaptiveActivityIndicator(size: 16),
            ),
          if (chain != null) ...[
            const TpDivider(height: TpTokens.space2),
            if (chain.ancestors.isNotEmpty) ...[
              Text('上文：', style: TpTypography.cardMeta(colors)),
              for (final anc in chain.ancestors)
                Padding(
                  padding: const EdgeInsets.only(left: TpTokens.space2, top: 2),
                  child: Text(
                    '${anc.isAnonymous ? '匿名同学' : (anc.user?.displayName ?? '匿名同学')}: ${anc.content}',
                    style: TpTypography.itemMeta(colors),
                  ),
                ),
            ],
            if (chain.descendants.isNotEmpty) ...[
              const SizedBox(height: TpTokens.space1),
              Text('后续回复：', style: TpTypography.cardMeta(colors)),
              for (final node in chain.descendants) ...[
                Padding(
                  padding: const EdgeInsets.only(left: TpTokens.space2, top: 2),
                  child: Text(
                    '${node.reply.isAnonymous ? '匿名同学' : (node.reply.user?.displayName ?? '匿名同学')}: ${node.reply.content}',
                    style: TpTypography.itemMeta(colors),
                  ),
                ),
                for (final gc in node.children)
                  Padding(
                    padding: const EdgeInsets.only(left: TpTokens.space4, top: 2),
                    child: Text(
                      '↳ ${gc.reply.isAnonymous ? '匿名同学' : (gc.reply.user?.displayName ?? '匿名同学')}: ${gc.reply.content}',
                      style: TpTypography.itemMeta(colors),
                    ),
                  ),
              ],
            ],
          ],
        ],
      ),
    );
  }
}

class _ReplyRowSkeleton extends StatelessWidget {
  const _ReplyRowSkeleton({required this.index});

  final int index;

  static const List<double> _authorWidths = [64, 80, 56, 72];
  static const List<int> _bodyLines = [2, 1, 2, 1];
  static const List<double> _lastLineFactors = [0.68, 0.84, 0.56, 0.72];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final authorWidth = _authorWidths[index % _authorWidths.length];
    final bodyLines = _bodyLines[index % _bodyLines.length];
    final lastLineFactor = _lastLineFactors[index % _lastLineFactors.length];

    return TpCard(
      padding: const EdgeInsets.all(TpTokens.space3),
      color: colors.surfaceSubtle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TpSkeletonText(
                style: TpTypography.itemTitle(colors).copyWith(fontSize: 13),
                width: authorWidth,
              ),
              const Spacer(),
              TpSkeletonText(
                style: TpTypography.itemMeta(colors).copyWith(fontSize: 11),
                width: 68,
                alignment: Alignment.centerRight,
              ),
            ],
          ),
          const SizedBox(height: TpTokens.space1),
          TpSkeletonText(
            style: TpTypography.itemTitle(colors).copyWith(fontWeight: FontWeight.w400),
            lines: bodyLines,
            widthFactor: bodyLines == 1 ? lastLineFactor : 1.0,
            lastLineWidthFactor: lastLineFactor,
          ),
          const SizedBox(height: TpTokens.space2),
          const Row(
            children: [
              TpSkeleton.pill(width: 44, height: 26),
              SizedBox(width: TpTokens.space2),
              TpSkeleton.pill(width: 44, height: 26),
              SizedBox(width: TpTokens.space2),
              TpSkeleton.pill(width: 52, height: 26),
            ],
          ),
        ],
      ),
    );
  }
}
