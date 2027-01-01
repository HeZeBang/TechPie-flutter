import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../components/components.dart';
import '../models/assignment.dart';
import '../models/assignment_overrides.dart';
import '../models/feature.dart';
import '../services/assignment_service.dart';
import '../services/deadline_reminder_service.dart';
import '../services/service_provider.dart';
import '../theme/deadline_urgency.dart';
import '../theme/theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/adaptive_motion.dart';
import '../utils/haptics.dart';
import '../utils/motion.dart';
import '../utils/platform.dart';
import '../utils/reactive_projections.dart';
import '../widgets/adaptive_button.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_popup_menu_button.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/desktop_popup.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import '../widgets/page_refresh.dart';
import '../widgets/swipeable_card.dart';
import '../widgets/tg_context_menu.dart';
import 'deadline_detail_sheet.dart';
import 'deadline_editor_page.dart';
import 'generic_webview_page.dart';
import 'hidden_assignments_page.dart';
import 'third_party_accounts_page.dart';

class AssignmentsPage extends StatefulWidget {
  const AssignmentsPage({super.key, this.platformFilter});

  /// Overrides the tab's saved filters for this page instance only.
  final String? platformFilter;

  @override
  State<AssignmentsPage> createState() => _AssignmentsPageState();
}

enum _SelectionPurpose { manage, reminders }

typedef _DeadlineItems = ({
  List<Assignment> all,
  List<Assignment> filtered,
  List<Assignment> upcoming,
  List<Assignment> overdue,
  List<Assignment> completed,
});

class _AssignmentsPageState extends State<AssignmentsPage>
    with WidgetsBindingObserver {
  static const _ecourseWebLabel = '打开 E 云课堂网页';
  static final _searchWhitespace = RegExp(r'\s+');

  bool _pastCollapsed = true;
  bool _completedCollapsed = true;
  _SelectionPurpose? _selectionPurpose;
  AssignmentService? _assignmentService;
  int? _manageSelectionEpoch;
  int? _reminderSelectionEpoch;
  bool _savingReminders = false;
  bool _savingManageSelection = false;
  bool _showAssignments = true;
  bool _showExams = true;
  bool _filterPrefsLoaded = false;
  bool _showSearch = false;
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  final _searchListController = ScrollController();
  final _listKey = GlobalKey();
  final Set<String> _selected = {};
  final Set<String> _initialReminderKeys = {};
  Timer? _countdownTimer;
  bool _pageVisible = false;
  final _windowActivity = WindowActivityTracker.instance;
  final _rowTime = ValueNotifier(DateTime.now());
  DateTime? _nextListChange;
  _DeadlineItems? _items;
  (String?, bool, bool, String)? _itemFilters;
  final _rowStates = <String, _AssignmentRowState>{};
  final _listFocus = FocusNode(debugLabel: 'Deadline list');
  ({String key, int epoch})? _preview;
  List<String> _previousRowOrder = const [];
  String? _previousQuery;

  bool get _selectionMode => _selectionPurpose != null;
  bool get _selectingReminders =>
      _selectionPurpose == _SelectionPurpose.reminders;
  bool get _loadingReminders =>
      _selectingReminders && _reminderSelectionEpoch == null;
  bool get _remindersBusy => _loadingReminders || _savingReminders;
  bool get _selectionBusy => _remindersBusy || _savingManageSelection;
  bool get _hasSearchQuery => _searchController.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    WidgetsBinding.instance.addObserver(this);
    _windowActivity.isActive.addListener(_syncCountdownTimer);
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent ||
        !mounted ||
        // ignore: deprecated_member_use
        !TickerMode.of(context) ||
        !(ModalRoute.isCurrentOf(context) ?? true)) {
      return false;
    }
    if (hasDesktopPopover(context)) return false;
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (isMacOs() && focusContext != null && ModalRoute.of(focusContext) is PopupRoute) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    if (isMacOs() &&
        event.logicalKey == LogicalKeyboardKey.keyF &&
        keyboard.isMetaPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isShiftPressed &&
        !_selectionMode) {
      if (!_showSearch) {
        _toggleSearch();
      } else {
        _searchFocus.requestFocus();
      }
      return true;
    }
    if (event.logicalKey != LogicalKeyboardKey.escape) return false;
    if (_searchFocus.hasFocus && !_searchController.value.composing.isCollapsed) {
      return false;
    }
    if (_selectionMode) {
      if (_selectionBusy) return false;
      _exitSelection();
      return true;
    }
    if (_preview != null) {
      _closePreview();
      return true;
    }
    if (_showSearch) {
      _toggleSearch();
      return true;
    }
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final service = _assignmentService;
    if (state == AppLifecycleState.resumed &&
        _pageVisible &&
        (widget.platformFilter ?? 'gradescope') == 'gradescope' &&
        service != null &&
        service.canRefreshPlatform('gradescope')) {
      unawaited(service.fetchPlatform('gradescope'));
    }
  }

  void _syncCountdownTimer() {
    if (!_pageVisible || !_windowActivity.value) {
      _countdownTimer?.cancel();
      _countdownTimer = null;
    } else if (_countdownTimer == null) {
      _updateClock();
      _countdownTimer = Timer.periodic(const Duration(seconds: 30), (_) => _updateClock());
    }
  }

  void _updateClock() {
    final now = DateTime.now();
    _rowTime.value = now;
    if (_nextListChange case final next? when !now.isBefore(next)) {
      setState(() => _items = null);
    }
  }

  void _trackListBoundaries(List<Assignment> items, DateTime now) {
    var next = DateTime(now.year, now.month, now.day + 1);
    void consider(DateTime boundary) {
      if (boundary.isAfter(now) && boundary.isBefore(next)) next = boundary;
    }

    for (final item in items) {
      if (item is ExamAssignment) {
        consider(item.endTime);
      } else {
        const after = Duration(microseconds: 1);
        consider(item.due.add(after));
        consider(item.effectiveDue.add(after));
      }
    }
    _nextListChange = next;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sp = ServiceProvider.of(context);
    if (!_filterPrefsLoaded) {
      _filterPrefsLoaded = true;
      if (widget.platformFilter != null) {
        _showExams = false;
      } else {
        _showAssignments = sp.storageService.deadlinesShowAssignments;
        _showExams = sp.storageService.deadlinesShowExams;
      }
    }
    final service = sp.assignmentService;
    if (!identical(_assignmentService, service)) {
      _items = null;
      _assignmentService?.removeListener(_onAssignmentServiceChanged);
      _assignmentService = service..addListener(_onAssignmentServiceChanged);
      if (_selectionPurpose == _SelectionPurpose.manage) _clearSelection();
    }
    // ignore: deprecated_member_use
    _pageVisible = TickerMode.of(context);
    if (!_pageVisible) _searchFocus.unfocus();
    _syncCountdownTimer();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _assignmentService?.removeListener(_onAssignmentServiceChanged);
    WidgetsBinding.instance.removeObserver(this);
    _windowActivity.isActive.removeListener(_syncCountdownTimer);
    _countdownTimer?.cancel();
    _searchController.dispose();
    _searchFocus.dispose();
    _listFocus.dispose();
    _rowTime.dispose();
    _searchListController.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    if (_showSearch && _hasSearchQuery) _scrollSearchListToTop();
    setState(() {
      _showSearch = !_showSearch;
      if (!_showSearch) _searchController.clear();
    });
    if (_showSearch) _searchFocus.requestFocus();
  }

  void _scrollSearchListToTop() {
    final listContext = _listKey.currentContext;
    final controller = listContext != null &&
            PrimaryScrollController.shouldInherit(listContext, Axis.vertical)
        ? PrimaryScrollController.maybeOf(listContext)
        : _searchListController;
    if (controller == null || !controller.hasClients) return;
    for (final position in controller.positions) {
      if (position.pixels > position.minScrollExtent) {
        position.jumpTo(position.minScrollExtent);
      }
    }
  }

  void _onAssignmentServiceChanged() {
    _items = null;
    if (_selectionPurpose == _SelectionPurpose.manage &&
        _manageSelectionEpoch != _assignmentService?.identityEpoch) {
      setState(_clearSelection);
    }
  }

  void _exitSelection() {
    if (_remindersBusy) return;
    setState(_clearSelection);
  }

  void _clearSelection() {
    _selectionPurpose = null;
    _manageSelectionEpoch = null;
    _savingManageSelection = false;
    _selected.clear();
    _initialReminderKeys.clear();
    _reminderSelectionEpoch = null;
  }

  void _enterManageSelection(
    AssignmentService service,
    int epoch, {
    String? key,
  }) {
    if (!mounted ||
        _selectionMode ||
        !identical(_assignmentService, service) ||
        epoch != service.identityEpoch) {
      return;
    }
    setState(() {
      _selectionPurpose = _SelectionPurpose.manage;
      _manageSelectionEpoch = epoch;
      if (key != null) _selected.add(key);
    });
  }

  Future<void> _enterReminderSelection(
    AssignmentService service,
    DeadlineReminderService? reminders,
    List<Assignment> visible,
  ) async {
    if (_selectionMode || reminders == null || visible.isEmpty) return;
    final epoch = service.identityEpoch;
    final keys = visible.map(service.reminderKeyFor).toSet();
    setState(() => _selectionPurpose = _SelectionPurpose.reminders);
    try {
      final linked = await reminders.linkedKeys(keys, epoch: epoch);
      if (!mounted) return;
      setState(() {
        _reminderSelectionEpoch = epoch;
        _initialReminderKeys.addAll(linked);
        _selected.addAll(linked);
      });
    } on Exception catch (error) {
      if (!mounted) return;
      setState(_clearSelection);
      _showReminderError(error, '无法读取提醒事项');
    }
  }

  void _toggleSelection(String key) {
    if (_selectionBusy) return;
    setState(() {
      if (_selected.remove(key)) return;
      _selected.add(key);
    });
  }

  void _selectAll(Set<String> allKeys) {
    if (_selectionBusy || allKeys.isEmpty) return;
    setState(() {
      if (allKeys.every(_selected.contains)) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(allKeys);
      }
    });
  }

  void _invertSelection(List<Assignment> all) {
    if (_selectionBusy) return;
    setState(() {
      final allKeys = all.map(AssignmentOverrides.keyFor).toSet();
      final next = allKeys.difference(_selected);
      _selected
        ..clear()
        ..addAll(next);
    });
  }

  Future<void> _updateSelected(
    AssignmentService service,
    List<Assignment> visible,
    int epoch, {
    required bool hide,
  }) async {
    bool selectionIsCurrent() =>
        identical(_assignmentService, service) &&
        epoch == _manageSelectionEpoch &&
        epoch == service.identityEpoch;
    if (!mounted || !selectionIsCurrent() || _selectionBusy) return;
    final targets = visible
        .where(
          (item) => _selected.contains(AssignmentOverrides.keyFor(item)),
        )
        .toList();
    if (targets.isEmpty) return;
    const undoWindow = Duration(seconds: 4);
    setState(() => _savingManageSelection = true);
    try {
      if (hide) {
        await service.hideBatch(targets, epoch: epoch, reminderUndoWindow: undoWindow);
      } else {
        await service.setCompletedBatch(targets, true, epoch: epoch);
      }
    } catch (_) {
      if (!mounted || !selectionIsCurrent()) return;
      setState(() => _savingManageSelection = false);
      showAdaptiveFeedback(
        context: context,
        message: hide ? '无法忽略所选事项，请重试' : '无法完成所选事项，请重试',
        style: AdaptiveFeedbackStyle.error,
      );
      return;
    }
    if (!mounted || !selectionIsCurrent()) return;
    _exitSelection();
    if (hide) {
      final keys = targets.map(AssignmentOverrides.keyFor).toList();
      showAdaptiveFeedback(
        context: context,
        message: '已忽略 ${keys.length} 项',
        style: AdaptiveFeedbackStyle.info,
        duration: undoWindow,
        actionLabel: '撤销',
        onAction: () => unawaited(_restoreAfterHide(service, keys, epoch)),
      );
    } else {
      showAdaptiveFeedback(
        context: context,
        message: '已将 ${targets.length} 项标记为完成',
        style: AdaptiveFeedbackStyle.success,
      );
    }
  }

  Future<void> _restoreAfterHide(
    AssignmentService service,
    List<String> keys,
    int epoch,
  ) async {
    if (service.identityEpoch != epoch) return;
    try {
      await service.unhideBatch(keys, epoch: epoch);
    } catch (_) {
      if (!mounted || service.identityEpoch != epoch) return;
      showAdaptiveFeedback(
        context: context,
        message: '无法恢复所选事项，请重试',
        style: AdaptiveFeedbackStyle.error,
      );
    }
  }

  Future<void> _resetSelected(AssignmentService service, int? epoch) async {
    if (_selectionPurpose != _SelectionPurpose.manage ||
        !identical(_assignmentService, service) ||
        _manageSelectionEpoch != epoch ||
        service.identityEpoch != epoch ||
        _selectionBusy ||
        _selected.isEmpty) {
      return;
    }
    await service.resetOverrides(_selected.toList());
    if (mounted &&
        identical(_assignmentService, service) &&
        _manageSelectionEpoch == epoch) {
      _exitSelection();
    }
  }

  Future<void> _saveReminderSelection(
    DeadlineReminderService reminders,
    Set<String> visibleKeys,
  ) async {
    final epoch = _reminderSelectionEpoch;
    if (_remindersBusy || epoch == null) return;
    final add =
        _selected.difference(_initialReminderKeys).intersection(visibleKeys);
    final remove =
        _initialReminderKeys.difference(_selected).intersection(visibleKeys);
    if (add.isEmpty && remove.isEmpty) return;

    setState(() => _savingReminders = true);
    try {
      final result =
          await reminders.saveSelection(epoch: epoch, add: add, remove: remove);
      if (!mounted) return;
      setState(() {
        if (result.failed == 0) {
          _clearSelection();
        } else {
          _initialReminderKeys
            ..addAll(result.added)
            ..addAll(result.existing)
            ..removeAll(result.removed);
        }
      });
      final message = [
        if (result.added.isNotEmpty) '已添加 ${result.added.length} 项',
        if (result.removed.isNotEmpty) '已移除 ${result.removed.length} 项',
        if (result.existing.isNotEmpty) '${result.existing.length} 项已在提醒事项中',
        if (result.failed > 0) '${result.failed} 项保存失败',
      ].join('，');
      showAdaptiveFeedback(
        context: context,
        message: message,
        style: result.failed > 0
            ? AdaptiveFeedbackStyle.error
            : AdaptiveFeedbackStyle.success,
      );
    } on Exception catch (error) {
      if (!mounted) return;
      if (error is PlatformException &&
          error.code == 'reminders_workspace_changed') {
        setState(_clearSelection);
      }
      _showReminderError(error, '无法保存提醒事项');
    } finally {
      if (mounted) setState(() => _savingReminders = false);
    }
  }

  void _showReminderError(Exception error, String fallback) {
    final message = switch (error) {
      PlatformException(code: 'reminders_denied') =>
        '请在系统设置中允许 TechPie 访问提醒事项',
      PlatformException(code: 'reminders_no_list') => '找不到可写入的提醒事项列表',
      PlatformException(code: 'reminders_list_creation_failed') =>
        '无法创建 Deadline 提醒事项列表',
      PlatformException(code: 'reminders_workspace_changed') =>
        '当前账户已切换，请重新选择提醒事项',
      MissingPluginException() => '当前设备无法访问提醒事项',
      _ => fallback,
    };
    showAdaptiveFeedback(
      context: context,
      message: message,
      style: AdaptiveFeedbackStyle.error,
    );
  }

  Future<void> _refresh(AssignmentService service) async {
    final platform = widget.platformFilter;
    final epoch = service.identityEpoch;
    final outcome =
        platform == null ? await service.fetchAssignments() : await service.fetchPlatform(platform);
    if (!mounted || service.identityEpoch != epoch) return;
    final (message, style) = switch (outcome) {
      AssignmentRefreshOutcome.succeeded => ('已刷新', AdaptiveFeedbackStyle.success),
      AssignmentRefreshOutcome.partiallySucceeded => ('部分来源刷新失败', AdaptiveFeedbackStyle.error),
      AssignmentRefreshOutcome.failed => ('刷新失败', AdaptiveFeedbackStyle.error),
      AssignmentRefreshOutcome.noSources => ('没有可刷新的待办来源', AdaptiveFeedbackStyle.info),
    };
    showAdaptiveFeedback(
      context: context,
      message: message,
      style: style,
      duration: const Duration(seconds: 2),
    );
  }

  void _openEcourseWebsite(BuildContext context) {
    unawaited(
      pushAdaptivePage<void>(
        context,
        builder: (_) => const GenericWebViewPage(
          title: 'E 云课堂',
          url: 'https://ecourse.shanghaitech.edu.cn:8080/',
          cookieType: CookieType.ecourse,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final services = ServiceProvider.of(context);
    final assignmentService = services.assignmentService;
    final reminders = services.deadlineReminderService;

    return ListenableBuilder(
      listenable: assignmentService,
      builder: (context, _) {
        final items = _deadlineItems(assignmentService);
        final visible = items.filtered;
        return AdaptiveNavigationScaffold(
          backgroundColor: context.tpColors.canvas,
          extendBodyBehindAppBar:
              AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
          insetBodyTop: true,
          appBar: _selectionMode
              ? _buildSelectionAppBar(assignmentService, visible, reminders)
              : _buildNormalAppBar(
                  context,
                  assignmentService,
                  reminders,
                  visible,
                  hasItems: items.all.isNotEmpty,
                ),
          body: AdaptivePagePopScope<void>(
            canPop: !_selectionMode && !_showSearch,
            interceptOnIos: _selectionMode,
            onPopBlocked: () {
              if (_selectionMode) {
                if (!_selectionBusy) _exitSelection();
              } else if (_showSearch) {
                _toggleSearch();
              }
            },
            child: _buildBody(
              context,
              assignmentService,
              items,
            ),
          ),
        );
      },
    );
  }

  PreferredSizeWidget _buildNormalAppBar(
    BuildContext context,
    AssignmentService service,
    DeadlineReminderService? reminders,
    List<Assignment> visible, {
    required bool hasItems,
  }) {
    final canSearch = hasItems || _showSearch;
    final searchLabel = _showSearch ? '关闭搜索' : '搜索截止事项';
    final nativeSearch = IosNativeNavigationBarItem(
      id: 'search',
      sfSymbol: _showSearch ? 'xmark' : 'magnifyingglass',
      accessibilityLabel: searchLabel,
    );
    Widget searchButton() => TpIconButton(
      tooltip: searchLabel,
      onPressed: _toggleSearch,
      icon: _showSearch ? TpIcons.close : TpIcons.search,
    );

    final platformFilter = widget.platformFilter;
    if (platformFilter != null) {
      final ecourse = platformFilter == 'ecourse';
      final showEcourseWebsite = ecourse && hasItems;
      final title = ecourse
          ? 'E 云课堂作业'
          : '${_formatPlatformLabel(platformFilter)}作业';
      return AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: title,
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
            if (canSearch) nativeSearch,
            if (showEcourseWebsite)
              const IosNativeNavigationBarItem(
                id: 'ecourse-web',
                sfSymbol: 'safari',
                accessibilityLabel: _ecourseWebLabel,
              ),
          ],
          onItemPressed: (id) {
            if (id == 'search') {
              _toggleSearch();
            } else if (id == 'ecourse-web') {
              _openEcourseWebsite(context);
            } else if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            }
          },
        ),
        material: () => BlurredAppBar(
          title: Text(title),
          actions: [
            if (canSearch) ...[
              searchButton(),
              if (showEcourseWebsite || isDesktop())
                const SizedBox(width: TpTokens.space1),
            ],
            if (showEcourseWebsite) ...[
              TpIconButton(
                tooltip: _ecourseWebLabel,
                onPressed: () => _openEcourseWebsite(context),
                icon: TpIcons.globe,
              ),
              if (isDesktop()) const SizedBox(width: TpTokens.space1),
            ],
            if (isDesktop())
              PageRefreshButton(
                onRefresh: () => _refresh(service),
                refreshing: service.loading,
              ),
          ],
        ),
      );
    }
    final canManageReminders = reminders != null && visible.isNotEmpty;
    final epoch = service.identityEpoch;
    final VoidCallback? select = visible.isEmpty
        ? null
        : () => _enterManageSelection(service, epoch);

    void handleMenuSelection(String value) {
      switch (value) {
        case 'toggleAssignments':
          _toggleAssignmentsVisibility();
        case 'toggleExams':
          _toggleExamsVisibility();
        case 'select':
          select?.call();
        case 'addDeadline':
          unawaited(DeadlineEditorPage.open(context));
        case 'manageReminders':
          unawaited(_enterReminderSelection(service, reminders, visible));
        case 'hidden':
          unawaited(
            pushAdaptivePage<void>(
              context,
              builder: (_) => const HiddenAssignmentsPage(),
            ),
          );
      }
    }

    return AdaptiveNavigationScaffold.adaptiveBar(
      ios: () => IosNativeNavigationBar(
        title: 'Deadlines',
        largeTitleMode: true,
        trailingItems: [
          if (canSearch) nativeSearch,
          IosNativeNavigationBarItem(
            id: 'more',
            sfSymbol: 'ellipsis',
            accessibilityLabel: '更多操作',
            menuItems: [
              IosNativeNavigationBarMenuItem(
                value: 'toggleAssignments',
                title: '显示作业',
                sfSymbol: 'checklist',
                checked: _showAssignments,
              ),
              IosNativeNavigationBarMenuItem(
                value: 'toggleExams',
                title: '显示考试',
                sfSymbol: 'calendar.badge.clock',
                checked: _showExams,
              ),
              IosNativeNavigationBarMenuItem(
                value: '__hidden_section__',
                title: '',
                displayInline: true,
                children: [
                  if (select != null)
                    const IosNativeNavigationBarMenuItem(
                      value: 'select',
                      title: '选择',
                      sfSymbol: 'checkmark.circle',
                    ),
                  const IosNativeNavigationBarMenuItem(
                    value: 'addDeadline',
                    title: '添加 Deadline',
                    sfSymbol: 'plus',
                  ),
                  if (canManageReminders)
                    const IosNativeNavigationBarMenuItem(
                      value: 'manageReminders',
                      title: '添加到提醒事项',
                      sfSymbol: 'list.bullet.circle',
                    ),
                  IosNativeNavigationBarMenuItem(
                    value: 'hidden',
                    title: '查看已忽略 (${service.hiddenKeys.length})',
                  ),
                ],
              ),
            ],
          ),
        ],
        onItemPressed: (id) {
          if (id == 'search') _toggleSearch();
        },
        onMenuSelected: (_, value) => handleMenuSelection(value),
      ),
      material: () => BlurredAppBar(
        title: const Text('Deadlines'),
        actions: [
          if (canSearch) ...[
            searchButton(),
            const SizedBox(width: TpTokens.space1),
          ],
          if (isDesktop()) ...[
            PageRefreshButton(
              onRefresh: () => _refresh(service),
              refreshing: service.loading,
            ),
            const SizedBox(width: TpTokens.space1),
          ],
          if (usesSidebarLayout(context))
            Builder(
              builder: (anchorContext) => TpIconButton(
                icon: TpIcons.more,
                tooltip: '更多操作',
                onPressed: () => _showDesktopMoreMenu(
                  anchorContext,
                  service,
                  reminders,
                  visible,
                  canManageReminders: canManageReminders,
                  onSelect: select,
                ),
              ),
            )
          else
            AdaptivePopupMenuButton<String>(
              icon: TpIcons.more,
              sfSymbol: 'ellipsis',
              tooltip: '更多操作',
              onSelected: handleMenuSelection,
              items: [
                AdaptivePopupMenuItem<String>(
                  value: 'toggleAssignments',
                  label: '显示作业',
                  checked: _showAssignments,
                ),
                AdaptivePopupMenuItem<String>(
                  value: 'toggleExams',
                  label: '显示考试',
                  checked: _showExams,
                ),
                const AdaptivePopupMenuItem<String>.divider(),
                if (select != null)
                  const AdaptivePopupMenuItem<String>(
                    value: 'select',
                    label: '选择',
                    icon: TpIcons.checkCircle,
                    sfSymbol: 'checkmark.circle',
                  ),
                const AdaptivePopupMenuItem<String>(
                  value: 'addDeadline',
                  label: '添加 Deadline',
                  icon: TpIcons.add,
                  sfSymbol: 'plus',
                ),
                if (reminders != null)
                  AdaptivePopupMenuItem<String>(
                    value: 'manageReminders',
                    label: '添加到提醒事项',
                    icon: TpIcons.checkCircle,
                    sfSymbol: 'checklist',
                    enabled: canManageReminders,
                  ),
                AdaptivePopupMenuItem<String>(
                  value: 'hidden',
                  label: '查看已忽略 (${service.hiddenKeys.length})',
                  icon: TpIcons.eyeOff,
                  sfSymbol: 'eye.slash',
                ),
              ],
            ),
        ],
      ),
    );
  }

  void _showDesktopMoreMenu(
    BuildContext anchorContext,
    AssignmentService service,
    DeadlineReminderService? reminders,
    List<Assignment> visible, {
    required bool canManageReminders,
    required VoidCallback? onSelect,
  }) {
    showDesktopPopover(
      anchorContext: anchorContext,
      width: 232,
      placement: DesktopPopoverPlacement.belowEnd,
      offset: const Offset(0, 6),
      builder: (menuContext, close) {
        final colors = menuContext.tpColors;
        return DesktopPopoverSurface(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DesktopMenuRow(
                leading: _showAssignments
                    ? const Icon(TpIcons.check, size: TpTokens.iconS)
                    : const SizedBox(width: TpTokens.iconS),
                title: Text('显示作业', style: TpTypography.itemTitle(colors)),
                selected: _showAssignments,
                onTap: () {
                  close();
                  _toggleAssignmentsVisibility();
                },
              ),
              DesktopMenuRow(
                leading: _showExams
                    ? const Icon(TpIcons.check, size: TpTokens.iconS)
                    : const SizedBox(width: TpTokens.iconS),
                title: Text('显示考试', style: TpTypography.itemTitle(colors)),
                selected: _showExams,
                onTap: () {
                  close();
                  _toggleExamsVisibility();
                },
              ),
              const Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: TpTokens.space2,
                  vertical: 4,
                ),
                child: TpDivider(height: 1),
              ),
              if (onSelect != null)
                DesktopMenuRow(
                  leading: const Icon(TpIcons.checkCircle, size: TpTokens.iconM),
                  title: Text('选择', style: TpTypography.itemTitle(colors)),
                  onTap: () {
                    close();
                    onSelect();
                  },
                ),
              DesktopMenuRow(
                leading: const Icon(TpIcons.add, size: TpTokens.iconM),
                title: Text('添加 Deadline', style: TpTypography.itemTitle(colors)),
                onTap: () {
                  close();
                  unawaited(DeadlineEditorPage.open(context));
                },
              ),
              if (reminders != null)
                DesktopMenuRow(
                  leading:
                      const Icon(TpIcons.checkCircle, size: TpTokens.iconM),
                  title: Text('添加到提醒事项', style: TpTypography.itemTitle(colors)),
                  onTap: canManageReminders
                      ? () {
                          close();
                          unawaited(
                            _enterReminderSelection(service, reminders, visible),
                          );
                        }
                      : null,
                ),
              DesktopMenuRow(
                leading: const Icon(TpIcons.eyeOff, size: TpTokens.iconM),
                title: Text(
                  '查看已忽略 (${service.hiddenKeys.length})',
                  style: TpTypography.itemTitle(colors),
                ),
                onTap: () {
                  close();
                  unawaited(
                    pushAdaptivePage<void>(
                      context,
                      builder: (_) => const HiddenAssignmentsPage(),
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  List<Assignment> _filterAssignments(List<Assignment> items) {
    final query = _searchController.text.trim().toLowerCase();
    final terms = query.isEmpty
        ? const <String>[]
        : query.split(_searchWhitespace);
    return items.where((item) {
      final showKind = switch (item.kind) {
        DeadlineKind.assignment => _showAssignments,
        DeadlineKind.exam => _showExams,
        DeadlineKind.custom => true,
      };
      if (!showKind || terms.isEmpty) return showKind;
      final searchable = '${item.course} ${item.title}'.toLowerCase();
      return terms.every(searchable.contains);
    }).toList();
  }

  String get _filteredItemLabel {
    if (_showAssignments && !_showExams) return '作业';
    if (!_showAssignments && _showExams) return '考试';
    return 'ddl';
  }

  void _toggleAssignmentsVisibility() {
    final next = !_showAssignments;
    setState(() {
      _showAssignments = next;
      _clearSelection();
    });
    unawaited(
      ServiceProvider.of(context).storageService.setDeadlinesShowAssignments(
            next,
          ),
    );
  }

  void _toggleExamsVisibility() {
    final next = !_showExams;
    setState(() {
      _showExams = next;
      _clearSelection();
    });
    unawaited(
      ServiceProvider.of(context).storageService.setDeadlinesShowExams(next),
    );
  }

  void _restoreAllVisibility() {
    setState(() {
      _showAssignments = true;
      _showExams = true;
      _clearSelection();
    });
    final storage = ServiceProvider.of(context).storageService;
    unawaited(storage.setDeadlinesShowAssignments(true));
    unawaited(storage.setDeadlinesShowExams(true));
  }

  PreferredSizeWidget _buildSelectionAppBar(
    AssignmentService service,
    List<Assignment> visible,
    DeadlineReminderService? reminders,
  ) {
    final manageEpoch = _manageSelectionEpoch;
    final keyFor = _selectingReminders
        ? service.reminderKeyFor
        : AssignmentOverrides.keyFor;
    final visibleKeys = visible.map(keyFor).toSet();
    final selectedCount = visibleKeys.intersection(_selected).length;
    final allSelected =
        visibleKeys.isNotEmpty && selectedCount == visibleKeys.length;
    final selectionStatus = _loadingReminders
        ? '正在读取提醒事项…'
        : selectedCount == 0
            ? '选择截止事项'
            : '已选择 $selectedCount 个';
    final hasChanges = visibleKeys.any(
      (key) => _selected.contains(key) != _initialReminderKeys.contains(key),
    );
    final VoidCallback? save =
        _selectingReminders && reminders != null && hasChanges && !_remindersBusy
            ? () => unawaited(_saveReminderSelection(reminders, visibleKeys))
            : null;
    final saveLabel = _savingReminders ? '保存中…' : '保存';
    final canUpdate = manageEpoch != null && selectedCount > 0 && !_selectionBusy;
    final complete = canUpdate
        ? () => unawaited(_updateSelected(service, visible, manageEpoch, hide: false))
        : null;
    final hide = canUpdate
        ? () => unawaited(_updateSelected(service, visible, manageEpoch, hide: true))
        : null;

    return AdaptiveNavigationScaffold.adaptiveBar(
      ios: () => IosNativeNavigationBar(
        title: selectionStatus,
        largeTitleMode: true,
        selectionMode: true,
        leadingItems: [
          IosNativeNavigationBarItem(
            id: 'cancelSelection',
            title: '取消',
            accessibilityLabel: '退出多选',
            placementGroup: 'leading-main',
            enabled: !_selectionBusy,
          ),
        ],
        trailingItems: [
          IosNativeNavigationBarItem(
            id: 'toggleSelectAll',
            title: allSelected ? '全不选' : '全选',
            enabled: visibleKeys.isNotEmpty && !_selectionBusy,
            accessibilityLabel: allSelected ? '全不选' : '全选',
            placementGroup: 'selection-actions',
          ),
          if (_selectingReminders)
            IosNativeNavigationBarItem(
              id: 'saveReminders',
              title: saveLabel,
              accessibilityLabel: saveLabel,
              enabled: save != null,
              role: IosNativeNavigationBarItemRole.done,
              placementGroup: 'selection-actions',
            )
          else
            IosNativeNavigationBarItem(
              id: 'selectionMore',
              sfSymbol: 'ellipsis.circle',
              accessibilityLabel: '更多选择操作',
              enabled: !_selectionBusy,
              placementGroup: 'selection-actions',
              menuItems: [
                const IosNativeNavigationBarMenuItem(
                  value: 'invertSelection',
                  title: '反选',
                  sfSymbol: 'arrow.triangle.2.circlepath',
                ),
                if (canUpdate) ...[
                  const IosNativeNavigationBarMenuItem(
                    value: 'completeSelected',
                    title: '标记完成',
                    sfSymbol: 'checkmark.circle',
                  ),
                  const IosNativeNavigationBarMenuItem(
                    value: 'hideSelected',
                    title: '忽略所选事项',
                    sfSymbol: 'eye.slash',
                    destructive: true,
                  ),
                  const IosNativeNavigationBarMenuItem(
                    value: 'resetSelected',
                    title: '重置状态',
                    sfSymbol: 'arrow.counterclockwise',
                    destructive: true,
                  ),
                ],
              ],
            ),
        ],
        onItemPressed: (id) {
          switch (id) {
            case 'cancelSelection':
              _exitSelection();
            case 'toggleSelectAll':
              _selectAll(visibleKeys);
            case 'saveReminders':
              save?.call();
          }
        },
        onMenuSelected: (_, value) {
          switch (value) {
            case 'invertSelection':
              _invertSelection(visible);
            case 'completeSelected':
              complete?.call();
            case 'hideSelected':
              hide?.call();
            case 'resetSelected':
              unawaited(_resetSelected(service, manageEpoch));
          }
        },
      ),
      material: () => BlurredAppBar(
        leading: Center(
          child: TpIconButton(
            icon: TpIcons.close,
            onPressed: _selectionBusy ? null : _exitSelection,
            tooltip: '退出多选',
          ),
        ),
        title: Text(selectionStatus),
        actions: [
          TpIconButton(
            icon: allSelected ? TpIcons.deselect : TpIcons.selectAll,
            tooltip: allSelected ? '全不选' : '全选',
            onPressed: _selectionBusy || visibleKeys.isEmpty ? null : () => _selectAll(visibleKeys),
          ),
          const SizedBox(width: TpTokens.space1),
          if (_selectingReminders)
            Center(
              child: TpButton(
                variant: TpButtonVariant.text,
                size: TpButtonSize.small,
                onPressed: save,
                label: saveLabel,
              ),
            )
          else ...[
            TpIconButton(
              icon: TpIcons.invertSelection,
              tooltip: '反选',
              onPressed: _selectionBusy ? null : () => _invertSelection(visible),
            ),
            const SizedBox(width: TpTokens.space1),
            TpIconButton(
              icon: TpIcons.check,
              tooltip: '标记完成',
              onPressed: complete,
            ),
            const SizedBox(width: TpTokens.space1),
            TpIconButton(
              icon: TpIcons.eyeOff,
              tooltip: '忽略所选事项',
              onPressed: hide,
            ),
            const SizedBox(width: TpTokens.space1),
            TpIconButton(
              icon: TpIcons.refresh,
              tooltip: '重置状态',
              onPressed: canUpdate ? () => unawaited(_resetSelected(service, manageEpoch)) : null,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AssignmentService service,
    _DeadlineItems items,
  ) {
    final colors = context.tpColors;
    final banner = _PlatformErrorsBanner(
      service: service,
      platformFilter: widget.platformFilter,
    );
    final searchField = _showSearch && !_selectionMode
        ? Padding(
            padding: const EdgeInsets.fromLTRB(
              TpTokens.pageHorizontalPadding,
              TpTokens.space3,
              TpTokens.pageHorizontalPadding,
              TpTokens.space2,
            ),
            child: TpPageBody(
              child: TpTextField(
                controller: _searchController,
                focusNode: _searchFocus,
                label: '课程名或标题',
                prefixIcon: TpIcons.search,
                showClearButton: false,
                onChanged: (_) {
                  _scrollSearchListToTop();
                  setState(() {});
                },
                textInputAction: TextInputAction.search,
                suffix: _searchController.text.isEmpty
                    ? null
                    : TpIconButton(
                        tooltip: '清除搜索',
                        size: 28,
                        iconSize: TpTokens.iconS - 2,
                        onPressed: () {
                          _scrollSearchListToTop();
                          setState(_searchController.clear);
                          _searchFocus.requestFocus();
                        },
                        icon: TpIcons.close,
                      ),
              ),
            ),
          )
        : null;

    if (items.all.isEmpty && (!_hasSearchQuery || _selectionMode)) {
      final preview = _preview;
      if (preview != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _preview == preview) _closePreview(restoreFocus: false);
        });
      }
      final inheritPrimary = PrimaryScrollController.shouldInherit(
        context,
        Axis.vertical,
      );
      final accounts = ServiceProvider.of(context).thirdPartyAuthService;
      final ecourse = widget.platformFilter == 'ecourse';
      final hasSources =
          ecourse ? accounts.hasIdsBinding : accounts.boundPlatforms.isNotEmpty;
      final ecourseUnavailable = ecourse && !service.supportsEcourseSync;
      final showInitialSkeleton =
          !ecourseUnavailable &&
          hasSources &&
          service.loading &&
          !service.hasCachedData;
      return Column(
        children: [
          banner,
          if (searchField != null) searchField,
          Expanded(
            child: PageRefreshIndicator(
              key: _listKey,
              onRefresh: () async => _refresh(service),
              child: ListView(
                controller: inheritPrimary ? null : _searchListController,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  TpTokens.pageHorizontalPadding,
                  showInitialSkeleton ? TpTokens.space3 : TpTokens.space4,
                  TpTokens.pageHorizontalPadding,
                  AppShellMetrics.bottomContentPaddingOf(context),
                ),
                children: [
                  if (showInitialSkeleton)
                    const TpPageBody(
                      child: TpSkeletonTransition(
                        loading: true,
                        semanticLabel: '正在同步 Deadline…',
                        skeleton: _AssignmentsListSkeleton(),
                        child: SizedBox.shrink(),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: MediaQuery.of(context).size.height * 0.55,
                      ),
                      child: Center(
                        child: TpPageBody(
                          child: _emptyState(context, service),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        banner,
        if (searchField != null) searchField,
        if (_selectionMode && _hasSearchQuery)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              TpTokens.pageHorizontalPadding,
              TpTokens.space2,
              TpTokens.pageHorizontalPadding,
              TpTokens.space1,
            ),
            child: TpPageBody(
              child: TpCard(
                color: colors.surfaceSubtle,
                padding: const EdgeInsets.symmetric(
                  horizontal: TpTokens.cardPaddingHorizontal,
                  vertical: TpTokens.space2,
                ),
                child: Row(
                  children: [
                    Icon(TpIcons.search, size: 15, color: colors.textSecondary),
                    const SizedBox(width: TpTokens.space2),
                    Expanded(
                      child: Text(
                        '搜索筛选：「${_searchController.text.trim()}」',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TpTypography.itemMeta(colors),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Expanded(child: _buildList(context, service, items)),
      ],
    );
  }

  Widget _emptyState(BuildContext context, AssignmentService service) {
    final colors = context.tpColors;
    final accounts = ServiceProvider.of(context).thirdPartyAuthService;
    final ecourse = widget.platformFilter == 'ecourse';
    final hasSources = ecourse ? accounts.hasIdsBinding : accounts.boundPlatforms.isNotEmpty;
    final ecourseUnavailable = ecourse && !service.supportsEcourseSync;
    final title = switch (
        (ecourseUnavailable, hasSources, service.loading, service.hasCachedData)) {
      (true, _, _, _) => '暂无法同步 E 云课堂作业',
      (_, false, _, _) =>
        ecourse ? '绑定校园账号后查看作业' : '连接课程平台以获取Deadlines',
      (_, _, true, _) => '正在同步 Deadline…',
      (_, _, _, false) => '尚未成功同步 Deadline',
      _ => ecourse ? '暂无 E 云课堂作业' : '近期暂无待办截止事项',
    };

    return TpCard(
      padding: const EdgeInsets.symmetric(
        horizontal: TpTokens.space5,
        vertical: TpTokens.space6,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: colors.brandSoft,
              borderRadius: BorderRadius.circular(TpTokens.radiusM),
            ),
            alignment: Alignment.center,
            child: Icon(
              TpIcons.deadlines,
              size: TpTokens.iconL + 4,
              color: colors.brandInk,
            ),
          ),
          const SizedBox(height: TpTokens.space4),
          Text(
            title,
            style: TpTypography.cardTitle(colors).copyWith(fontSize: 16),
            textAlign: TextAlign.center,
          ),
          if (!hasSources && !ecourseUnavailable) ...[
            const SizedBox(height: TpTokens.space2),
            Text(
              ecourse
                  ? '通过校园账号同步 E 云课堂作业'
                  : '绑定 eGate / Gradescope / Hydro 后将自动聚合全部作业与考试截止时间',
              style: TpTypography.itemMeta(colors),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: TpTokens.space4),
            AdaptiveButton(
              icon: TpIcons.linkedAccounts,
              sfSymbol: 'link',
              label: '连接课程平台',
              role: AdaptiveButtonRole.prominent,
              height: 44,
              onPressed: () => unawaited(
                pushAdaptivePage<void>(
                  context,
                  builder: (_) => const ThirdPartyAccountsPage(),
                ),
              ),
            ),
          ],
          if (ecourse) ...[
            const SizedBox(height: TpTokens.space4),
            AdaptiveButton(
              icon: TpIcons.globe,
              sfSymbol: 'safari',
              label: _ecourseWebLabel,
              height: 48,
              onPressed: () => _openEcourseWebsite(context),
            ),
          ],
          if (service.error != null && !ecourseUnavailable) ...[
            const SizedBox(height: TpTokens.space3),
            Text(
              service.error!,
              style: TpTypography.itemMeta(colors).copyWith(
                color: colors.dangerRed,
              ),
              textAlign: TextAlign.center,
            ),
            if (hasSources) ...[
              const SizedBox(height: TpTokens.space4),
              AdaptiveButton(
                icon: TpIcons.refresh,
                sfSymbol: 'arrow.clockwise',
                label: '重新同步',
                role: AdaptiveButtonRole.standard,
                loading: service.loading,
                width: 180,
                height: 44,
                onPressed: service.loading
                    ? null
                    : () => unawaited(_refresh(service)),
              ),
            ],
          ],
        ],
      ),
    );
  }

  _DeadlineItems _deadlineItems(AssignmentService service) {
    final now = DateTime.now();
    final platform = widget.platformFilter;
    final filters = (platform, _showAssignments, _showExams, _searchController.text);
    if (_items case final items? when filters == _itemFilters &&
        now.isBefore(_nextListChange!)) {
      return items;
    }
    _itemFilters = filters;
    final all = service.visibleAssignments
        .where((item) => (platform == null || item.platform == platform) && !item.isExpiredAt(now))
        .toList();
    _trackListBoundaries(all, now);
    final filtered = _filterAssignments(all);
    final upcoming = <Assignment>[];
    final overdue = <Assignment>[];
    final completed = <Assignment>[];
    for (final item in filtered) {
      if (service.isCompleted(item)) {
        completed.add(item);
      } else if (item.canBeOverdue && item.effectiveDue.isBefore(now)) {
        overdue.add(item);
      } else {
        upcoming.add(item);
      }
    }
    DateTime urgencyDate(Assignment item) =>
        item.due.isBefore(now) ? item.effectiveDue : item.due;
    upcoming.sort((a, b) => urgencyDate(a).compareTo(urgencyDate(b)));
    overdue.sort((a, b) => a.effectiveDue.compareTo(b.effectiveDue));
    completed.sort((a, b) => b.effectiveDue.compareTo(a.effectiveDue));
    return _items = (
      all: all,
      filtered: filtered,
      upcoming: upcoming,
      overdue: overdue,
      completed: completed,
    );
  }

  Widget _buildList(
    BuildContext context,
    AssignmentService service,
    _DeadlineItems items,
  ) {
    final colors = context.tpColors;
    final (:upcoming, :overdue, :completed, all: _, filtered: _) = items;
    final now = DateTime.now();
    final todayShort = DateFormat('M/d').format(now);
    final itemLabel = items.filtered.any((item) => item is CustomDeadline) ? 'ddl' : _filteredItemLabel;
    final upcomingTitle = (!_showAssignments && !_showExams)
        ? '即将截止 · 已隐藏全部'
        : (_showAssignments && !_showExams)
            ? '即将截止 · 仅作业'
            : (!_showAssignments && _showExams)
                ? '即将截止 · 仅考试'
                : '即将截止';

    final searching = _hasSearchQuery;
    final groups = searching
        ? [
            [...upcoming, ...overdue, ...completed],
          ]
        : [
            upcoming,
            if (!_pastCollapsed) overdue,
            if (!_completedCollapsed) completed,
          ];
    final rowOrder = [
      for (final group in groups)
        for (final item in group) AssignmentOverrides.keyFor(item),
    ];
    _rememberReadingPosition(rowOrder);

    return LayoutBuilder(
      builder: (context, constraints) {
        final inheritPrimary = PrimaryScrollController.shouldInherit(context, Axis.vertical);
        final preview = _preview;
        final bool widePaneHost =
            isDesktop() || usesDesktopSidebarShell(context);
        Assignment? detail;
        if (preview != null) {
          if (widePaneHost &&
              !_selectionMode &&
              constraints.maxWidth >= 920 &&
              service.identityEpoch == preview.epoch) {
            detail = groups
                .expand((group) => group)
                .where((item) => AssignmentOverrides.keyFor(item) == preview.key)
                .firstOrNull;
          }
          if (detail == null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _preview == preview) {
                _closePreview(restoreFocus: !_searchFocus.hasFocus && !_selectionMode);
              }
            });
          }
        }
        final supportsPane =
            widePaneHost && widget.platformFilter == null && constraints.maxWidth >= 920;
        final horizontalPadding = math.max(
          TpTokens.pageHorizontalPadding,
          ((constraints.maxWidth - (detail == null ? 0 : 360)) - TpTokens.singleColumnMaxWidth) / 2,
        );

        Widget rows(List<Assignment> group, {bool roundTop = false}) {
          final indexes = {
            for (var i = 0; i < group.length; i++)
              ValueKey((service.identityEpoch, AssignmentOverrides.keyFor(group[i]))): i,
          };
          return SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final item = group[index];
                final key = AssignmentOverrides.keyFor(item);
                return _DeadlineCardEdge(
                  key: ValueKey((service.identityEpoch, key)),
                  top: roundTop && index == 0,
                  bottom: index == group.length - 1,
                  child: _buildItem(
                    context,
                    service,
                    item,
                    isLast: index == group.length - 1,
                    showInPane: supportsPane,
                  ),
                );
              },
              childCount: group.length,
              findChildIndexCallback: (key) => indexes[key],
            ),
          );
        }

        Widget groupCard(List<Widget> slivers) => DecoratedSliver(
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(TpTokens.radiusM),
                border: colors.border == Colors.transparent
                    ? null
                    : Border.all(color: colors.border, width: 0.75),
              ),
              sliver: SliverMainAxisGroup(slivers: slivers),
            );

        Widget collapsedGroup({
          required List<Assignment> group,
          required bool collapsed,
          required IconData icon,
          required Color color,
          required String label,
          required VoidCallback toggle,
          Color? actionColor,
        }) =>
            groupCard([
              SliverToBoxAdapter(
                child: _DeadlineCardEdge(
                  top: true,
                  bottom: collapsed,
                  child: _SectionToggleRow(
                    collapsed: collapsed,
                    leadingIcon: icon,
                    leadingColor: color,
                    actionColor: actionColor,
                    label: '$label (${group.length})',
                    onTap: () {
                      unawaited(AppHaptics.play(AppHaptics.selection));
                      toggle();
                    },
                  ),
                ),
              ),
              if (!collapsed) ...[
                const SliverToBoxAdapter(
                  child: TpDivider(height: 1),
                ),
                rows(group),
              ],
            ]);

        final slivers = <Widget>[
          if (searching)
            groups.single.isEmpty
                ? SliverToBoxAdapter(child: _buildEmptySearch())
                : groupCard([rows(groups.single, roundTop: true)])
          else ...[
            groupCard([
              SliverToBoxAdapter(
                child: Column(
                  key: const ValueKey('deadlines.upcoming-header'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        TpTokens.cardPaddingHorizontal,
                        TpTokens.cardPaddingVertical,
                        TpTokens.cardPaddingHorizontal,
                        TpTokens.space3,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    upcomingTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TpTypography.cardTitle(colors),
                                  ),
                                ),
                                const SizedBox(width: TpTokens.space2),
                                TpBadge(
                                  label: '${upcoming.length} 项',
                                  tone: upcoming.isEmpty ? TpBadgeTone.muted : TpBadgeTone.brand,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: TpTokens.space2),
                          Flexible(
                            flex: 0,
                            child: Text(
                              upcoming.isEmpty ? '今天 $todayShort' : '按紧迫度排序',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TpTypography.cardMeta(colors),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const TpDivider(height: 1),
                    if (upcoming.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: TpTokens.cardPaddingHorizontal,
                          vertical: TpTokens.space5,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '没有未完成的 $itemLabel',
                              style: TpTypography.itemMeta(colors).copyWith(
                                fontSize: 13.5,
                              ),
                            ),
                            if (!_showAssignments && !_showExams) ...[
                              const SizedBox(height: TpTokens.space2),
                              TpButton(
                                variant: TpButtonVariant.text,
                                size: TpButtonSize.small,
                                onPressed: _restoreAllVisibility,
                                label: '恢复显示全部',
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              if (upcoming.isNotEmpty) rows(upcoming),
            ]),
            if (overdue.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: TpTokens.sectionGap)),
              collapsedGroup(
                group: overdue,
                collapsed: _pastCollapsed,
                icon: TpIcons.deadlines,
                color: colors.dangerRed,
                actionColor: colors.dangerRed,
                label: '已逾期',
                toggle: () => setState(() => _pastCollapsed = !_pastCollapsed),
              ),
            ],
            if (completed.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: TpTokens.sectionGap)),
              collapsedGroup(
                group: completed,
                collapsed: _completedCollapsed,
                icon: TpIcons.checkCircle,
                color: colors.successGreen,
                label: '已完成',
                toggle: () => setState(() => _completedCollapsed = !_completedCollapsed),
              ),
            ],
          ],
        ];
        return Row(
          children: [
            Expanded(
              child: Focus(
                focusNode: _listFocus,
                canRequestFocus: isMacOs(),
                skipTraversal: true,
                onKeyEvent: (_, event) => _handleListKey(event, rowOrder),
                child: PageRefreshIndicator(
                  key: _listKey,
                  onRefresh: () => _refresh(service),
                  child: CustomScrollView(
                    controller: inheritPrimary ? null : _searchListController,
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          horizontalPadding,
                          TpTokens.space3,
                          horizontalPadding,
                          AppShellMetrics.bottomContentPaddingOf(context),
                        ),
                        sliver: SliverMainAxisGroup(slivers: slivers),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (detail != null)
              _DeadlineDetailPane(
                assignment: detail,
                identityEpoch: preview!.epoch,
                onClose: _closePreview,
              ),
          ],
        );
      },
    );
  }

  Widget _buildEmptySearch() {
    final hasHiddenKind = widget.platformFilter == null && (!_showAssignments || !_showExams);
    final hiddenHint = !hasHiddenKind
        ? null
        : (!_showAssignments && !_showExams)
            ? '当前已隐藏全部作业和考试。'
            : !_showExams
                ? '当前仅显示作业，已隐藏考试。'
                : '当前仅显示考试，已隐藏作业。';
    return TpStateCard.empty(
      icon: TpIcons.search,
      title: '没有匹配的截止事项',
      message: hiddenHint,
      primaryActionLabel: hasHiddenKind ? '恢复显示全部' : null,
      onPrimaryAction: hasHiddenKind ? _restoreAllVisibility : null,
      compact: true,
    );
  }

  void _closePreview({bool restoreFocus = true}) {
    final key = _preview?.key;
    if (key == null) return;
    setState(() => _preview = null);
    if (!restoreFocus) return;
    final row = _rowStates[key];
    if (row != null) {
      row.focus.requestFocus();
    } else if (_listFocus.context != null) {
      _listFocus.requestFocus();
    }
  }

  double? _rowOffset(_AssignmentRowState row) {
    final box = row.context.findRenderObject();
    if (box == null || !box.attached || box is! RenderBox || !box.hasSize) {
      return null;
    }
    return RenderAbstractViewport.maybeOf(box)?.getOffsetToReveal(box, 0).offset;
  }

  ({String key, double offset})? _firstVisibleRow(ScrollPosition position) {
    ({String key, double offset})? first;
    for (final entry in _rowStates.entries) {
      final offset = _rowOffset(entry.value);
      final box = entry.value.context.findRenderObject();
      if (offset == null ||
          box is! RenderBox ||
          offset + box.size.height <= position.pixels ||
          offset >= position.pixels + position.viewportDimension) {
        continue;
      }
      if (first == null || offset < first.offset) {
        first = (key: entry.key, offset: offset);
      }
    }
    return first;
  }

  ScrollPosition? get _listPosition {
    final context = _listKey.currentContext;
    final controller =
        context != null && PrimaryScrollController.shouldInherit(context, Axis.vertical)
            ? PrimaryScrollController.maybeOf(context)
            : _searchListController;
    return controller?.positions.lastOrNull;
  }

  void _rememberReadingPosition(List<String> order) {
    final query = _searchController.text.trim();
    final sameQuery = query == _previousQuery;
    _previousQuery = query;
    final previousOrder = _previousRowOrder;
    _previousRowOrder = order;
    if (!sameQuery || listEquals(previousOrder, order)) return;

    final position = _listPosition;
    if (position == null ||
        !position.hasContentDimensions ||
        position.isScrollingNotifier.value ||
        position.pixels <= position.minScrollExtent) {
      return;
    }
    final anchor = _firstVisibleRow(position);
    if (anchor == null || !order.contains(anchor.key)) return;
    final oldPixels = position.pixels;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _previousRowOrder != order ||
          _listPosition != position ||
          position.isScrollingNotifier.value ||
          position.pixels != oldPixels) {
        return;
      }
      final row = _rowStates[anchor.key];
      if (row == null) return;
      final offset = _rowOffset(row);
      if (offset == null) return;
      final delta = offset - anchor.offset;
      if (delta.abs() > 0.5) {
        position.jumpTo((oldPixels + delta)
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble(),);
      }
    });
  }

  KeyEventResult _handleListKey(KeyEvent event, List<String> order) {
    if (!isMacOs() ||
        _selectionMode ||
        order.isEmpty ||
        (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
      return KeyEventResult.ignored;
    }
    final direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowUp => -1,
      _ => 0,
    };
    if (direction == 0) return KeyEventResult.ignored;
    final focusedKey =
        _rowStates.entries.where((entry) => entry.value.focus.hasPrimaryFocus).firstOrNull?.key;
    if (focusedKey == null && !_listFocus.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    final position = _listPosition;
    final current = order
        .indexOf(focusedKey ?? (position == null ? '' : _firstVisibleRow(position)?.key ?? ''));
    final next = focusedKey == null
        ? math.max(0, current)
        : (current + direction).clamp(0, order.length - 1);
    _focusRow(order[next], direction);
    return KeyEventResult.handled;
  }

  void _focusRow(String key, int direction, {bool reveal = true}) {
    final row = _rowStates[key];
    if (row != null) {
      row.focus.requestFocus();
      if (reveal) {
        unawaited(Scrollable.ensureVisible(
          row.context,
          alignmentPolicy: direction > 0
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ),);
      }
      return;
    }
    final position = _listPosition;
    if (!reveal || position == null || !position.hasContentDimensions) return;
    final next = (position.pixels + direction * position.viewportDimension / 2)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (next == position.pixels) return;
    position.jumpTo(next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _listFocus.hasFocus) _focusRow(key, direction, reveal: false);
    });
  }

  Widget _buildItem(
    BuildContext context,
    AssignmentService service,
    Assignment a, {
    required bool isLast,
    required bool showInPane,
  }) {
    final key = AssignmentOverrides.keyFor(a);
    final epoch = service.identityEpoch;
    final selectionKey = _selectingReminders ? service.reminderKeyFor(a) : key;
    final selected = _selected.contains(selectionKey);
    final preview = (key: key, epoch: epoch);
    final previewed = showInPane && _preview == preview;
    final completed = service.isCompleted(a);
    final colors = context.tpColors;

    final row = _AssignmentRow(
      key: ValueKey(key),
      assignment: a,
      time: _rowTime,
      rowStates: _rowStates,
      previewed: previewed,
      completed: completed,
      showCompletionOverride: completed != a.submitted,
      selected: selected,
      selectionMode: _selectionMode && !_loadingReminders,
      showDivider: !isLast,
      onTap: _selectionMode
          ? () => _toggleSelection(selectionKey)
          : showInPane
              ? () {
                  _rowStates[key]?.focus.requestFocus();
                  setState(() => _preview = preview);
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || _preview != preview || !_listFocus.hasFocus) return;
                    _focusRow(key, 1);
                  });
                }
              : a is CustomDeadline && !isMacOs()
                  ? null
                  : () => unawaited(openDeadlineDetails(context, a)),
      onLongPress: _selectionMode ? null : () => _enterManageSelection(service, epoch, key: key),
      editAction:
          !_selectionMode && a.kind != DeadlineKind.exam ? DeadlineEditButton(assignment: a) : null,
      onQuickToggleComplete: isDesktop() && !_selectionMode
          ? () => unawaited(_toggleCompleted(context, service, a))
          : null,
      onQuickHide: isDesktop() && !_selectionMode
          ? () => unawaited(_onDismiss(context, service, a, key))
          : null,
    );

    final inner = _selectionMode
        ? row
        : SwipeableCard(
            borderRadius: BorderRadius.zero,
            bottomMargin: 0,
            startAction: SwipeAction(
              icon: completed ? TpIcons.close : TpIcons.checkCircle,
              label: completed ? '取消完成' : '标记完成',
              background: completed
                  ? colors.surfaceSubtle
                  : colors.successGreen
                      .withValues(alpha: colors.isDark ? 0.24 : 0.14),
              foreground: completed ? colors.textPrimary : colors.successGreen,
            ),
            endAction: SwipeAction(
              icon: TpIcons.delete,
              label: '删除',
              background:
                  colors.dangerRed.withValues(alpha: colors.isDark ? 0.24 : 0.14),
              foreground: colors.dangerRed,
            ),
            onStartSwipe: () => unawaited(_toggleCompleted(context, service, a)),
            onDismissed: () {
              if (service.identityEpoch == epoch) {
                unawaited(_onDismiss(context, service, a, key));
              }
            },
            child: row,
          );

    return Semantics(
      selected: showInPane ? previewed : null,
      child: isDesktop() && !_selectionMode
          ? GestureDetector(
              behavior: HitTestBehavior.opaque,
              onSecondaryTapUp: (details) => _showItemContextMenu(
                context,
                service,
                a,
                key,
                epoch,
                details.globalPosition,
              ),
              child: inner,
            )
          : inner,
    );
  }

  void _showItemContextMenu(
    BuildContext context,
    AssignmentService service,
    Assignment assignment,
    String key,
    int epoch,
    Offset position,
  ) {
    bool isCurrent() =>
        mounted &&
        context.mounted &&
        identical(_assignmentService, service) &&
        service.identityEpoch == epoch;
    if (!isCurrent()) return;
    final completed = service.isCompleted(assignment);
    final uri = Uri.tryParse(assignment.url ?? '');
    unawaited(
      showTgContextMenu(
        context: context,
        globalPosition: position,
        items: [
          if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http'))
            TgContextMenuItem(
              label: '在浏览器中打开',
              icon: TpIcons.externalLink,
              onSelected: () {
                if (isCurrent()) unawaited(_openInBrowser(uri));
              },
            ),
          TgContextMenuItem(
            label: completed ? '取消完成' : '标记完成',
            icon: completed ? TpIcons.refresh : TpIcons.checkCircle,
            onSelected: () {
              if (isCurrent()) {
              unawaited(_toggleCompleted(context, service, assignment, completed: !completed));
            }
            },
          ),
          TgContextMenuItem(
            label: '选择此事项',
            icon: TpIcons.selectAll,
            onSelected: () => _enterManageSelection(service, epoch, key: key),
          ),
          const TgContextMenuItem.divider(),
          TgContextMenuItem(
            label: '忽略此事项',
            icon: TpIcons.eyeOff,
            isDestructive: true,
            onSelected: () {
              if (isCurrent()) {
                unawaited(_onDismiss(context, service, assignment, key));
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _openInBrowser(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } on PlatformException {
      // Display the same feedback when the platform has no browser handler.
    }
    if (!mounted) return;
    showAdaptiveFeedback(
      context: context,
      message: '无法打开原网页，请重试',
      style: AdaptiveFeedbackStyle.error,
    );
  }

  Future<void> _toggleCompleted(
    BuildContext context,
    AssignmentService service,
    Assignment assignment, {
    bool? completed,
  }) async {
    try {
      if (completed == null) {
        await service.toggleCompleted(assignment);
      } else {
        await service.setCompleted(assignment, completed);
      }
    } catch (_) {
      if (!context.mounted) return;
      showAdaptiveFeedback(
        context: context,
        message: '更新完成状态失败，请重试',
        style: AdaptiveFeedbackStyle.error,
      );
    }
  }

  Future<void> _onDismiss(
    BuildContext context,
    AssignmentService service,
    Assignment a,
    String key,
  ) async {
    const undoWindow = Duration(seconds: 4);
    final epoch = service.identityEpoch;
    try {
      await service.hideBatch([a], epoch: epoch, reminderUndoWindow: undoWindow);
    } catch (_) {
      if (!context.mounted || service.identityEpoch != epoch) return;
      showAdaptiveFeedback(
        context: context,
        message: '无法忽略此事项，请重试',
        style: AdaptiveFeedbackStyle.error,
      );
      return;
    }
    if (!context.mounted || service.identityEpoch != epoch) return;
    showAdaptiveFeedback(
      context: context,
      message: '已忽略「${a.title}」',
      style: AdaptiveFeedbackStyle.info,
      duration: undoWindow,
      actionLabel: '撤销',
      onAction: () => unawaited(_restoreAfterHide(service, [key], epoch)),
    );
  }
}

class _SectionToggleRow extends StatelessWidget {
  const _SectionToggleRow({
    required this.collapsed,
    required this.leadingIcon,
    required this.leadingColor,
    required this.label,
    required this.onTap,
    this.actionColor,
  });

  final bool collapsed;
  final IconData leadingIcon;
  final Color leadingColor;
  final String label;
  final VoidCallback onTap;
  final Color? actionColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final trailingColor = actionColor ?? colors.textMuted;
    return TpRipple(
      onTap: onTap,
      color: colors.brand,
      rippleAlpha: 0.08,
      pressedScale: 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: TpTokens.cardPaddingHorizontal,
          vertical: TpTokens.space3,
        ),
        child: Row(
          children: [
            Icon(
              leadingIcon,
              size: TpTokens.iconS,
              color: leadingColor,
            ),
            const SizedBox(width: TpTokens.space2),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TpTypography.cardTitle(colors).copyWith(fontSize: 14),
              ),
            ),
            const SizedBox(width: TpTokens.space2),
            Text(
              collapsed ? '展开' : '收起',
              style: TpTypography.cardMeta(colors).copyWith(
                color: trailingColor,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(width: 2),
            AnimatedRotation(
              turns: collapsed ? 0.0 : 0.25,
              duration: appAnimationDuration(context, TgMotion.short),
              curve: TgMotion.easeOutQuint,
              child: Icon(
                TpIcons.chevronRight,
                size: TpTokens.iconS + 2,
                color: trailingColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlatformErrorsBanner extends StatefulWidget {
  const _PlatformErrorsBanner({required this.service, this.platformFilter});

  final AssignmentService service;
  final String? platformFilter;

  @override
  State<_PlatformErrorsBanner> createState() => _PlatformErrorsBannerState();
}

class _PlatformErrorsBannerState extends State<_PlatformErrorsBanner> {
  final Set<String> _retrying = <String>{};

  Future<void> _retryPlatform(String platform) async {
    if (!_retrying.add(platform)) return;
    setState(() {});
    try {
      await widget.service.fetchPlatform(platform);
    } finally {
      if (mounted) {
        setState(() => _retrying.remove(platform));
      } else {
        _retrying.remove(platform);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final filter = widget.platformFilter;
    final errors = widget.service.platformErrors.entries
        .where((entry) => filter == null || entry.key == filter);
    if (errors.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        TpTokens.pageHorizontalPadding,
        TpTokens.space2,
        TpTokens.pageHorizontalPadding,
        0,
      ),
      child: TpPageBody(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in errors)
              Padding(
                padding: const EdgeInsets.only(bottom: TpTokens.space2),
                child: () {
                  final retrying = _retrying.contains(entry.key);
                  final canRefresh = widget.service.canRefreshPlatform(entry.key);
                  final retryLabel =
                      '重试 ${entry.key == 'ecourse' ? 'E 云课堂' : entry.key}';
                  return TpBanner(
                    tone: TpBannerTone.danger,
                    icon: TpIcons.info,
                    message:
                        '${_formatPlatformLabel(entry.key)}：${entry.value}'
                        '${widget.service.hasCachedItemsFor(entry.key) ? '。正在显示上次同步的事项' : ''}',
                    actionLabel: retrying ? '正在重试…' : retryLabel,
                    onAction: canRefresh && !retrying
                        ? () => unawaited(_retryPlatform(entry.key))
                        : null,
                  );
                }(),
              ),
          ],
        ),
      ),
    );
  }
}

String _formatPlatformLabel(String platform) {
  return switch (platform.trim().toLowerCase()) {
    'blackboard' => 'Blackboard',
    'gradescope' => 'Gradescope',
    'hydro' => 'Hydro',
    'elearning' => 'eLearning',
    'ecourse' => 'E 云课堂',
    'egate' => 'eGate',
    'exam' || 'custom' || '' => '',
    final other => other[0].toUpperCase() + other.substring(1),
  };
}

String _formatExamDueText(ExamAssignment exam, String startShort) {
  final end = exam.lateDue;
  if (end == null || !end.isAfter(exam.due)) return startShort;
  final sameDay = exam.due.year == end.year &&
      exam.due.month == end.month &&
      exam.due.day == end.day;
  final endText = sameDay
      ? DateFormat('HH:mm').format(end)
      : DateFormat('MM/dd HH:mm').format(end);
  return '$startShort–$endText';
}

String _formatRemainingLabel(
  DateTime due,
  DateTime now, {
  bool late = false,
}) {
  final diff = due.difference(now);
  final prefix = late ? '迟交剩余 ' : '剩余 ';
  if (diff.isNegative || diff.inSeconds <= 0) {
    return '已逾期';
  }
  final days = diff.inDays;
  final remHours = diff.inHours % 24;
  if (days >= 3) {
    return '$prefix$days 天';
  }
  if (days >= 1) {
    return remHours > 0 ? '$prefix$days 天 $remHours 小时' : '$prefix$days 天';
  }
  if (diff.inMinutes < 1) {
    return '$prefix不到 1 分钟';
  }
  final hours = diff.inHours.toString().padLeft(2, '0');
  final minutes = (diff.inMinutes % 60).toString().padLeft(2, '0');
  return '$prefix$hours:$minutes';
}

String _formatOverdueLabel(DateTime due, DateTime now) {
  final diff = now.difference(due);
  if (diff.inDays >= 1) {
    return '已逾期 ${diff.inDays} 天';
  }
  if (diff.inHours >= 1) {
    return '已逾期 ${diff.inHours} 小时';
  }
  return '已逾期';
}

class _DeadlineCardEdge extends StatelessWidget {
  const _DeadlineCardEdge({
    super.key,
    required this.top,
    required this.bottom,
    required this.child,
  });

  final bool top;
  final bool bottom;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!top && !bottom) return child;
    const radius = Radius.circular(TpTokens.radiusM);
    return ClipRRect(
      borderRadius: BorderRadius.vertical(
        top: top ? radius : Radius.zero,
        bottom: bottom ? radius : Radius.zero,
      ),
      child: child,
    );
  }
}

class _DeadlineDetailPane extends StatelessWidget {
  const _DeadlineDetailPane({
    required this.assignment,
    required this.identityEpoch,
    required this.onClose,
  });

  final Assignment assignment;
  final int identityEpoch;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return SizedBox(
      key: const ValueKey('deadlines.detail-pane'),
      width: 360,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(left: BorderSide(color: colors.divider)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(
                end: TpTokens.space3,
                top: TpTokens.space2,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TpIconButton(
                  tooltip: '关闭详情',
                  onPressed: onClose,
                  icon: TpIcons.close,
                ),
              ),
            ),
            Expanded(
              child: DeadlineDetailsContent(
                key: ValueKey(AssignmentOverrides.keyFor(assignment)),
                assignment: assignment,
                identityEpoch: identityEpoch,
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
                stackActions: true,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AssignmentRow extends StatefulWidget {
  final Assignment assignment;
  final ValueListenable<DateTime> time;
  final Map<String, _AssignmentRowState> rowStates;
  final bool previewed;
  final bool completed;
  final bool showCompletionOverride;
  final bool selected;
  final bool selectionMode;
  final bool showDivider;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget? editAction;
  final VoidCallback? onQuickToggleComplete;
  final VoidCallback? onQuickHide;

  const _AssignmentRow({
    super.key,
    required this.assignment,
    required this.time,
    required this.rowStates,
    required this.previewed,
    required this.completed,
    required this.showCompletionOverride,
    required this.selected,
    required this.selectionMode,
    required this.showDivider,
    required this.onTap,
    required this.onLongPress,
    this.editAction,
    this.onQuickToggleComplete,
    this.onQuickHide,
  });

  @override
  State<_AssignmentRow> createState() => _AssignmentRowState();
}

class _AssignmentRowState extends State<_AssignmentRow> {
  // End padding for the countdown and more button on touch layouts.
  static const double _editRowEndPadding = TpTokens.space2;
  static const double _selectionIconSize = TpTokens.iconM - 1;
  static const double _selectionIconGap = 10;
  static const double _desktopQuickActionSize = 16;
  static const double _desktopQuickActionsGap = 6;

  bool _hovered = false;
  bool _focused = false;
  final focus = FocusNode(debugLabel: 'Deadline row');

  @override
  void initState() {
    super.initState();
    widget.rowStates[AssignmentOverrides.keyFor(widget.assignment)] = this;
  }

  @override
  void dispose() {
    final key = AssignmentOverrides.keyFor(widget.assignment);
    if (identical(widget.rowStates[key], this)) widget.rowStates.remove(key);
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<DateTime>(
        valueListenable: widget.time,
        builder: (context, now, _) => _buildRow(context, now),
      );

  Widget _buildRow(BuildContext context, DateTime now) {
    final assignment = widget.assignment;
    final completed = widget.completed;
    final selected = widget.selected;
    final highlighted = selected || widget.previewed;
    final colors = context.tpColors;
    final exam = assignment is ExamAssignment ? assignment : null;
    final isExamInProgress = exam != null && exam.isInProgressAt(now);
    final lateDue = assignment.effectiveLateDue;
    final finalDue = assignment.effectiveDue;
    final isPast = assignment.canBeOverdue && finalDue.isBefore(now);
    final isLateWindow = !completed &&
        lateDue != null &&
        assignment.due.isBefore(now) &&
        !isPast;

    final displayDue = isLateWindow ? lateDue : assignment.due;
    final remaining = displayDue.difference(now);
    final needsAttention = isPast || isLateWindow || isExamInProgress;
    final urgency = DeadlineUrgency.fromRemaining(
      remaining,
      needsAttention: needsAttention,
    );
    final isCalm = !completed && urgency == DeadlineUrgency.scheduled;
    final dueShort = DateFormat('MM/dd HH:mm').format(displayDue);

    final subtitle = switch (assignment) {
      ExamAssignment(:final location) => location.trim(),
      CustomDeadline(:final course, :final location) => [
          if (course.isNotEmpty) course,
          if (location.isNotEmpty) location,
        ].join(' · '),
      _ => assignment.course.trim(),
    };
    final notes = assignment.notes.trim();

    final urgencyColor = completed ? colors.successGreen : urgency.color(colors);
    final countdownColor = isCalm ? colors.textMuted : urgencyColor;
    final progress = completed || needsAttention ? 1.0 : deadlineUrgencyProgress(remaining);

    final score = assignment.score;
    final completionLabel = switch (assignment) {
      CustomDeadline() => '已完成',
      Assignment(graded: true) =>
        score == null ? 'Graded' : 'Graded ${score.replaceAll(' / ', '/')}',
      Assignment(submitted: true) => 'Submitted',
      _ => '已完成',
    };

    final platformLabel = _formatPlatformLabel(assignment.platform);
    final metaLeft = switch (assignment) {
      CustomDeadline() => subtitle,
      ExamAssignment() => [
          if (subtitle.isNotEmpty) subtitle,
          if (assignment.course.isNotEmpty &&
              assignment.course.trim() != assignment.title.trim())
            assignment.course.trim(),
        ].join(' · '),
      _ => [
          if (!completed && assignment.submitted) completionLabel,
          if (subtitle.isNotEmpty) subtitle,
          if (platformLabel.isNotEmpty) platformLabel,
          if (lateDue != null && !isLateWindow && !completed) '支持迟交',
        ].join(' · '),
    };

    final dueText = exam != null
        ? _formatExamDueText(exam, dueShort)
        : isLateWindow
            ? '迟交截止 $dueShort'
            : (isPast && !completed ? '原截止 $dueShort' : '$dueShort 截止');

    final showQuickActions =
        widget.onQuickToggleComplete != null || widget.onQuickHide != null;
    final desktop = isDesktop();
    final canEdit = assignment.kind != DeadlineKind.exam;
    final editButtonHeight = desktop
        ? DeadlineEditButton.desktopSize
        : DeadlineEditButton.mobileSize;
    final desktopActionsWidth = (canEdit ? DeadlineEditButton.desktopSize : 0) +
        2 * _desktopQuickActionSize +
        _desktopQuickActionsGap;
    final selectionIconWidth =
        widget.selectionMode ? _selectionIconSize + _selectionIconGap : 0.0;
    // Keep wrapped titles the same width when desktop actions are hidden.
    final titleEndGap = desktop && !showQuickActions
        ? TpTokens.space3 + desktopActionsWidth - selectionIconWidth
        : TpTokens.space2;
    final headerEndPadding = !desktop && widget.editAction != null
        ? _editRowEndPadding
        : TpTokens.cardPaddingHorizontal;

    final Widget countdownWidget = completed
        ? Row(
            key: const ValueKey('completed'),
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                TpIcons.checkCircle,
                size: 13,
                color: colors.successGreen,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  completionLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TpTypography.badge(colors.successGreen),
                ),
              ),
            ],
          )
        : (isExamInProgress
            ? Text(
                '考试中',
                key: const ValueKey('in_progress'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TpTypography.badge(colors.dangerRed),
              )
            : (isPast
                ? Text(
                    _formatOverdueLabel(finalDue, now),
                    key: const ValueKey('overdue'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TpTypography.badge(colors.dangerRed),
                  )
                : (isLateWindow
                    ? Text(
                        _formatRemainingLabel(lateDue, now, late: true),
                        key: const ValueKey('late_remain'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TpTypography.badge(colors.dangerRed),
                      )
                    : Text(
                        _formatRemainingLabel(assignment.due, now),
                        key: const ValueKey('remain'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TpTypography.badge(countdownColor).copyWith(
                          fontSize: 12,
                          fontWeight:
                              isCalm ? FontWeight.w500 : FontWeight.w600,
                        ),
                      ))));

    return MouseRegion(
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: FocusableActionDetector(
        focusNode: focus,
        enabled: widget.onTap != null,
        onShowFocusHighlight: (focused) {
          if (_focused != focused) setState(() => _focused = focused);
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap?.call();
              return null;
            },
          ),
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
            onInvoke: (_) {
              widget.onTap?.call();
              return null;
            },
          ),
        },
        child: ColoredBox(
          color: highlighted
              ? colors.opaqueBrandContainer
              : (_focused ? colors.brandSoft : colors.surface),
          child: TpRipple(
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            color: colors.brand,
            rippleAlpha: 0.08,
            pressedScale: 1,
            child: DecoratedBox(
              decoration: highlighted
                  ? BoxDecoration(
                      border: Border(
                        left: BorderSide(color: colors.brand, width: 3),
                      ),
                    )
                  : const BoxDecoration(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      TpTokens.cardPaddingHorizontal,
                      11,
                      0,
                      11,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Row 1: Title + Urgency Countdown + subtle desktop quick actions.
                        // Exactly ONE flex child (Expanded on the left) guarantees
                        // countdown & actions are always pinned flush to the right edge.
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            SizedBox(
                              height: canEdit ? editButtonHeight : _selectionIconSize,
                            ),
                            if (widget.selectionMode) ...[
                              Icon(
                                selected
                                    ? TpIcons.checkCircle
                                    : TpIcons.circle,
                                size: _selectionIconSize,
                                color:
                                    selected ? colors.brandInk : colors.textMuted,
                              ),
                              const SizedBox(width: _selectionIconGap),
                            ],
                            Expanded(
                              child: Row(
                                children: [
                                  if (assignment.kind == DeadlineKind.exam) ...[
                                    const Flexible(
                                      flex: 0,
                                      child: TpBadge(
                                        label: '考试',
                                        tone: TpBadgeTone.danger,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                  ] else if (assignment.kind ==
                                      DeadlineKind.custom) ...[
                                    const Flexible(
                                      flex: 0,
                                      child: TpBadge(
                                        label: '自定义',
                                        tone: TpBadgeTone.info,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Flexible(
                                    child: Text(
                                      assignment.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          TpTypography.itemTitle(colors).copyWith(
                                        fontSize: 14.5,
                                        height: 1.3,
                                        color: completed
                                            ? colors.textSecondary
                                            : colors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  if (widget.showCompletionOverride) ...[
                                    const SizedBox(width: 5),
                                    TpTooltip(
                                      message: '本地标记',
                                      child: Icon(
                                        TpIcons.edit,
                                        size: 12,
                                        color: colors.brandInk,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            SizedBox(width: titleEndGap),
                            Flexible(
                              flex: 0,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: completed ? 192 : (desktop ? 180 : 112),
                                ),
                                child: AnimatedSwitcher(
                                  duration: appAnimationDuration(
                                    context,
                                    const Duration(milliseconds: 240),
                                  ),
                                  switchInCurve: appAnimationCurve(
                                    Curves.easeOutCubic,
                                    iosCurve: Curves.easeOut,
                                  ),
                                  switchOutCurve: appAnimationCurve(
                                    Curves.easeInCubic,
                                    iosCurve: Curves.easeIn,
                                  ),
                                  transitionBuilder: (child, animation) =>
                                      FadeTransition(
                                    opacity: animation,
                                    child: child,
                                  ),
                                  child: countdownWidget,
                                ),
                              ),
                            ),
                            if (widget.editAction case final action?) action,
                            if (showQuickActions) ...[
                              const SizedBox(width: _desktopQuickActionsGap),
                              AnimatedOpacity(
                                opacity: _hovered ? 1.0 : 0.42,
                                duration: appAnimationDuration(
                                  context,
                                  const Duration(milliseconds: 140),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: TpTokens.space1,
                                  children: [
                                    if (widget.onQuickToggleComplete != null)
                                      TpIconButton(
                                        icon: completed
                                            ? TpIcons.close
                                            : TpIcons.checkCircle,
                                        size: _desktopQuickActionSize,
                                        iconSize: 15,
                                        color: completed
                                            ? colors.textMuted
                                            : colors.successGreen,
                                        tooltip: completed ? '取消完成' : '标记完成',
                                        onPressed: widget.onQuickToggleComplete,
                                      ),
                                    if (widget.onQuickHide != null)
                                      TpIconButton(
                                        icon: TpIcons.delete,
                                        size: _desktopQuickActionSize,
                                        iconSize: 15,
                                        color: colors.textMuted,
                                        tooltip: '忽略',
                                        onPressed: widget.onQuickHide,
                                      ),
                                  ],
                                ),
                              ),
                            ],
                            SizedBox(width: headerEndPadding),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Padding(
                          padding: const EdgeInsetsDirectional.only(
                            end: TpTokens.cardPaddingHorizontal,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Row 2: Single subtle metadata line (course · platform | due time).
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Text(
                                      metaLeft.isNotEmpty
                                          ? metaLeft
                                          : (assignment is CustomDeadline
                                              ? '自定义截止事项'
                                              : '截止事项'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TpTypography.itemMeta(colors).copyWith(
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: TpTokens.space2),
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: desktop ? 240 : 156,
                                    ),
                                    child: Text(
                                      dueText,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.end,
                                      style: TpTypography.itemMeta(colors).copyWith(
                                        fontSize: 11.5,
                                        color: !completed && (isPast || isLateWindow)
                                            ? colors.dangerRed
                                            : colors.textMuted,
                                        fontWeight:
                                            !completed && (isPast || isLateWindow)
                                                ? FontWeight.w500
                                                : FontWeight.w400,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (notes.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  notes,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TpTypography.itemMeta(colors).copyWith(
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                              const SizedBox(height: TpTokens.space2),
                              // Row 3: Thin rounded urgency progress bar.
                              TpProgressBar(
                                progress: progress,
                                color: completed
                                    ? urgencyColor.withValues(alpha: 0.45)
                                    : urgencyColor,
                                height: TpTokens.progressBarHeight,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.showDivider)
                    const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: TpTokens.cardPaddingHorizontal,
                      ),
                      child: TpDivider(height: 1),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 1:1 skeleton mirroring the loaded Deadlines list:
/// 1) Grouped "即将截止" [TpCard] with its title + count pill + sort hint
///    header, full-width divider, and 4 [_AssignmentRow]-isomorphic rows
///    (same vertical padding, action-aligned title + urgency countdown row,
///    course/platform + due-time metadata row, 3dp urgency progress bar, and
///    inset row dividers).
/// 2) Collapsed section card matching [_SectionToggleRow].
class _AssignmentsListSkeleton extends StatelessWidget {
  const _AssignmentsListSkeleton();

  // (titleFactor, countdownWidth, metaFactor, dueWidth)
  static const List<(double, double, double, double)> _rows = [
    (0.66, 62, 0.56, 86),
    (0.54, 54, 0.48, 84),
    (0.72, 58, 0.62, 86),
    (0.48, 50, 0.44, 84),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final rowHeaderHeight = isDesktop()
        ? DeadlineEditButton.desktopSize
        : DeadlineEditButton.mobileSize;

    return TpEnsureSkeletonScope(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    TpTokens.cardPaddingHorizontal,
                    TpTokens.cardPaddingVertical,
                    TpTokens.cardPaddingHorizontal,
                    TpTokens.space3,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            TpSkeletonText(
                              style: TpTypography.cardTitle(colors),
                              width: 64,
                            ),
                            const SizedBox(width: TpTokens.space2),
                            const TpSkeleton.pill(width: 42, height: 20),
                          ],
                        ),
                      ),
                      const SizedBox(width: TpTokens.space2),
                      TpSkeletonText(
                        style: TpTypography.cardMeta(colors),
                        width: 68,
                        alignment: Alignment.centerRight,
                      ),
                    ],
                  ),
                ),
                const TpDivider(height: 1),
                for (var i = 0; i < _rows.length; i++) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: TpTokens.cardPaddingHorizontal,
                      vertical: 11,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            SizedBox(height: rowHeaderHeight),
                            Expanded(
                              child: TpSkeletonText(
                                style: TpTypography.itemTitle(colors).copyWith(
                                  fontSize: 14.5,
                                  height: 1.3,
                                ),
                                widthFactor: _rows[i].$1,
                              ),
                            ),
                            const SizedBox(width: TpTokens.space2),
                            TpSkeletonText(
                              style: TpTypography.badge(colors.textMuted)
                                  .copyWith(fontSize: 12),
                              width: _rows[i].$2,
                              alignment: Alignment.centerRight,
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: TpSkeletonText(
                                style: TpTypography.itemMeta(colors).copyWith(
                                  fontSize: 12,
                                ),
                                widthFactor: _rows[i].$3,
                              ),
                            ),
                            const SizedBox(width: TpTokens.space2),
                            TpSkeletonText(
                              style: TpTypography.itemMeta(colors).copyWith(
                                fontSize: 11.5,
                              ),
                              width: _rows[i].$4,
                              alignment: Alignment.centerRight,
                            ),
                          ],
                        ),
                        const SizedBox(height: TpTokens.space2),
                        const TpSkeleton(
                          width: double.infinity,
                          height: TpTokens.progressBarHeight,
                          borderRadius: TpTokens.radiusBar,
                        ),
                      ],
                    ),
                  ),
                  if (i < _rows.length - 1)
                    const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: TpTokens.cardPaddingHorizontal,
                      ),
                      child: TpDivider(height: 1),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: TpTokens.sectionGap),
          TpCard(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: TpTokens.cardPaddingHorizontal,
                vertical: TpTokens.space3,
              ),
              child: Row(
                children: [
                  const TpSkeleton.circle(size: TpTokens.iconS),
                  const SizedBox(width: TpTokens.space2),
                  Expanded(
                    child: TpSkeletonText(
                      style: TpTypography.cardTitle(colors).copyWith(
                        fontSize: 14,
                      ),
                      width: 84,
                    ),
                  ),
                  const SizedBox(width: TpTokens.space2),
                  TpSkeletonText(
                    style: TpTypography.cardMeta(colors),
                    width: 28,
                    alignment: Alignment.centerRight,
                  ),
                  const SizedBox(width: 2),
                  const TpSkeleton(
                    width: TpTokens.iconS + 2,
                    height: TpTokens.iconS + 2,
                    borderRadius: TpTokens.radiusXs,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
