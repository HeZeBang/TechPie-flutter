part of 'home_page.dart';

extension _HomeCourseAndDeadlinePreviews on _HomePageState {
  Widget _buildTodayClasses(
    TpColors colors,
    bool isLoggedIn,
    HomeWidgetSize size,
  ) {
    const id = HomeWidgetId.todayCourses;
    final refresh = _homeRefresh.statusOf(id);
    final currentAccount = _coursePreviewRevision == _schedule.campusAccountRevision;
    final todayCourses = currentAccount ? _todayCourses : const <Course>[];
    final courseByStatus = [
      for (var i = 0; i < todayCourses.length; i++)
        (index: i, course: todayCourses[i], status: _courseStatus(todayCourses[i])),
    ];
    final remaining = courseByStatus.where(
      (item) => item.status != _CourseStatus.past,
    );
    final nextDay = currentAccount && remaining.isEmpty ? _nextCourseDay : null;
    final hasPreview = nextDay != null || todayCourses.isNotEmpty;
    final loading = _schedule.loading || refresh == HomeRefreshStatus.loading;
    final failed = !loading && (refresh == HomeRefreshStatus.failed || _schedule.error != null);
    final String? summary;
    Widget content;
    if (!isLoggedIn) {
      summary = null;
      content = _buildCompactEmpty(
        key: const ValueKey('not-logged-in'),
        colors: colors,
        icon: TpIcons.login,
        useBrandAccent: true,
        title: '登录以查看今日课程',
        actionLabel: '登录',
        actionSfSymbol: 'person.crop.circle.badge.checkmark',
        footer: const PrivacyNotice(),
        onTap: () => unawaited(startUniAuthLogin(context)),
      );
    } else if (hasPreview) {
      summary = remaining.isEmpty
          ? (todayCourses.isEmpty ? '今日无课' : '今日已结束')
          : '还有 ${remaining.length} 节';
      final order = [
        for (final item in remaining)
          if (item.status == _CourseStatus.ongoing) item.index,
        for (final item in remaining)
          if (item.status != _CourseStatus.ongoing) item.index,
        for (final item in courseByStatus)
          if (item.status == _CourseStatus.past) item.index,
      ];
      content = _buildCourseContent(
        colors,
        date: nextDay?.date ?? _now,
        courses: nextDay?.courses ?? todayCourses,
        displayOrder:
            nextDay == null ? order : List<int>.generate(nextDay.courses.length, (index) => index),
        isToday: nextDay == null,
        size: size,
      );
    } else {
      summary = null;
      if (_tpAuth.hasIdsBinding && loading) {
        final rows = switch (size) {
          HomeWidgetSize.small => 1,
          HomeWidgetSize.medium => 3,
          HomeWidgetSize.large => 5,
        };
        const titleFactors = [0.58, 0.46, 0.64, 0.52, 0.60];
        const subtitleFactors = [0.70, 0.62, 0.74, 0.66, 0.58];
        const largeSubtitleFactors = [0.84, 0.78, 0.88, 0.80, 0.74];
        content = Padding(
          key: const ValueKey('loading-courses-skeleton'),
          padding: const EdgeInsets.only(bottom: TpTokens.space1),
          child: Semantics(
            label: '正在同步课表',
            child: ExcludeSemantics(
              child: TpEnsureSkeletonScope(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < rows; i++)
                      TpAccentRowSkeleton(
                        hasSubtitle: true,
                        hasTrailing: i == 0,
                        trailingWidth: 48,
                        showDivider: i < rows - 1,
                        titleWidthFactor: titleFactors[i % titleFactors.length],
                        subtitleWidthFactor: size == HomeWidgetSize.large
                            ? largeSubtitleFactors[i % largeSubtitleFactors.length]
                            : subtitleFactors[i % subtitleFactors.length],
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      } else {
        final (icon, title, action, onTap) = switch ((
          _tpAuth.hasIdsBinding,
          failed,
          _schedule.fullCourseTable != null ||
              refresh == HomeRefreshStatus.succeeded,
        )) {
          (false, _, _) => (
              TpIcons.linkedAccounts,
              '绑定校园账号后可同步课程',
              '绑定账号',
              _openHomeBinding,
            ),
          (true, true, _) => (TpIcons.refresh, '课表更新失败', null, null),
          (true, false, true) => (TpIcons.sun, '近期没有课程', null, null),
          _ => (TpIcons.calendar, '课表尚未同步', null, null),
        };
        content = _buildCompactEmpty(
          key: ValueKey(title),
          colors: colors,
          icon: icon,
          title: title,
          actionLabel: action,
          onTap: onTap,
        );
      }
    }

    if (isLoggedIn) {
      content = Column(
        key: content.key,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          content,
          if (failed && _tpAuth.hasIdsBinding)
            _buildCardFooter(
              colors,
              hasPreview ? '课表更新失败，重试' : '重试同步课表',
              () => _retryHomeWidget(id),
            ),
          _buildCardFooter(colors, '查看课表', _openFullSchedule),
        ],
      );
    }

    final sizeDuration = appAnimationDuration(context, TpTokens.durationSlow);
    final switcher = AnimatedSwitcher(
      key: ValueKey((_auth.session?.userId, _schedule.campusAccountRevision)),
      duration: appAnimationDuration(context, TpTokens.durationNormal),
      switchInCurve: appAnimationCurve(Curves.easeOutCubic),
      switchOutCurve: appAnimationCurve(
        Curves.easeInCubic,
        iosCurve: Curves.easeInOut,
      ),
      transitionBuilder: (child, animation) =>
          FadeTransition(opacity: animation, child: child),
      child: content,
    );

    return TpCard(
      key: const ValueKey('home.today-courses'),
      title: '今日课程',
      trailing: summary == null ? null : Text(summary),
      child: sizeDuration == Duration.zero
          ? switcher
          : AnimatedSize(
              duration: sizeDuration,
              curve: appAnimationCurve(Curves.easeOutCubic),
              alignment: Alignment.topCenter,
              child: switcher,
            ),
    );
  }

  Widget _buildCourseContent(
    TpColors colors, {
    required DateTime date,
    required List<Course> courses,
    required List<int> displayOrder,
    required bool isToday,
    required HomeWidgetSize size,
  }) {
    final limit = switch (size) {
      HomeWidgetSize.small => 1,
      HomeWidgetSize.medium => 3,
      HomeWidgetSize.large => 5,
    };
    final visible = displayOrder.take(limit).toList();
    final hasStagger =
        isToday && _staggerController != null && _itemSlides.length == courses.length;

    return Padding(
      key: ValueKey('courses-${date.year}-${date.month}-${date.day}'),
      padding: const EdgeInsets.only(bottom: TpTokens.space1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!isToday)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: TpTokens.cardPaddingHorizontal,
                vertical: TpTokens.space1,
              ),
              child: Text(
                '下一次上课 · ${date.month}月${date.day}日 星期${_HomePageState._dayLabels[date.weekday - 1]}',
                style: TpTypography.itemMeta(colors),
              ),
            ),
          for (final index in visible)
            if (hasStagger)
              AnimatedBuilder(
                animation: _staggerController!,
                builder: (context, child) => Transform.translate(
                  offset: Offset(0, _itemSlides[index].value),
                  child: Opacity(opacity: _itemFades[index].value, child: child),
                ),
                child: _buildCourseItem(
                  colors,
                  courses[index],
                  isToday: isToday,
                  showTeacher: size == HomeWidgetSize.large,
                  showDivider: index != visible.last,
                ),
              )
            else
              _buildCourseItem(
                colors,
                courses[index],
                isToday: isToday,
                showTeacher: size == HomeWidgetSize.large,
                showDivider: index != visible.last,
              ),
        ],
      ),
    );
  }

  Widget _buildCourseItem(
    TpColors colors,
    Course course, {
    required bool isToday,
    required bool showTeacher,
    required bool showDivider,
  }) {
    final status = isToday ? _courseStatus(course) : _CourseStatus.upcoming;
    final isActive = status == _CourseStatus.ongoing;
    final isSoon = status == _CourseStatus.soon;
    final isPast = status == _CourseStatus.past;

    final isExam = course.source is ExamCourseSource;
    final barColor = isExam ? colors.dangerRed : course.color.accentColor(colors.brightness);

    final teachers = course.teachers?.trim() ?? '';
    final subtitle = [
      course.timeLabel,
      if (course.location.isNotEmpty) course.location,
      if (showTeacher && teachers.isNotEmpty) teachers,
    ].join(' · ');

    final trailing = switch ((isActive, isSoon, isPast, isExam)) {
      (true, _, _, _) => const TpBadge(label: '进行中', tone: TpBadgeTone.brand),
      (_, true, _, _) => const TpBadge(label: '即将开始', tone: TpBadgeTone.success),
      (_, _, true, _) => const TpBadge(label: '已结束', tone: TpBadgeTone.muted),
      (_, _, _, true) => const TpBadge(label: '考试', tone: TpBadgeTone.danger),
      _ => null,
    };

    return TpAccentRow(
      accentColor: barColor,
      title: course.name,
      subtitle: isExam ? '考试 · $subtitle' : subtitle,
      trailing: trailing,
      boldTitle: isActive,
      showDivider: showDivider,
      onTap: () {
        unawaited(
          AdaptiveNavigationScaffold.showSheet<void>(
            context: context,
            expandable: true,
            builder: (_, padding) => CourseDetailContent(
              course: course,
              padding: padding,
            ),
          ),
        );
      },
    );
  }

  void _openFullSchedule() => appShellPendingSchedule.value = true;

  void _openAllDeadlines() => appShellPendingDeadlines.value = true;

  void _openHomeBinding() {
    unawaited(
      pushAdaptivePage<void>(
        context,
        builder: (_) => const ThirdPartyAccountsPage(),
      ),
    );
  }

  static DateTime _activeDueOf(Assignment assignment, DateTime now) {
    final lateDue = assignment.effectiveLateDue;
    if (!assignment.due.isAfter(now) && lateDue != null && lateDue.isAfter(assignment.due)) {
      return lateDue;
    }
    return assignment.due;
  }

  Widget _buildPendingAssignments(TpColors colors, HomeWidgetSize size) {
    const id = HomeWidgetId.deadlines;
    final now = _now;
    final refresh = _homeRefresh.statusOf(id);
    final pending = <Assignment>[];
    var overdueCount = 0;
    for (final assignment in _assignments.visibleAssignments) {
      if ((!_auth.isLoggedIn && assignment is! CustomDeadline) ||
          _assignments.isCompleted(assignment) ||
          assignment.isExpiredAt(now)) {
        continue;
      }
      if (assignment.canBeOverdue && _activeDueOf(assignment, now).isBefore(now)) {
        overdueCount++;
      } else {
        pending.add(assignment);
      }
    }
    pending.sort((a, b) => _activeDueOf(a, now).compareTo(_activeDueOf(b, now)));

    final limit = switch (size) {
      HomeWidgetSize.small => 1,
      HomeWidgetSize.medium => 3,
      HomeWidgetSize.large => 5,
    };
    final showCount = math.min(pending.length, limit);
    final overflow = pending.length - showCount;
    final urgentOverflow = pending.skip(showCount).where((assignment) {
      final remaining = _activeDueOf(assignment, now).difference(now);
      return DeadlineUrgency.fromRemaining(
            remaining,
            needsAttention: assignment.due.isBefore(now),
          ) ==
          DeadlineUrgency.urgent;
    }).length;
    final overflowLabel =
        urgentOverflow == 0 ? '另有 $overflow 项' : '另有 $overflow 项（$urgentOverflow 项需关注）';
    final loading = _assignments.loading || refresh == HomeRefreshStatus.loading;
    final failed = !loading &&
        (refresh == HomeRefreshStatus.failed ||
            _assignments.error != null ||
            _assignments.platformErrors.isNotEmpty);
    final hasSources = _tpAuth.boundPlatforms.isNotEmpty;
    final Widget? empty;
    if (pending.isNotEmpty || overdueCount > 0) {
      empty = null;
    } else if (_auth.isLoggedIn && hasSources && loading) {
      final rows = switch (size) {
        HomeWidgetSize.small => 1,
        HomeWidgetSize.medium => 3,
        HomeWidgetSize.large => 5,
      };
      const titleFactors = [0.64, 0.52, 0.70, 0.58, 0.62];
      const subtitleFactors = [0.48, 0.42, 0.54, 0.46, 0.50];
      const largeSubtitleFactors = [0.76, 0.68, 0.82, 0.72, 0.74];
      const trailingWidths = [56.0, 48.0, 52.0, 46.0, 54.0];
      empty = Semantics(
        key: const ValueKey('loading-deadlines-skeleton'),
        label: '正在同步待办',
        child: ExcludeSemantics(
          child: TpEnsureSkeletonScope(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < rows; i++)
                  TpProgressRowSkeleton(
                    hasSubtitle: true,
                    showDivider: i < rows - 1,
                    titleWidthFactor: titleFactors[i % titleFactors.length],
                    subtitleWidthFactor: size == HomeWidgetSize.large
                        ? largeSubtitleFactors[i % largeSubtitleFactors.length]
                        : subtitleFactors[i % subtitleFactors.length],
                    trailingWidth: trailingWidths[i % trailingWidths.length],
                  ),
              ],
            ),
          ),
        ),
      );
    } else {
      final (icon, title, action, onTap) = switch ((
        _auth.isLoggedIn,
        hasSources,
        failed,
        _storage.hasCachedAssignments || refresh == HomeRefreshStatus.succeeded,
      )) {
        (false, _, _, _) => (
            TpIcons.login,
            '登录以同步待办',
            '登录',
            () => unawaited(startUniAuthLogin(context)),
          ),
        (true, false, _, _) => (
            TpIcons.linkedAccounts,
            '绑定课程平台后可同步待办',
            '绑定账号',
            _openHomeBinding,
          ),
        (true, true, true, _) => (TpIcons.refresh, '待办更新失败', null, null),
        (true, true, false, true) => (TpIcons.checkCircle, '没有待办事项', null, null),
        _ => (TpIcons.sync, '待办尚未同步', null, null),
      };
      empty = _buildCompactEmpty(
        key: ValueKey(title),
        colors: colors,
        icon: icon,
        title: title,
        actionLabel: action,
        onTap: onTap,
      );
    }

    final content = Column(
      key: ValueKey('pending-${pending.length}-$overdueCount-${empty?.key}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (empty != null) empty,
        if (overdueCount > 0)
          _buildCardFooter(
            colors,
            '已逾期 $overdueCount 项',
            _openAllDeadlines,
            foreground: colors.dangerRed,
          ),
        for (var i = 0; i < showCount; i++)
          _buildPendingItem(
            colors,
            pending[i],
            now,
            showDivider: i < showCount - 1,
            size: size,
          ),
        if (failed && _auth.isLoggedIn && hasSources)
          _buildCardFooter(
            colors,
            empty != null
                ? '重试同步待办'
                : (_assignments.platformErrors.isNotEmpty ? '部分待办更新失败，重试' : '待办更新失败，重试'),
            () => _retryHomeWidget(id),
          ),
        _buildCardFooter(
          colors,
          overflow > 0 ? '查看全部 · $overflowLabel' : '查看全部',
          _openAllDeadlines,
        ),
      ],
    );

    final sizeDuration = appAnimationDuration(context, TpTokens.durationSlow);
    final switcher = AnimatedSwitcher(
      key: ValueKey(_assignments.identityEpoch),
      duration: appAnimationDuration(context, TpTokens.durationNormal),
      switchInCurve: appAnimationCurve(Curves.easeOutCubic),
      switchOutCurve: appAnimationCurve(
        Curves.easeInCubic,
        iosCurve: Curves.easeInOut,
      ),
      transitionBuilder: (child, animation) =>
          FadeTransition(opacity: animation, child: child),
      child: content,
    );

    return TpCard(
      key: const ValueKey('home.deadlines'),
      title: 'Deadlines',
      trailing: pending.isEmpty ? null : Text('${pending.length} 项待完成'),
      child: sizeDuration == Duration.zero
          ? switcher
          : AnimatedSize(
              duration: sizeDuration,
              curve: appAnimationCurve(Curves.easeOutCubic),
              alignment: Alignment.topCenter,
              child: switcher,
            ),
    );
  }

  Widget _buildCardFooter(
    TpColors colors,
    String label,
    VoidCallback onTap, {
    Color? foreground,
  }) {
    final ink = foreground ?? colors.brandInk;
    return Semantics(
      button: true,
      child: TpRipple(
        onTap: onTap,
        color: ink,
        rippleAlpha: 0.08,
        pressedScale: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TpTypography.cardMeta(colors).copyWith(color: ink),
                ),
              ),
              const SizedBox(width: TpTokens.space1),
              Icon(TpIcons.chevronRight, size: TpTokens.iconXs, color: ink),
            ],
          ),
        ),
      ),
    );
  }

  static String _formatPlatformLabel(String raw) => switch (raw.toLowerCase()) {
        'blackboard' => 'Blackboard',
        'gradescope' => 'Gradescope',
        'hydro' => 'Hydro',
        'ecourse' => 'E 云课堂',
        'custom' => '自定义',
        _ => raw,
      };

  Widget _buildPendingItem(
    TpColors colors,
    Assignment a,
    DateTime now, {
    required bool showDivider,
    required HomeWidgetSize size,
  }) {
    final isExamInProgress = a is ExamAssignment && a.isInProgressAt(now);
    final activeDue = _activeDueOf(a, now);
    final inLateWindow = activeDue.isAfter(a.due);
    final remaining = activeDue.difference(now);
    final needsAttention = isExamInProgress || inLateWindow;
    final urgency = DeadlineUrgency.fromRemaining(
      remaining,
      needsAttention: needsAttention,
    );
    final barColor = urgency.color(colors);
    final dueLabel = isExamInProgress
        ? '考试中'
        : (inLateWindow ? '迟交${_dueLabel(activeDue, now)}' : _dueLabel(activeDue, now));
    final progress = needsAttention ? 1.0 : deadlineUrgencyProgress(remaining);
    final detail = switch (a) {
      ExamAssignment(:final location) => [
          '考试',
          if (location.trim().isNotEmpty) location.trim(),
        ].join(' · '),
      CustomDeadline(:final course, :final location) => [
          '自定义',
          if (course.isNotEmpty) course,
          if (location.isNotEmpty) location,
        ].join(' · '),
      _ => [
          a.kind.label,
          if (a.course.isNotEmpty) a.course,
          if (size == HomeWidgetSize.large && a.platform.isNotEmpty)
            _formatPlatformLabel(a.platform),
        ].join(' · '),
    };

    return TpProgressRow(
      title: a.title,
      subtitle: size == HomeWidgetSize.large
          ? '$detail · ${DateFormat('M/d HH:mm').format(activeDue)}'
          : detail,
      trailingLabel: dueLabel,
      progress: progress,
      color: barColor,
      trailingColor: urgency == DeadlineUrgency.scheduled ? colors.textMuted : barColor,
      highlightTrailing: urgency == DeadlineUrgency.urgent,
      showDivider: showDivider,
      onTap: a is CustomDeadline
          ? null
          : () => unawaited(openDeadlineDetails(context, a)),
    );
  }

  static String _dueLabel(DateTime due, DateTime now) {
    final diff = due.difference(now);
    if (diff.inDays >= 3) {
      return '剩余 ${diff.inDays} 天';
    }
    if (diff.inDays >= 1) {
      final remHours = diff.inHours % 24;
      return remHours > 0 ? '剩余 ${diff.inDays} 天 $remHours 小时' : '剩余 ${diff.inDays} 天';
    }
    if (diff.inHours >= 1) return '剩余 ${diff.inHours} 小时';
    final minutes = diff.inMinutes;
    if (minutes >= 1) return '剩余 $minutes 分钟';
    return '剩余不到 1 分钟';
  }

  Widget _buildCompactEmpty({
    required Key key,
    required TpColors colors,
    required IconData icon,
    required String title,
    bool useBrandAccent = false,
    String? actionLabel,
    String? actionSfSymbol,
    VoidCallback? onTap,
    Widget? footer,
  }) {
    final badge = Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: useBrandAccent ? colors.brandSoft : colors.surfaceSubtle,
        shape: BoxShape.circle,
      ),
      child: Icon(
        icon,
        size: TpTokens.iconS + 1,
        color: useBrandAccent ? colors.brandInk : colors.textMuted,
      ),
    );

    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(
        TpTokens.cardPaddingHorizontal,
        TpTokens.space1,
        TpTokens.cardPaddingHorizontal,
        TpTokens.cardPaddingVertical,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              badge,
              const SizedBox(width: TpTokens.space3),
              Expanded(
                child: Text(title, style: TpTypography.itemTitle(colors)),
              ),
            ],
          ),
          if (onTap != null && actionLabel != null) ...[
            const SizedBox(height: TpTokens.space3),
            AdaptiveButton(
              label: actionLabel,
              icon: icon,
              sfSymbol: actionSfSymbol ?? 'arrow.right',
              role: AdaptiveButtonRole.prominent,
              height: 44,
              onPressed: onTap,
              accessibilityLabel: actionLabel,
            ),
          ],
          if (footer != null) ...[
            const SizedBox(height: TpTokens.space3),
            footer,
          ],
        ],
      ),
    );
  }
}
