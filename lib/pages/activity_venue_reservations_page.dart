import 'dart:async';

import 'package:flutter/material.dart';

import '../components/components.dart';
import '../services/activity_venue_service.dart';
import '../services/campus/campus_errors.dart';
import '../services/campus/emap_client.dart';
import '../services/service_provider.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/egate_visit.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import 'activity_venue_applications_dialog.dart';

class ActivityVenueReservationsPage extends StatelessWidget {
  const ActivityVenueReservationsPage({
    super.key,
    required this.knownVenueNames,
    required this.onOpenWeb,
  });

  static const _title = '我的预约';
  final Map<String, String> knownVenueNames;
  final Future<void> Function(BuildContext) onOpenWeb;

  @override
  Widget build(BuildContext context) => EgateVisit(
        title: _title,
        builder: (client, _) => _ReservationHistory(
          client: client,
          knownVenueNames: knownVenueNames,
          onOpenWeb: onOpenWeb,
        ),
      );
}

class _ReservationHistory extends StatefulWidget {
  const _ReservationHistory({
    required this.client,
    required this.knownVenueNames,
    required this.onOpenWeb,
  });

  final EmapClient client;
  final Map<String, String> knownVenueNames;
  final Future<void> Function(BuildContext) onOpenWeb;

  @override
  State<_ReservationHistory> createState() => _ReservationHistoryState();
}

class _ReservationHistoryState extends State<_ReservationHistory> {
  late final _service = ActivityVenueService(widget.client);
  late final _booking = ActivityVenueBookingService(
    _service,
    ServiceProvider.of(context).storageService,
  );
  final _expanded = <int>{};
  final _confirmedNumbers = <String>{};
  final _pageOffsets = <int, int>{1: 0};
  final _inFlight = <(int, int), Future<ActivityVenueReservationPage>>{};
  int _page = 1;
  int _revision = 0;
  bool _checkedSchoolHistory = false;

  bool get _hasPendingApplications {
    try {
      return _booking.recentApplications().any(
            (application) => !_confirmedNumbers.contains(application.number),
          );
    } on CampusRequestException {
      return false;
    }
  }

  Future<ActivityVenueReservationPage> _loadPage(int page, int offset) {
    final query = (page, offset);
    return _inFlight.putIfAbsent(query, () async {
      final previousCount = _confirmedNumbers.length;
      try {
        final result = await _service.loadMyReservations(page, previouslyReceived: offset);
        _confirmedNumbers.addAll(result.reservations.map((record) => record.number));
        if (mounted && (!_checkedSchoolHistory || _confirmedNumbers.length != previousCount)) {
          setState(() => _checkedSchoolHistory = true);
        }
        return result;
      } finally {
        unawaited(_inFlight.remove(query));
      }
    });
  }

  Future<void> _openApplicationChecks() async {
    final services = ServiceProvider.of(context);
    var submitted = false;
    final openWeb = await showActivityVenueApplicationsDialog(
      context,
      _booking,
      Listenable.merge([services.authService, services.thirdPartyAuthService]),
      knownVenueNames: widget.knownVenueNames,
      confirmedNumbers: _confirmedNumbers,
      onSubmitted: (number) {
        if (mounted) setState(() => _confirmedNumbers.add(number));
        submitted = true;
      },
    );
    if (!mounted) return;
    if (submitted) _openPage(1);
    if (openWeb == true) await widget.onOpenWeb(context);
  }

  void _openPage(int page, {int? offset}) {
    final pageOffset = offset ?? _pageOffsets[page]!;
    if (page == _page && _inFlight.containsKey((page, pageOffset))) return;
    setState(() {
      if (page == 1) _pageOffsets.clear();
      _pageOffsets[page] = pageOffset;
      _page = page;
      _revision++;
      _expanded.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    const title = ActivityVenueReservationsPage._title;
    final page = _page;
    final offset = _pageOffsets[page]!;
    return AdaptiveNavigationScaffold(
      backgroundColor: context.tpColors.canvas,
      extendBodyBehindAppBar: AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: title,
          leadingItems: const [
            IosNativeNavigationBarItem(
              id: 'back',
              sfSymbol: 'chevron.left',
              accessibilityLabel: '返回',
              placementGroup: 'leading-main',
            ),
          ],
          trailingItems: const [
            IosNativeNavigationBarItem(
              id: 'refresh',
              sfSymbol: 'arrow.clockwise',
              accessibilityLabel: '刷新预约记录',
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            } else if (id == 'refresh') {
              _openPage(1);
            }
          },
        ),
        material: () => BlurredAppBar(
          title: const Text(title),
          actions: [
            TpIconButton(
              tooltip: '刷新预约记录',
              onPressed: () => _openPage(1),
              icon: TpIcons.refresh,
            ),
          ],
        ),
      ),
      body: EgateVisitBody(
        key: ValueKey(_revision),
        topInset: AdaptiveNavigationScaffold.contentTopInsetOf(context),
        children: [
          if (page > 1)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TpButton(
                variant: TpButtonVariant.text,
                size: TpButtonSize.small,
                onPressed: () => _openPage(page - 1),
                label: '上一页',
              ),
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_checkedSchoolHistory && _hasPendingApplications)
                Padding(
                  padding: const EdgeInsets.only(bottom: TpTokens.sectionGap),
                  child: TpButton(
                    variant: TpButtonVariant.secondary,
                    onPressed: _openApplicationChecks,
                    icon: TpIcons.refresh,
                    label: '待核对申请',
                  ),
                ),
              EgateQueryResult<ActivityVenueReservationPage>(
                key: const ValueKey('school-reservation-history'),
                load: () => _loadPage(page, offset),
                builder: (result) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (result.reservations.isEmpty)
                      TpStateCard.empty(
                        title: result.receivedRows > 0
                            ? '本页预约记录暂无法读取'
                            : page == 1
                                ? '暂无预约记录'
                                : '本页暂无预约记录',
                        compact: true,
                      ),
                    for (final (index, item) in result.reservations.indexed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: TpTokens.space2),
                        child: _buildRecord(item, index),
                      ),
                    if (result.hasNext)
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TpButton(
                          variant: TpButtonVariant.text,
                          size: TpButtonSize.small,
                          onPressed: () =>
                              _openPage(page + 1, offset: offset + result.receivedRows),
                          label: '下一页',
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRecord(ActivityVenueReservation item, int index) {
    final name =
        item.venueName.isEmpty ? widget.knownVenueNames[item.venueId] ?? '活动场馆预约' : item.venueName;
    final parsedDate = DateTime.tryParse(item.date);
    final date = parsedDate != null && parsedDate.isUtc
        ? parsedDate.add(const Duration(hours: 8))
        : parsedDate;
    final day = date == null ? item.date : '${date.year}年${date.month}月${date.day}日';
    final expanded = _expanded.contains(index);
    return TpCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpCell(
            title: name,
            subtitle: expanded
                ? null
                : [
                    if (day.isNotEmpty) day,
                    if (item.time.isNotEmpty) item.time,
                    if (item.status.isNotEmpty) item.status,
                  ].join(' · '),
            icon: TpIcons.calendar,
            trailing: Icon(expanded ? TpIcons.expandLess : TpIcons.expandMore),
            onTap: () => setState(() {
              if (!_expanded.remove(index)) _expanded.add(index);
            }),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                TpTokens.space3,
                0,
                TpTokens.space3,
                TpTokens.space3,
              ),
              child: SelectableText(
                [
                  name,
                  if (day.isNotEmpty) day,
                  if (item.time.isNotEmpty) item.time,
                  if (item.status.isNotEmpty) item.status,
                  if (item.number.isNotEmpty) 'Egate 申请编号\n${item.number}',
                ].join('\n'),
              ),
            ),
        ],
      ),
    );
  }
}
