import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../components/components.dart';
import '../models/assignment.dart';
import '../models/elearning_models.dart';
import '../models/feature.dart';
import '../services/campus/campus_errors.dart';
import '../services/campus/campus_file_share.dart';
import '../services/campus/campus_session.dart';
import '../services/elearning_service.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_segmented_control.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import 'elearning_hub_page.dart';
import 'generic_webview_page.dart';

Future<void> _web(BuildContext context, String title, Uri uri) =>
    pushAdaptivePage<void>(
      context,
      builder: (_) => GenericWebViewPage(
        title: title,
        url: uri.toString(),
        cookieType: CookieType.elearning,
        allowExternalBrowser: true,
      ),
    );

bool _isBlackboardHttp400(Object? error) =>
    error is CampusRequestException &&
    (error.statusCode == 400 ||
        (error.kind == CampusErrorKind.rejected &&
            error.message.contains('HTTP 400')));

Widget _buildUnsupportedFileCard(
  BuildContext context, {
  required String title,
  required Uri url,
}) =>
    TpStateCard.error(
      title: '不支持显示该文件（校园服务返回 400）',
      primaryActionLabel: '在浏览器中打开',
      primaryActionIcon: TpIcons.externalLink,
      primaryActionSfSymbol: 'safari',
      compact: true,
      onPrimaryAction: () => unawaited(_web(context, title, url)),
    );

class ElearningCourseDetailPage extends StatelessWidget {
  const ElearningCourseDetailPage({
    super.key,
    required this.course,
    required this.owner,
  });

  final BlackboardCourse course;
  final CampusIdentity owner;

  @override
  Widget build(BuildContext context) {
    return BlackboardSessionView(
      owner: owner,
      builder: (context, s) => _CourseDetailScaffold(
        course: course,
        service: s,
      ),
    );
  }
}

class _CourseDetailScaffold extends StatefulWidget {
  const _CourseDetailScaffold({
    required this.course,
    required this.service,
  });

  final BlackboardCourse course;
  final ElearningService service;

  @override
  State<_CourseDetailScaffold> createState() => _CourseDetailScaffoldState();
}

class _CourseDetailScaffoldState extends State<_CourseDetailScaffold>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this)
    ..addListener(_onTabChanged);
  int _tabIndex = 0;

  void _onTabChanged() {
    if (!mounted || _tabIndex == _tabs.index) return;
    setState(() => _tabIndex = _tabs.index);
  }

  @override
  void dispose() {
    _tabs
      ..removeListener(_onTabChanged)
      ..dispose();
    super.dispose();
  }

  void _openWeb() {
    unawaited(
      _web(
        context,
        widget.course.name,
        widget.service.courseUrl(widget.course.id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final course = widget.course;
    final s = widget.service;
    return AdaptiveNavigationScaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar:
          AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      insetBodyTop: true,
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: course.name,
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
              id: 'web',
              sfSymbol: 'safari',
              accessibilityLabel: '打开 Blackboard 网页',
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            } else if (id == 'web') {
              _openWeb();
            }
          },
        ),
        material: () => BlurredAppBar(
          title: Text(course.name),
          actions: [
            TpIconButton(
              icon: TpIcons.externalLink,
              tooltip: '打开 Blackboard 网页',
              onPressed: _openWeb,
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              TpTokens.pageHorizontalPadding,
              TpTokens.space3,
              TpTokens.pageHorizontalPadding,
              TpTokens.space2,
            ),
            child: TpPageBody(
              maxWidth: 880,
              child: AdaptiveSegmentedControl(
                value: _tabIndex,
                segments: const ['课件', '成绩', '公告与小组'],
                onChanged: _tabs.animateTo,
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _Contents(
                  service: s,
                  course: course.id,
                  browserFallbackTitle: course.name,
                  browserFallbackUrl: s.courseUrl(course.id),
                ),
                _Grades(service: s, course: course.id),
                _News(service: s, course: course.id),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Grades extends StatefulWidget {
  const _Grades({required this.service, required this.course});
  final ElearningService service;
  final String course;

  @override
  State<_Grades> createState() => _GradesState();
}

class _GradesState extends State<_Grades> {
  bool receipts = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            TpTokens.pageHorizontalPadding,
            TpTokens.space1,
            TpTokens.pageHorizontalPadding,
            TpTokens.space2,
          ),
          child: TpPageBody(
            maxWidth: 880,
            child: AdaptiveSegmentedControl(
              value: receipts ? 1 : 0,
              segments: const ['成绩明细', '提交确认'],
              onChanged: (idx) => setState(() => receipts = idx == 1),
            ),
          ),
        ),
        Expanded(
          child: receipts
              ? BlackboardList<BlackboardReceiptPage>(
                  load: () async {
                    final page = await s.submissionReceipts(widget.course);
                    return page.total == 0 ? [] : [page];
                  },
                  empty: '本课程暂无提交确认',
                  skeleton: const _SubmissionReceiptsSkeleton(),
                  buildRows: (context, pages) {
                    final page = pages.single;
                    return [
                      for (final receipt in page.receipts)
                        Padding(
                          padding: const EdgeInsets.only(bottom: TpTokens.space2),
                          child: TpCard(
                            child: TpExpansionTile(
                              title: receipt.assignment,
                              subtitle: receipt.date,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: TpTokens.cardPaddingHorizontal,
                                    vertical: TpTokens.space3,
                                  ),
                                  child: Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '确认编号',
                                          style: TpTypography.itemMeta(
                                            context.tpColors,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        SelectableText(
                                          receipt.number,
                                          style: TpTypography.itemTitle(
                                            context.tpColors,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (receipt.submission.isNotEmpty ||
                                    receipt.size.isNotEmpty)
                                  TpCell(
                                    title: '提交',
                                    subtitle: [
                                      if (receipt.submission.isNotEmpty)
                                        receipt.submission,
                                      if (receipt.size.isNotEmpty)
                                        receipt.size,
                                    ].join(' · '),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      if (page.receipts.length < page.total)
                        TpCard(
                          child: TpCell(
                            title:
                                '已显示 ${page.receipts.length} 条，共 ${page.total} 条',
                            subtitle: '前往 Blackboard 查看完整列表',
                            trailing: Icon(
                              TpIcons.externalLink,
                              size: TpTokens.iconS,
                              color: context.tpColors.textMuted,
                            ),
                            onTap: () =>
                                _web(context, '我的成绩', s.myGradesUrl(widget.course)),
                          ),
                        ),
                    ];
                  },
                )
              : BlackboardList<BlackboardGrade>(
                  load: () => s.grades(widget.course),
                  empty: '暂无成绩',
                  skeleton: const _CourseGradesSkeleton(),
                  buildRows: (context, items) => [
                    TpCard(
                      child: Column(
                        children: [
                          for (var i = 0; i < items.length; i++)
                            TpCell(
                              title: items[i].title,
                              subtitle: [
                                if (items[i].score.isEmpty)
                                  '暂无分数'
                                else
                                  items[i].score,
                                if (items[i].possible.isNotEmpty)
                                  '满分 ${items[i].possible}',
                                if (items[i].status.isNotEmpty) items[i].status,
                              ].join(' · '),
                              showDivider: i < items.length - 1,
                              trailing: items[i].attemptUrl == null
                                  ? null
                                  : Icon(
                                      TpIcons.externalLink,
                                      size: TpTokens.iconS,
                                      color: context.tpColors.textMuted,
                                    ),
                              onTap: items[i].attemptUrl == null
                                  ? null
                                  : () => _web(
                                        context,
                                        '成绩尝试明细',
                                        items[i].attemptUrl!,
                                      ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _News extends StatefulWidget {
  const _News({required this.service, required this.course});
  final ElearningService service;
  final String course;

  @override
  State<_News> createState() => _NewsState();
}

class _NewsState extends State<_News> {
  bool groups = false;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              TpTokens.pageHorizontalPadding,
              TpTokens.space1,
              TpTokens.pageHorizontalPadding,
              TpTokens.space2,
            ),
            child: TpPageBody(
              maxWidth: 880,
              child: AdaptiveSegmentedControl(
                value: groups ? 1 : 0,
                segments: const ['课程公告', '课程小组'],
                onChanged: (idx) => setState(() => groups = idx == 1),
              ),
            ),
          ),
          Expanded(
            child: groups
                ? BlackboardList<BlackboardGroup>(
                    load: () => widget.service.groups(widget.course),
                    empty: '暂无小组',
                    skeleton: const _CourseGroupsSkeleton(),
                    buildRows: (c, rows) => [
                      TpCard(
                        child: Column(
                          children: [
                            for (var i = 0; i < rows.length; i++)
                              TpCell(
                                title: rows[i].name,
                                subtitle: rows[i].description.isEmpty
                                    ? null
                                    : rows[i].description,
                                subtitleMaxLines: null,
                                showDivider: i < rows.length - 1,
                              ),
                          ],
                        ),
                      ),
                    ],
                  )
                : BlackboardList<BlackboardAnnouncement>(
                    load: () => widget.service.announcements(widget.course),
                    empty: '暂无课程公告',
                    skeleton: const BlackboardAnnouncementSkeleton(),
                    buildRows: announcementRows,
                  ),
          ),
        ],
      );
}

class _Contents extends StatefulWidget {
  const _Contents({
    required this.service,
    required this.course,
    this.parent,
    this.header = const [],
    this.browserFallbackTitle,
    this.browserFallbackUrl,
  });

  final ElearningService service;
  final String course;
  final String? parent;
  final List<Widget> header;
  final String? browserFallbackTitle;
  final Uri? browserFallbackUrl;

  @override
  State<_Contents> createState() => _ContentsState();
}

class _ContentsState extends State<_Contents> {
  int _folderRefreshTick = 0;

  @override
  Widget build(BuildContext context) => BlackboardList<BlackboardContent>(
        load: () => widget.service.contents(widget.course, widget.parent),
        refresh: () async {
          if (mounted) setState(() => _folderRefreshTick++);
          return widget.service.contents(widget.course, widget.parent);
        },
        empty: '此目录暂无内容',
        skeleton: const _ContentTreeSkeleton(),
        errorBuilder: widget.browserFallbackUrl == null
            ? null
            : (context, error, _) => _isBlackboardHttp400(error)
                ? _buildUnsupportedFileCard(
                    context,
                    title: widget.browserFallbackTitle ?? 'Blackboard',
                    url: widget.browserFallbackUrl!,
                  )
                : null,
        header: [
          for (final w in widget.header)
            w is _ContentAttachmentsSection
                ? _ContentAttachmentsSection(
                    key: ValueKey('${widget.parent}:$_folderRefreshTick'),
                    service: w.service,
                    course: w.course,
                    content: w.content,
                    browserFallbackTitle: w.browserFallbackTitle,
                    browserFallbackUrl: w.browserFallbackUrl,
                  )
                : w,
        ],
        buildRows: (context, items) => [
          TpCard(
            child: Column(
              children: [
                for (var i = 0; i < items.length; i++)
                  TpCell(
                    icon: items[i].folder ? TpIcons.folder : TpIcons.document,
                    iconColor: context.tpColors.brandInk,
                    title: items[i].title,
                    showChevron: true,
                    showDivider: i < items.length - 1,
                    onTap: () async {
                      final owner = widget.service.client.session.identity();
                      await pushAdaptivePage<void>(
                        context,
                        builder: (_) => BlackboardSessionView(
                          owner: owner,
                          builder: (context, s) => _ContentNodePage(
                            service: s,
                            course: widget.course,
                            node: items[i],
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      );
}

class _ContentNodePage extends StatelessWidget {
  const _ContentNodePage({
    required this.service,
    required this.course,
    required this.node,
  });

  final ElearningService service;
  final String course;
  final BlackboardContent node;

  List<Widget> _headerWidgets(BuildContext context) => [
        if (node.body.isNotEmpty) ...[
          TpCard(
            padding: const EdgeInsets.all(TpTokens.space4),
            child: SelectableText(node.body),
          ),
          const SizedBox(height: TpTokens.space3),
        ],
        if (node.assignment) ...[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TpButton(
              variant: TpButtonVariant.secondary,
              icon: TpIcons.externalLink,
              onPressed: () => _web(
                context,
                '作业详情与提交记录',
                service.assignmentUrl(course, node.id),
              ),
              label: '作业详情与提交记录',
            ),
          ),
          const SizedBox(height: TpTokens.space3),
        ],
      ];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return AdaptiveNavigationScaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar:
          AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      insetBodyTop: true,
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: node.title,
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
        material: () => BlurredAppBar(title: Text(node.title)),
      ),
      body: node.folder
          ? _Contents(
              service: service,
              course: course,
              parent: node.id,
              browserFallbackTitle: node.title,
              browserFallbackUrl: service.contentWebUrl(course, node),
              header: [
                ..._headerWidgets(context),
                _ContentAttachmentsSection(
                  service: service,
                  course: course,
                  content: node.id,
                  browserFallbackTitle: node.title,
                  browserFallbackUrl: service.contentWebUrl(course, node),
                ),
              ],
            )
          : BlackboardList<BlackboardAttachment>(
              load: () => service.attachments(course, node.id),
              empty: '暂无附件',
              skeleton: const _AttachmentListSkeleton(),
              errorBuilder: (context, error, _) => _isBlackboardHttp400(error)
                  ? _buildUnsupportedFileCard(
                      context,
                      title: node.title,
                      url: service.contentWebUrl(course, node),
                    )
                  : null,
              header: _headerWidgets(context),
              buildRows: (context, files) => [
                TpCard(
                  child: Column(
                    children: [
                      for (final file in files)
                        _AttachmentTile(
                          service: service,
                          course: course,
                          content: node.id,
                          file: file,
                        ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class BlackboardAssignmentContent extends StatefulWidget {
  const BlackboardAssignmentContent({
    super.key,
    required this.service,
    required this.reference,
  });

  final ElearningService service;
  final BlackboardContentReference reference;

  @override
  State<BlackboardAssignmentContent> createState() => _BlackboardAssignmentContentState();
}

class _BlackboardAssignmentContentState extends State<BlackboardAssignmentContent> {
  late Future<BlackboardContent> _body = widget.service.content(widget.reference);

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FutureBuilder<BlackboardContent>(
            future: _body,
            builder: (context, snapshot) {
              final loading = snapshot.connectionState != ConnectionState.done &&
                  !snapshot.hasData &&
                  !snapshot.hasError;
              final Widget resolved;
              if (snapshot.hasError) {
                final error = snapshot.error;
                if (_isBlackboardHttp400(error)) {
                  resolved = _buildUnsupportedFileCard(
                    context,
                    title: '作业详情',
                    url: widget.service.assignmentUrl(
                      widget.reference.courseId,
                      widget.reference.contentId,
                    ),
                  );
                } else {
                  resolved = TpStateCard.error(
                    title: error is CampusRequestException
                        ? error.message
                        : '作业正文读取失败',
                    compact: true,
                    onPrimaryAction: () {
                      setState(
                        () => _body = widget.service.content(widget.reference),
                      );
                    },
                  );
                }
              } else {
                final body = snapshot.data?.body;
                if (body == null || body.isEmpty) {
                  resolved = const SizedBox.shrink();
                } else {
                  resolved = TpCard(
                    padding: const EdgeInsets.all(TpTokens.space4),
                    child: SelectableText(body),
                  );
                }
              }
              return TpSkeletonTransition(
                loading: loading,
                semanticLabel: '正在加载作业正文',
                skeleton: const _AssignmentBodySkeleton(),
                child: resolved,
              );
            },
          ),
          const SizedBox(height: TpTokens.space3),
          _ContentAttachmentsSection(
            service: widget.service,
            course: widget.reference.courseId,
            content: widget.reference.contentId,
            browserFallbackTitle: '作业详情',
            browserFallbackUrl: widget.service.assignmentUrl(
              widget.reference.courseId,
              widget.reference.contentId,
            ),
          ),
        ],
      );
}

class _ContentAttachmentsSection extends StatefulWidget {
  const _ContentAttachmentsSection({
    super.key,
    required this.service,
    required this.course,
    required this.content,
    this.browserFallbackTitle,
    this.browserFallbackUrl,
  });

  final ElearningService service;
  final String course;
  final String content;
  final String? browserFallbackTitle;
  final Uri? browserFallbackUrl;

  @override
  State<_ContentAttachmentsSection> createState() =>
      _ContentAttachmentsSectionState();
}

class _ContentAttachmentsSectionState extends State<_ContentAttachmentsSection> {
  late Future<List<BlackboardAttachment>> _files =
      widget.service.attachments(widget.course, widget.content);

  void _retry() {
    setState(() {
      _files = widget.service.attachments(widget.course, widget.content);
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<BlackboardAttachment>>(
        future: _files,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            if (_isBlackboardHttp400(snapshot.error) &&
                widget.browserFallbackUrl != null) {
              return Padding(
                padding: const EdgeInsets.only(bottom: TpTokens.space3),
                child: _buildUnsupportedFileCard(
                  context,
                  title: widget.browserFallbackTitle ?? 'Blackboard',
                  url: widget.browserFallbackUrl!,
                ),
              );
            }
            final msg = snapshot.error is CampusRequestException
                ? (snapshot.error! as CampusRequestException).message
                : '附件列表加载失败';
            return Padding(
              padding: const EdgeInsets.only(bottom: TpTokens.space3),
              child: TpStateCard.error(
                title: msg,
                compact: true,
                onPrimaryAction: _retry,
              ),
            );
          }
          final files = snapshot.data ?? const <BlackboardAttachment>[];
          if (files.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: TpTokens.space3),
            child: TpCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final file in files)
                    _AttachmentTile(
                      service: widget.service,
                      course: widget.course,
                      content: widget.content,
                      file: file,
                    ),
                ],
              ),
            ),
          );
        },
      );
}

class _AttachmentTile extends StatefulWidget {
  const _AttachmentTile({
    required this.service,
    required this.course,
    required this.content,
    required this.file,
  });

  final ElearningService service;
  final String course, content;
  final BlackboardAttachment file;

  @override
  State<_AttachmentTile> createState() => _AttachmentTileState();
}

class _AttachmentTileState extends State<_AttachmentTile> {
  bool busy = false;

  bool get _canShare =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  Future<void> open({bool share = false}) async {
    if (busy) return;
    final owner = widget.service.client.session.identity();
    setState(() => busy = true);
    try {
      final bytes = await widget.service
          .downloadBytes(widget.course, widget.content, widget.file);
      if (!mounted || owner != widget.service.client.session.identity()) return;
      final result = await CampusFileShare.openOrShare(
        scope: 'blackboard',
        filename: widget.file.name,
        bytes: bytes,
        preferShare: share,
      );
      if (mounted && !result.succeeded && result.path != null) {
        showAdaptiveFeedback(
          context: context,
          message: '附件已下载至 ${result.path}',
          style: AdaptiveFeedbackStyle.info,
        );
      }
    } catch (_) {
      if (mounted) {
        showAdaptiveFeedback(
          context: context,
          message: '附件操作失败，请重试或使用 Blackboard 网页',
          style: AdaptiveFeedbackStyle.error,
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => TpCell(
        title: widget.file.name,
        subtitle: '下载并打开',
        onTap: busy ? null : () => open(),
        leading: busy
            ? const TpCircularProgress(size: 18, strokeWidth: 2)
            : null,
        icon: busy ? null : TpIcons.download,
        trailing: _canShare
            ? TpIconButton(
                tooltip: '分享附件',
                size: 36,
                iconSize: TpTokens.iconS + 2,
                icon: TpIcons.share,
                onPressed: busy ? null : () => open(share: true),
              )
            : null,
      );
}

class _ContentTreeSkeleton extends StatelessWidget {
  const _ContentTreeSkeleton();

  static const _titleFactors = <double>[0.58, 0.46, 0.66, 0.52, 0.60];

  @override
  Widget build(BuildContext context) {
    return TpSkeletonScope(
      child: TpCard(
        child: Column(
          children: [
            for (var i = 0; i < _titleFactors.length; i++)
              TpCellSkeleton(
                hasLeading: true,
                hasSubtitle: false,
                showChevron: true,
                showDivider: i < _titleFactors.length - 1,
                titleWidthFactor: _titleFactors[i],
              ),
          ],
        ),
      ),
    );
  }
}

class _CourseGradesSkeleton extends StatelessWidget {
  const _CourseGradesSkeleton();

  static const _titleFactors = <double>[0.56, 0.44, 0.66, 0.50];
  static const _subtitleFactors = <double>[0.48, 0.42, 0.56, 0.46];

  @override
  Widget build(BuildContext context) {
    return TpSkeletonScope(
      child: TpCard(
        child: Column(
          children: [
            for (var i = 0; i < _titleFactors.length; i++)
              TpCellSkeleton(
                hasLeading: false,
                hasSubtitle: true,
                showDivider: i < _titleFactors.length - 1,
                titleWidthFactor: _titleFactors[i],
                subtitleWidthFactor: _subtitleFactors[i],
              ),
          ],
        ),
      ),
    );
  }
}

class _SubmissionReceiptsSkeleton extends StatelessWidget {
  const _SubmissionReceiptsSkeleton();

  static const _titleFactors = <double>[0.62, 0.50, 0.58];
  static const _dateFactors = <double>[0.38, 0.34, 0.40];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return TpSkeletonScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < _titleFactors.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: TpTokens.space2),
              child: TpCard(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: TpTokens.space4,
                    vertical: TpTokens.space3,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TpSkeletonText(
                              style: TpTypography.itemTitle(colors),
                              widthFactor: _titleFactors[i],
                            ),
                            TpSkeletonText(
                              style: TpTypography.itemMeta(colors),
                              widthFactor: _dateFactors[i],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: TpTokens.space2),
                      const TpSkeleton(
                        width: TpTokens.iconM,
                        height: TpTokens.iconM,
                        borderRadius: TpTokens.radiusXs,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CourseGroupsSkeleton extends StatelessWidget {
  const _CourseGroupsSkeleton();

  static const _titleFactors = <double>[0.48, 0.58, 0.44];
  static const _descFactors = <double>[0.72, 0.64, 0.78];

  @override
  Widget build(BuildContext context) {
    return TpSkeletonScope(
      child: TpCard(
        child: Column(
          children: [
            for (var i = 0; i < _titleFactors.length; i++)
              TpCellSkeleton(
                hasLeading: false,
                hasSubtitle: true,
                showDivider: i < _titleFactors.length - 1,
                titleWidthFactor: _titleFactors[i],
                subtitleWidthFactor: _descFactors[i],
              ),
          ],
        ),
      ),
    );
  }
}

class _AttachmentListSkeleton extends StatelessWidget {
  const _AttachmentListSkeleton();

  static const _titleFactors = <double>[0.62, 0.48];

  @override
  Widget build(BuildContext context) {
    return TpSkeletonScope(
      child: TpCard(
        child: Column(
          children: [
            for (var i = 0; i < _titleFactors.length; i++)
              TpCellSkeleton(
                hasLeading: true,
                hasSubtitle: true,
                titleWidthFactor: _titleFactors[i],
                subtitleWidthFactor: 0.28,
              ),
          ],
        ),
      ),
    );
  }
}

class _AssignmentBodySkeleton extends StatelessWidget {
  const _AssignmentBodySkeleton();

  @override
  Widget build(BuildContext context) {
    return TpSkeletonScope(
      child: TpCard(
        padding: const EdgeInsets.all(TpTokens.space4),
        child: TpSkeletonText(
          style: Theme.of(context).textTheme.bodyMedium,
          lines: 4,
          lastLineWidthFactor: 0.65,
        ),
      ),
    );
  }
}
