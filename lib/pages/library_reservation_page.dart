import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../components/components.dart';
import '../services/auth_service.dart';
import '../services/library_reservation_service.dart';
import '../services/library_sign_in_reminder_service.dart';
import '../services/service_provider.dart';
import '../services/third_party_auth_service.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_alert_dialog.dart';
import '../widgets/adaptive_button.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_segmented_control.dart';
import '../widgets/adaptive_select.dart';
import '../widgets/adaptive_switch.dart';
import '../widgets/adaptive_text_field_group.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/campus_prerequisite_view.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import '../widgets/library_reservation_timeline.dart';
import '../widgets/page_refresh.dart';
import 'library_reservation_records_page.dart';

class LibraryReservationPage extends StatefulWidget {
  const LibraryReservationPage({
    super.key,
    this.initialType = LibrarySpaceType.discussion,
    this.service,
  });

  final LibrarySpaceType initialType;
  final LibraryReservationService? service;

  @override
  State<LibraryReservationPage> createState() => _LibraryReservationPageState();
}

class _LibraryReservationPageState extends State<LibraryReservationPage> {
  LibraryReservationService? _service;
  LibrarySignInReminderService? _reminders;
  bool _ownsService = false;
  AuthService? _auth;
  ThirdPartyAuthService? _thirdPartyAuth;
  String _identityKey = '';
  late LibrarySpaceType _type;
  late DateTime _date;
  DateTime? _endDate;
  LibraryAvailability? _availability;
  LibraryRoom? _room;
  int? _start;
  int? _end;
  bool _continuous = false;
  bool _choosingEnd = false;
  bool _loading = true;
  bool _submitting = false;
  String? _error;
  int _request = 0;
  Route<dynamic>? _bookingDialog;
  final _timelineOffset = ValueNotifier<double>(0);

  bool get _compactTimeline => MediaQuery.sizeOf(context).shortestSide < 600;

  @override
  void initState() {
    super.initState();
    _type = widget.initialType;
    _date = _day(
      widget.service?.currentCampusTime ?? LibraryReservationService.campusNow,
    );
  }

  bool get _isReady {
    final auth = _auth;
    final tpAuth = _thirdPartyAuth;
    if (auth == null || tpAuth == null) return widget.service != null;
    return auth.isLoggedIn && tpAuth.hasIdsBinding;
  }

  String _computeIdentityKey() {
    if (_auth == null || _thirdPartyAuth == null) {
      return widget.service == null ? '' : 'injected';
    }
    if (!_isReady) return '';
    final userId = _auth?.session?.userId ?? '';
    final ids = _thirdPartyAuth?.idsAccount;
    final credentialId = ids?.raw['idsCredentialId']?.toString() ?? '';
    return '$userId|${ids?.account}|${ids?.boundAt.toIso8601String()}|$credentialId';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_service != null) return;
    final services =
        context.dependOnInheritedWidgetOfExactType<ServiceProvider>();
    _auth = services?.authService;
    _thirdPartyAuth = services?.thirdPartyAuthService;
    _reminders = services?.librarySignInReminderService;
    _auth?.addListener(_onIdentityChanged);
    _thirdPartyAuth?.addListener(_onIdentityChanged);
    _thirdPartyAuth?.idsNode.addListener(_onIdentityChanged);

    if (widget.service != null) {
      _service = widget.service;
      _ownsService = false;
    } else if (_thirdPartyAuth != null) {
      _service =
          _reminders?.reservations ?? LibraryReservationService(_thirdPartyAuth!, auth: _auth);
      _ownsService = _reminders == null;
    }
    _date = _day(
      _service?.currentCampusTime ?? LibraryReservationService.campusNow,
    );
    _identityKey = _computeIdentityKey();
    if (_isReady && _service != null) {
      unawaited(_load());
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _auth?.removeListener(_onIdentityChanged);
    _thirdPartyAuth?.removeListener(_onIdentityChanged);
    _thirdPartyAuth?.idsNode.removeListener(_onIdentityChanged);
    if (_ownsService) _service?.close();
    _timelineOffset.dispose();
    super.dispose();
  }

  void _onIdentityChanged() {
    if (!mounted) return;
    final nextKey = _computeIdentityKey();
    if (nextKey == _identityKey) return;
    final dialog = _bookingDialog;
    if (dialog != null && dialog.isActive) {
      dialog.navigator?.removeRoute(dialog);
    }
    _identityKey = nextKey;
    _request++;
    setState(() {
      _submitting = false;
      _availability = null;
      _room = null;
      _start = null;
      _end = null;
      _error = null;
      _loading = nextKey.isNotEmpty;
    });
    if (nextKey.isNotEmpty && _service != null) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    if (!_isReady || _service == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _availability = null;
          _room = null;
          _start = null;
          _end = null;
          _error = null;
        });
      }
      return;
    }
    final expectedKey = _identityKey;
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
      _room = null;
      _start = null;
      _end = null;
    });
    try {
      final availability = await _service!.load(
        _type,
        _date,
        through: _continuous ? _endDate : null,
      );
      if (!mounted || request != _request || _identityKey != expectedKey) {
        return;
      }
      setState(() {
        _availability = availability;
        _loading = false;
        if (_type == LibrarySpaceType.study && _continuous) {
          _endDate ??= _date;
        }
      });
    } catch (error) {
      if (!mounted || request != _request || _identityKey != expectedKey) {
        return;
      }
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  void _openRecords() {
    if (_service == null || !_isReady) return;
    final expectedKey = _identityKey;
    unawaited(
      pushAdaptivePage<void>(
        context,
        builder: (_) => LibraryReservationRecordsPage(
          service: _service!,
          onCancelled: () {
            if (mounted && _isReady && _identityKey == expectedKey) {
              unawaited(_load());
            }
          },
        ),
      ),
    );
  }

  void _selectDate(DateTime day) {
    if (_continuous && _choosingEnd) {
      if (day.isBefore(_date) || day == _endDate) return;
      setState(() => _endDate = day);
    } else {
      if (day == _date) return;
      setState(() {
        _date = day;
        if (_endDate?.isBefore(day) ?? false) _endDate = day;
      });
    }
    unawaited(_load());
  }

  List<int> _endsFor(
    LibraryAvailability availability,
    LibraryRoom room,
    int start,
  ) {
    final latest = availability.latestEnd(room, start);
    return [
      for (var end = start + availability.stepMinutes;
          end <= latest;
          end += availability.stepMinutes)
        if (end - start >= availability.minMinutes) end,
    ];
  }

  bool _roomSelectable(LibraryRoom room) {
    if (room.disabled) return false;
    final availability = _availability!;
    if (!_continuous) return availability.startTimes(room).isNotEmpty;
    for (var slot = availability.openStart;
        slot < availability.openEnd;
        slot += availability.stepMinutes) {
      if (availability.statusAt(room, slot) != LibrarySlotStatus.available) {
        return false;
      }
    }
    return true;
  }

  Future<void> _confirm() async {
    final availability = _availability;
    final room = _room;
    final start = _start;
    final end = _end;
    if (availability == null ||
        room == null ||
        start == null ||
        end == null ||
        _submitting ||
        !_isReady ||
        _service == null) {
      return;
    }
    final expectedKey = _identityKey;
    final today = _day(_service!.currentCampusTime);
    final last = today.add(Duration(days: availability.cycleDays - 1));
    final finalDate = _continuous ? (_endDate ?? _date) : _date;
    final validSelection = _continuous
        ? _roomSelectable(room) &&
            start == availability.openStart &&
            end == availability.openEnd
        : availability.startTimes(room).contains(start) &&
            end >= start + availability.minMinutes &&
            end <= availability.latestEnd(room, start) &&
            (end - start) % availability.stepMinutes == 0;
    if (_date.isBefore(today) ||
        _date.isAfter(last) ||
        finalDate.isBefore(_date) ||
        finalDate.isAfter(last) ||
        !validSelection) {
      showAdaptiveFeedback(
        context: context,
        message: '预约日期或时段已失效，请重新选择',
        style: AdaptiveFeedbackStyle.error,
      );
      return;
    }
    final type = _type;
    final continuous = _continuous;
    final dates = continuous ? _days(_date, _endDate ?? _date) : [_date];
    setState(() => _submitting = true);
    try {
      final policy = await _service!.bookingPolicy(type);
      if (!mounted || !_isReady || _identityKey != expectedKey) return;
      final details = type == LibrarySpaceType.discussion
          ? await _discussionDetails(expectedKey)
          : const _DiscussionDetails();
      if (details == null ||
          !mounted ||
          !_isReady ||
          _identityKey != expectedKey) {
        return;
      }
      final remainingViolations = policy.remainingViolations;
      final confirmed = await showAdaptiveAlertDialog<bool>(
        context: context,
        title: '确认预约',
        message: [
          '${type.label} · ${room.name}',
          '${_dateLabel(dates.first)}'
              '${dates.length > 1 ? ' 至 ${_dateLabel(dates.last)}' : ''}',
          '${_time(start)}–${_time(end)}',
          if (policy.violations > 0) '该类空间已有 ${policy.violations} 次违约记录。',
          if (policy.violations > 0 &&
              remainingViolations != null &&
              remainingViolations > 0)
            '再发生 $remainingViolations 次违约可能影响预约。',
        ].join('\n'),
        actions: const [
          AdaptiveAlertAction(label: '取消', value: false),
          AdaptiveAlertAction(label: '提交预约', value: true, isDefault: true),
        ],
      );
      if (confirmed != true ||
          !mounted ||
          !_isReady ||
          _identityKey != expectedKey) {
        return;
      }
      await _service!.book(
        type: type,
        room: room,
        dates: dates,
        start: start,
        end: end,
        continuous: continuous,
        acknowledgedViolations: policy.violations,
        meetingType: details.meetingType,
        topic: details.topic,
        participants: details.participants,
      );
      if (_reminders?.enabled ?? false) {
        unawaited(_reminders?.synchronize(force: true));
      }
      if (!mounted || !_isReady || _identityKey != expectedKey) return;
      showAdaptiveFeedback(
        context: context,
        message: '预约成功',
        style: AdaptiveFeedbackStyle.success,
      );
      await _load();
    } catch (error) {
      if (!mounted || !_isReady || _identityKey != expectedKey) return;
      showAdaptiveFeedback(
        context: context,
        message: error.toString(),
        style: AdaptiveFeedbackStyle.error,
      );
    } finally {
      if (mounted && _identityKey == expectedKey) {
        setState(() => _submitting = false);
      }
    }
  }

  Future<_DiscussionDetails?> _discussionDetails(String expectedKey) async {
    final options = await _service!.discussionOptions();
    if (!mounted || !_isReady || _identityKey != expectedKey) return null;
    return _showBookingDialog<_DiscussionDetails>(
      (_) => _DiscussionDialog(
        service: _service!,
        types: options.types,
        topics: options.topics,
      ),
    );
  }

  Future<T?> _showBookingDialog<T>(WidgetBuilder builder) async {
    final route = DialogRoute<T>(context: context, builder: builder);
    _bookingDialog = route;
    try {
      return await Navigator.of(context).push(route);
    } finally {
      _bookingDialog = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final topInset = AdaptiveNavigationScaffold.contentTopInsetOf(
      context,
      extra: TpTokens.space3,
    );
    final canBook =
        _isReady && _room != null && _start != null && _end != null;
    final canOpenRecords = !_submitting && _isReady && _service != null;
    final canRefresh = !_submitting && !_loading && _isReady;

    return Scaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar:
          AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: '图书馆预约',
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
              id: 'refresh',
              sfSymbol: 'arrow.clockwise',
              accessibilityLabel: '刷新可用时段',
              enabled: canRefresh,
              placementGroup: 'trailing-main',
            ),
            IosNativeNavigationBarItem(
              id: 'records',
              title: '我的预约',
              enabled: canOpenRecords,
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') unawaited(maybePopAdaptivePage<void>(context));
            if (id == 'refresh' && canRefresh) unawaited(_load());
            if (id == 'records' && canOpenRecords) _openRecords();
          },
        ),
        material: () => BlurredAppBar(
          title: const Text('图书馆预约'),
          actions: [
            PageRefreshButton(
              onRefresh: _load,
              enabled: !_submitting && _isReady,
              refreshing: _loading,
            ),
            if (_auth == null || _auth!.isLoggedIn)
              TpButton(
                variant: TpButtonVariant.text,
                size: TpButtonSize.small,
                onPressed: canOpenRecords ? _openRecords : null,
                label: '我的预约',
              ),
            const SizedBox(width: TpTokens.space1),
          ],
        ),
      ),
      body: !_isReady
          ? Padding(
              padding: EdgeInsets.only(top: topInset),
              child: const CampusPrerequisiteView(
                icon: TpIcons.library,
                title: '图书馆预约',
              ),
            )
          : ScrollConfiguration(
              behavior: ScrollConfiguration.of(context)
                  .copyWith(scrollbars: false),
              child: PageRefreshIndicator(
                onRefresh: _load,
                child: _buildScrollBody(context, topInset),
              ),
            ),
      bottomNavigationBar: canBook ? _bookingFooter(context) : null,
    );
  }

  Widget _buildScrollBody(BuildContext context, double topInset) {
    final colors = context.tpColors;
    final availability = _availability;
    final bottomPadding = _end == null
        ? MediaQuery.paddingOf(context).bottom + TpTokens.space5
        : TpTokens.space5;

    final rooms = availability?.rooms ?? const <LibraryRoom>[];
    final anySelectable =
        availability != null && rooms.isNotEmpty && rooms.any(_roomSelectable);

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            TpTokens.pageHorizontalPadding,
            topInset,
            TpTokens.pageHorizontalPadding,
            TpTokens.space3,
          ),
          sliver: SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1040),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AdaptiveSegmentedControl(
                      value: _type.index,
                      enabled: !_submitting,
                      segments: [
                        for (final type in LibrarySpaceType.values) type.label,
                      ],
                      onChanged: (index) {
                        final type = LibrarySpaceType.values[index];
                        if (_type == type) return;
                        setState(() {
                          _type = type;
                          _availability = null;
                          _continuous = false;
                          _choosingEnd = false;
                          _endDate = null;
                        });
                        unawaited(_load());
                      },
                    ),
                    if (_type == LibrarySpaceType.study) ...[
                      const SizedBox(height: TpTokens.sectionGap),
                      TpCard(
                        child: AdaptiveSwitchRow(
                          title: '连续整天预约',
                          subtitle: '只显示所选日期共同可用的时段',
                          value: _continuous,
                          enabled: availability != null && !_submitting,
                          onChanged: (value) {
                            setState(() {
                              _continuous = value;
                              _choosingEnd = false;
                              _endDate = value ? _date : null;
                            });
                            unawaited(_load());
                          },
                        ),
                      ),
                    ],
                    if (availability != null) ...[
                      const SizedBox(height: TpTokens.sectionGap),
                      if (_continuous) ...[
                        AdaptiveSegmentedControl(
                          value: _choosingEnd ? 1 : 0,
                          enabled: !_submitting,
                          segments: [
                            '开始 ${_date.month}/${_date.day}',
                            '结束 ${(_endDate ?? _date).month}/${(_endDate ?? _date).day}',
                          ],
                          onChanged: (index) =>
                              setState(() => _choosingEnd = index == 1),
                        ),
                        const SizedBox(height: TpTokens.space2),
                      ],
                      _dateStrip(context, availability),
                      const SizedBox(height: TpTokens.space3),
                      const LibraryReservationLegend(),
                      if (_compactTimeline) ...[
                        const SizedBox(height: TpTokens.space1 + 2),
                        Text(
                          '左右滑动时间条同步查看，每屏最多 8 小时',
                          style: TpTypography.itemMeta(colors),
                        ),
                      ],
                      if (_loading) ...[
                        const SizedBox(height: TpTokens.space2),
                        const TpProgressBar(),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_loading && availability == null)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              TpTokens.pageHorizontalPadding,
              0,
              TpTokens.pageHorizontalPadding,
              bottomPadding,
            ),
            sliver: SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1040),
                  child: Semantics(
                    label: '正在查询所选日期的可用时段',
                    child: ExcludeSemantics(
                      child: _LibraryAvailabilitySkeleton(
                        compactTimeline: _compactTimeline,
                        showCapacity: _type == LibrarySpaceType.discussion,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          )
        else if (_error != null)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              TpTokens.pageHorizontalPadding,
              TpTokens.space2,
              TpTokens.pageHorizontalPadding,
              bottomPadding,
            ),
            sliver: SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1040),
                  child: TpStateCard.error(
                    title: '无法查询图书馆房间',
                    message: _error,
                    onPrimaryAction: () => unawaited(_load()),
                  ),
                ),
              ),
            ),
          )
        else if (availability == null || rooms.isEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              TpTokens.pageHorizontalPadding,
              TpTokens.space2,
              TpTokens.pageHorizontalPadding,
              bottomPadding,
            ),
            sliver: SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1040),
                  child: const TpStateCard.empty(
                    icon: TpIcons.calendar,
                    title: '当天没有房间信息',
                    message: '可尝试切换其他日期或空间类型。',
                  ),
                ),
              ),
            ),
          )
        else ...[
          if (!anySelectable)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                TpTokens.pageHorizontalPadding,
                0,
                TpTokens.pageHorizontalPadding,
                TpTokens.sectionGap,
              ),
              sliver: SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1040),
                    child: const TpStateCard.empty(
                      compact: true,
                      icon: TpIcons.clock,
                      title: '当天没有可预约房间',
                      message: '所有时段均已占用或关闭，可切换其他日期查看。',
                    ),
                  ),
                ),
              ),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              TpTokens.pageHorizontalPadding,
              0,
              TpTokens.pageHorizontalPadding,
              bottomPadding,
            ),
            sliver: SliverList.builder(
              itemCount: rooms.length,
              itemBuilder: (context, index) => Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1040),
                  child: Padding(
                    padding: EdgeInsets.only(
                      bottom: index < rooms.length - 1 ? TpTokens.sectionGap : 0,
                    ),
                    child: _roomCard(context, availability, rooms[index]),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _dateStrip(BuildContext context, LibraryAvailability availability) {
    final colors = context.tpColors;
    final today = _day(
      _service?.currentCampusTime ?? LibraryReservationService.campusNow,
    );
    final count = availability.cycleDays;
    final end = _continuous ? (_endDate ?? _date) : _date;
    final scale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.35);
    final stripHeight = math.max(58.0, 52.0 * scale);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final gap = width >= count * 60 ? TpTokens.space2 : TpTokens.space1;
        final dayWidth = ((width - gap * (count - 1)) / count)
            .clamp(52.0, double.infinity);

        return SizedBox(
          height: stripHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: count,
            separatorBuilder: (_, __) => SizedBox(width: gap),
            itemBuilder: (context, index) {
              final day = today.add(Duration(days: index));
              final selected = day == _date || day == end;
              final inRange = day.isAfter(_date) && day.isBefore(end);
              final enabled = !_submitting &&
                  !(_continuous && _choosingEnd && day.isBefore(_date));
              final label = '${_dateLabel(day)}，${_weekday(day)}'
                  '${inRange ? '，已选范围内' : ''}';

              final bgColor = selected
                  ? colors.opaqueBrandContainer
                  : inRange
                      ? colors.brandSoft
                      : colors.surface;
              final borderColor = selected
                  ? colors.brand
                  : inRange
                      ? colors.brand.withValues(alpha: 0.45)
                      : colors.divider;
              final fgColor = !enabled
                  ? colors.textMuted.withValues(alpha: 0.5)
                  : selected || inRange
                      ? colors.brandInk
                      : colors.textSecondary;

              return SizedBox(
                width: dayWidth,
                child: Semantics(
                  button: true,
                  enabled: enabled,
                  selected: selected || inRange,
                  label: label,
                  child: ExcludeSemantics(
                    child: TpRipple(
                      borderRadius: BorderRadius.circular(TpTokens.radiusS),
                      enabled: enabled,
                      pressedScale: 0.985,
                      rippleAlpha: 0.10,
                      onTap: enabled ? () => _selectDate(day) : null,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: bgColor,
                          borderRadius: BorderRadius.circular(TpTokens.radiusS),
                          border: Border.all(
                            color: borderColor,
                            width: selected ? 1.5 : 1,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: TpTokens.space1,
                            vertical: TpTokens.space1,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  _weekday(day),
                                  style: TpTypography.featureLabel(colors)
                                      .copyWith(
                                    color: fgColor,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 2),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '${day.month}/${day.day}',
                                  style: TpTypography.cardMeta(colors).copyWith(
                                    color: fgColor,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _roomCard(
    BuildContext context,
    LibraryAvailability availability,
    LibraryRoom room,
  ) {
    final colors = context.tpColors;
    final selected = identical(room, _room);
    final selectable = _roomSelectable(room);
    final selection = selected && _start != null && _end != null
        ? (start: _start!, end: _end!)
        : null;
    final capacity = room.capacity == null ? null : '${room.capacity} 人';

    return TpCard(
      borderColor: selected ? colors.brand : null,
      borderWidth: selected ? 1.75 : 0.75,
      padding: const EdgeInsets.fromLTRB(
        TpTokens.cardPaddingHorizontal,
        TpTokens.cardPaddingVertical,
        TpTokens.cardPaddingHorizontal,
        TpTokens.space3,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 260;
              final actionButton = AdaptiveButton(
                onPressed: !selectable || _submitting || _loading
                    ? null
                    : () => setState(() {
                          _room = selected && !_continuous ? null : room;
                          _start = _continuous ? availability.openStart : null;
                          _end = _continuous ? availability.openEnd : null;
                        }),
                icon: selected
                    ? (_continuous ? TpIcons.check : TpIcons.close)
                    : TpIcons.clock,
                sfSymbol: selected
                    ? (_continuous ? 'checkmark' : 'xmark')
                    : 'clock',
                label: _continuous
                    ? (selected ? '已选择' : '选择房间')
                    : (selected ? '取消选择' : '选择时段'),
                role: selected
                    ? AdaptiveButtonRole.standard
                    : AdaptiveButtonRole.plain,
                height: 40,
              );

              final titleInfo = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(room.name, style: TpTypography.cardTitle(colors)),
                  if (capacity != null) ...[
                    const SizedBox(height: 2),
                    Text(capacity, style: TpTypography.itemMeta(colors)),
                  ],
                ],
              );

              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    titleInfo,
                    const SizedBox(height: TpTokens.space2),
                    actionButton,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: titleInfo),
                  const SizedBox(width: TpTokens.space2),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 124),
                    child: actionButton,
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: TpTokens.space2),
          LibraryReservationTimeline(
            availability: availability,
            room: room,
            selection: selection,
            scrollOffset: _compactTimeline ? _timelineOffset : null,
          ),
          if (selected && !_continuous) ...[
            const SizedBox(height: TpTokens.space2),
            _roomTimeFields(availability, room),
          ],
        ],
      ),
    );
  }

  Widget _roomTimeFields(LibraryAvailability availability, LibraryRoom room) {
    final start = _start;
    final starts = _submitting
        ? const <int>[]
        : availability.startTimes(room).toList();
    final ends = _submitting || start == null
        ? const <int>[]
        : _endsFor(availability, room, start);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.tpColors.surfaceSubtle.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(TpTokens.radiusS),
      ),
      child: Column(
        children: [
          _TimeField(
            label: '开始',
            value: start,
            options: starts,
            showDivider: true,
            onChanged: (value) {
              if (!mounted ||
                  _submitting ||
                  !identical(_room, room) ||
                  !starts.contains(value)) {
                return;
              }
              setState(() {
                _start = value;
                if (!_endsFor(availability, room, value).contains(_end)) {
                  _end = null;
                }
              });
            },
          ),
          _TimeField(
            label: '结束',
            value: _end,
            placeholder: start == null ? '先选开始' : '请选择',
            options: ends,
            onChanged: (value) {
              if (!mounted ||
                  _submitting ||
                  !identical(_room, room) ||
                  _start != start ||
                  !ends.contains(value)) {
                return;
              }
              setState(() => _end = value);
            },
          ),
        ],
      ),
    );
  }

  Widget _bookingFooter(BuildContext context) {
    final colors = context.tpColors;
    final room = _room!;
    final date = '${_date.month}/${_date.day}';
    final endDate = _endDate;
    final dates = _continuous && endDate != null && endDate != _date
        ? '$date–${endDate.month}/${endDate.day}'
        : date;
    final duration = _continuous ? '' : ' · ${_end! - _start!} 分钟';

    return Material(
      color: colors.surface,
      shape: Border(top: BorderSide(color: colors.divider)),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(
          TpTokens.pageHorizontalPadding,
          TpTokens.space2 + 2,
          TpTokens.pageHorizontalPadding,
          TpTokens.space2 + 2,
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1008),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final summary = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      room.name,
                      style: TpTypography.itemTitle(colors),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      '$dates · ${_time(_start!)}–${_time(_end!)}$duration',
                      style: TpTypography.itemMeta(colors),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                );

                final clearButton = TpTooltip(
                  message: '清除已选时段',
                  child: AdaptiveButton(
                    accessibilityLabel: '清除已选时段',
                    role: AdaptiveButtonRole.plain,
                    height: 44,
                    onPressed: _submitting
                        ? null
                        : () => setState(() {
                              _room = null;
                              _start = null;
                              _end = null;
                            }),
                    icon: TpIcons.close,
                    sfSymbol: 'xmark',
                  ),
                );

                final confirmButton = AdaptiveButton(
                  onPressed: _submitting ? null : () => unawaited(_confirm()),
                  icon: TpIcons.checkCircle,
                  sfSymbol: 'checkmark',
                  label: '确认预约',
                  role: AdaptiveButtonRole.prominent,
                  loading: _submitting,
                  height: 44,
                );

                if (constraints.maxWidth < 340) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      summary,
                      const SizedBox(height: TpTokens.space2),
                      Row(
                        children: [
                          clearButton,
                          const SizedBox(width: TpTokens.space2),
                          Expanded(child: confirmButton),
                        ],
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: summary),
                    const SizedBox(width: TpTokens.space3),
                    clearButton,
                    const SizedBox(width: TpTokens.space1),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 128),
                      child: confirmButton,
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _DiscussionDialog extends StatefulWidget {
  const _DiscussionDialog({
    required this.service,
    required this.types,
    required this.topics,
  });

  final LibraryReservationService service;
  final Map<String, String> types;
  final Map<String, String> topics;

  @override
  State<_DiscussionDialog> createState() => _DiscussionDialogState();
}

class _DiscussionDialogState extends State<_DiscussionDialog> {
  final _search = TextEditingController();
  String? _type;
  String? _topic;
  bool _searching = false;
  String? _error;
  List<LibraryParticipant> _results = const [];
  final List<LibraryParticipant> _selected = [];

  @override
  void initState() {
    super.initState();
    _type = widget.types.keys.firstOrNull;
    _topic = widget.topics.keys.firstOrNull;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _find() async {
    final query = _search.text.trim();
    if (query.isEmpty || _searching) return;
    setState(() {
      _searching = true;
      _error = null;
      _results = const [];
    });
    try {
      final results = await widget.service.findParticipants(query);
      if (!mounted) return;
      setState(() {
        _results = results;
        _searching = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _error = error.toString();
      });
    }
  }

  void _toggleParticipant(LibraryParticipant person) {
    setState(() {
      final exists = _selected.any((item) => item.number == person.number);
      if (exists) {
        _selected.removeWhere((item) => item.number == person.number);
      } else {
        _selected.add(person);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return TpDialog(
      scrollable: true,
      maxWidth: 460,
      title: '讨论室信息',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpCell(
            title: '会议类型',
            showDivider: true,
            trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 140),
              child: AdaptiveSelect(
                accessibilityLabel: '会议类型',
                value: _type,
                options: [
                  for (final entry in widget.types.entries)
                    AdaptiveSelectOption(
                      value: entry.key,
                      label: entry.value,
                    ),
                ],
                onChanged: (value) => setState(() => _type = value),
              ),
            ),
          ),
          TpCell(
            title: '主题',
            trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 140),
              child: AdaptiveSelect(
                accessibilityLabel: '主题',
                value: _topic,
                options: [
                  for (final entry in widget.topics.entries)
                    AdaptiveSelectOption(
                      value: entry.key,
                      label: entry.value,
                    ),
                ],
                onChanged: (value) => setState(() => _topic = value),
              ),
            ),
          ),
          const SizedBox(height: TpTokens.space3),
          AdaptiveTextFieldGroup(
            items: [
              AdaptiveTextFieldGroupItem(
                controller: _search,
                placeholder: '同行人姓名或学号（可选）',
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => unawaited(_find()),
              ),
            ],
          ),
          const SizedBox(height: TpTokens.space2),
          AdaptiveButton(
            onPressed: _searching ? null : () => unawaited(_find()),
            icon: TpIcons.search,
            sfSymbol: 'magnifyingglass',
            label: '搜索同行人',
            role: AdaptiveButtonRole.plain,
            loading: _searching,
            height: 40,
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: TpTokens.space2),
              child: Text(
                _error!,
                style: TpTypography.itemMeta(colors).copyWith(
                  color: colors.dangerRed,
                ),
              ),
            ),
          if (_results.isNotEmpty) ...[
            const SizedBox(height: TpTokens.space2),
            for (var i = 0; i < _results.length; i++)
              Builder(
                builder: (context) {
                  final person = _results[i];
                  final isPicked = _selected.any(
                    (item) => item.number == person.number,
                  );
                  return TpCell(
                    title: person.name,
                    subtitle: person.number,
                    showDivider: i < _results.length - 1,
                    trailing: Icon(
                      isPicked ? TpIcons.checkCircle : TpIcons.circleDot,
                      size: TpTokens.iconM,
                      color: isPicked ? colors.brandInk : colors.textMuted,
                    ),
                    onTap: () => _toggleParticipant(person),
                  );
                },
              ),
          ],
          if (_selected.isNotEmpty) ...[
            const SizedBox(height: TpTokens.space3),
            Wrap(
              spacing: TpTokens.space2,
              runSpacing: TpTokens.space2,
              children: [
                for (final person in _selected)
                  TpChip(
                    label: person.name,
                    variant: TpChipVariant.choice,
                    onDeleted: () =>
                        setState(() => _selected.remove(person)),
                  ),
              ],
            ),
          ],
        ],
      ),
      actions: [
        const TpDialogAction(label: '取消'),
        TpDialogAction(
          label: '继续',
          isDefault: true,
          enabled: _type != null && _topic != null,
          resultBuilder: () => _DiscussionDetails(
            meetingType: _type!,
            topic: _topic!,
            participants: List.unmodifiable(_selected),
          ),
        ),
      ],
    );
  }
}

class _TimeField extends StatelessWidget {
  const _TimeField({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.placeholder = '请选择',
    this.showDivider = false,
  });

  final String label;
  final int? value;
  final String placeholder;
  final List<int> options;
  final ValueChanged<int> onChanged;
  final bool showDivider;

  @override
  Widget build(BuildContext context) => TpCell(
        title: label,
        showDivider: showDivider,
        trailing: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 128),
          child: AdaptiveSelect(
            accessibilityLabel: label,
            value: value?.toString(),
            placeholder:
                options.isEmpty && value != null ? _time(value!) : placeholder,
            useIosNativeMenu: true,
            width: 126,
            options: [
              for (final time in options)
                AdaptiveSelectOption(value: '$time', label: _time(time)),
            ],
            onChanged: (value) => onChanged(int.parse(value)),
          ),
        ),
      );
}

class _DiscussionDetails {
  const _DiscussionDetails({
    this.meetingType = '',
    this.topic = '',
    this.participants = const [],
  });

  final String meetingType;
  final String topic;
  final List<LibraryParticipant> participants;
}

DateTime _day(DateTime value) =>
    DateTime.utc(value.year, value.month, value.day);

List<DateTime> _days(DateTime first, DateTime last) => [
      for (var day = first;
          !day.isAfter(last);
          day = day.add(const Duration(days: 1)))
        day,
    ];

String _dateLabel(DateTime date) =>
    '${date.year}年${date.month.toString().padLeft(2, '0')}月'
    '${date.day.toString().padLeft(2, '0')}日';

String _time(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
    '${(minutes % 60).toString().padLeft(2, '0')}';

String _weekday(DateTime date) =>
    const ['周一', '周二', '周三', '周四', '周五', '周六', '周日'][date.weekday - 1];

class _LibraryAvailabilitySkeleton extends StatelessWidget {
  const _LibraryAvailabilitySkeleton({
    required this.compactTimeline,
    required this.showCapacity,
  });

  final bool compactTimeline;
  final bool showCapacity;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final scale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.35);
    final stripHeight = math.max(58.0, 52.0 * scale);
    const titleFactors = [0.46, 0.54, 0.42];

    return TpSkeletonScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _LibraryDateStripSkeleton(stripHeight: stripHeight),
          const SizedBox(height: TpTokens.space3),
          Wrap(
            spacing: TpTokens.space4,
            runSpacing: TpTokens.space2,
            children: [
              for (final labelWidth in const [36.0, 36.0, 48.0, 36.0])
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const TpSkeleton(
                      width: TpTokens.iconXs,
                      height: TpTokens.iconXs,
                      borderRadius: TpTokens.radiusBar,
                    ),
                    const SizedBox(width: TpTokens.space1 + 2),
                    TpSkeletonText(
                      style: TpTypography.itemMeta(colors),
                      width: labelWidth,
                    ),
                  ],
                ),
            ],
          ),
          if (compactTimeline) ...[
            const SizedBox(height: TpTokens.space1 + 2),
            TpSkeletonText(
              style: TpTypography.itemMeta(colors),
              widthFactor: 0.68,
            ),
          ],
          const SizedBox(height: TpTokens.space3),
          for (var i = 0; i < titleFactors.length; i++) ...[
            if (i > 0) const SizedBox(height: TpTokens.sectionGap),
            _LibraryRoomCardSkeleton(
              titleWidthFactor: titleFactors[i],
              showCapacity: showCapacity,
            ),
          ],
        ],
      ),
    );
  }
}

class _LibraryDateStripSkeleton extends StatelessWidget {
  const _LibraryDateStripSkeleton({required this.stripHeight});

  final double stripHeight;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    const count = 7;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final gap = width >= count * 60 ? TpTokens.space2 : TpTokens.space1;
        final dayWidth = ((width - gap * (count - 1)) / count)
            .clamp(52.0, double.infinity);

        return SizedBox(
          height: stripHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: count,
            separatorBuilder: (_, __) => SizedBox(width: gap),
            itemBuilder: (_, __) => SizedBox(
              width: dayWidth,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(TpTokens.radiusS),
                  border: Border.all(color: colors.divider),
                ),
                child: const Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: TpTokens.space1,
                    vertical: TpTokens.space1,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      TpSkeleton(
                        width: 24,
                        height: 10,
                        borderRadius: TpTokens.radiusXs,
                      ),
                      SizedBox(height: 5),
                      TpSkeleton(
                        width: 28,
                        height: 12,
                        borderRadius: TpTokens.radiusXs,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _LibraryRoomCardSkeleton extends StatelessWidget {
  const _LibraryRoomCardSkeleton({
    required this.titleWidthFactor,
    required this.showCapacity,
  });

  final double titleWidthFactor;
  final bool showCapacity;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return TpCard(
      borderWidth: 0.75,
      padding: const EdgeInsets.fromLTRB(
        TpTokens.cardPaddingHorizontal,
        TpTokens.cardPaddingVertical,
        TpTokens.cardPaddingHorizontal,
        TpTokens.space3,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 260;
              final titleInfo = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TpSkeletonText(
                    style: TpTypography.cardTitle(colors),
                    widthFactor: titleWidthFactor,
                  ),
                  if (showCapacity) ...[
                    const SizedBox(height: 2),
                    TpSkeletonText(
                      style: TpTypography.itemMeta(colors),
                      width: 36,
                    ),
                  ],
                ],
              );

              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    titleInfo,
                    const SizedBox(height: TpTokens.space2),
                    const TpSkeleton(
                      width: double.infinity,
                      height: 40,
                      borderRadius: TpTokens.radiusS,
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: titleInfo),
                  const SizedBox(width: TpTokens.space2),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 124),
                    child: const TpSkeleton(
                      width: 104,
                      height: 40,
                      borderRadius: TpTokens.radiusS,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: TpTokens.space2),
          SizedBox(
            height: 18,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: List.generate(
                4,
                (_) => const TpSkeleton(
                  width: 34,
                  height: 10,
                  borderRadius: TpTokens.radiusXs,
                ),
              ),
            ),
          ),
          const SizedBox(height: TpTokens.space1 / 2),
          const SizedBox(
            height: TpTokens.space8,
            child: Align(
              alignment: Alignment.center,
              child: TpSkeleton(
                width: double.infinity,
                height: 24,
                borderRadius: TpTokens.radiusXs,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
