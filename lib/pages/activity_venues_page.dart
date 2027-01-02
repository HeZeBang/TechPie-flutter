import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewUserScript;

import '../components/components.dart';
import '../models/feature.dart';
import '../services/activity_venue_service.dart';
import '../services/campus/emap_client.dart';
import '../services/service_provider.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_date_picker.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/egate_visit.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import 'activity_venue_booking_dialog.dart';
import 'activity_venue_reservations_page.dart';
import 'generic_webview_page.dart';

class ActivityVenuesPage extends StatelessWidget {
  const ActivityVenuesPage({super.key});

  static const _title = '活动场馆';
  static const _url =
      'https://egate.shanghaitech.edu.cn/xsfw/sys/hdcgapp_shanghaitech/*default/index.do';

  // The school uses desktop-width cards, tabs and application forms. Give the
  // whole layout room to render and let the user zoom in on the parts they need.
  static const _viewport = WebViewUserScript(
    source: r'''
(() => {
  if (window !== window.top ||
      location.origin !== 'https://egate.shanghaitech.edu.cn' ||
      !location.pathname.startsWith('/xsfw/sys/hdcgapp_shanghaitech/') ||
      window.innerWidth >= 1100) return;

  const fit = () => {
    let viewport = document.querySelector('meta[name="viewport"]');
    if (!viewport) {
      viewport = document.createElement('meta');
      viewport.name = 'viewport';
      document.head.appendChild(viewport);
    }
    viewport.content = 'width=1100,user-scalable=yes';
  };
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', fit, { once: true });
  } else {
    fit();
  }
})();
''',
  );

  @override
  Widget build(BuildContext context) => EgateVisit(
        title: _title,
        builder: (client, _) => _VenueCatalog(client: client),
      );

  static Future<void> _openWeb(BuildContext context) => pushAdaptivePage<void>(
        context,
        builder: (_) => const GenericWebViewPage(
          title: _title,
          url: _url,
          cookieType: CookieType.egateApp,
          useWideViewport: true,
          allowExternalBrowser: true,
          initialUserScripts: [_viewport],
        ),
      );
}

class _VenueCatalog extends StatefulWidget {
  const _VenueCatalog({required this.client});

  final EmapClient client;

  @override
  State<_VenueCatalog> createState() => _VenueCatalogState();
}

class _VenueCatalogState extends State<_VenueCatalog> {
  late final _service = ActivityVenueService(widget.client);
  late final _booking = ActivityVenueBookingService(
    _service,
    ServiceProvider.of(context).storageService,
  );
  late final TpFloatingSearchController _search = TpFloatingSearchController()
    ..addListener(_onSearchStateChanged);
  String _query = '';
  String? _expandedVenue;
  int _refresh = 0;

  void _onSearchStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _search
      ..removeListener(_onSearchStateChanged)
      ..dispose();
    super.dispose();
  }

  void _reload() => setState(() => _refresh++);

  Map<String, String> _venueNames = const {};

  Future<List<ActivityVenue>> _loadVenues() async {
    final venues = await _service.loadVenues();
    _venueNames = {for (final venue in venues) venue.id: venue.name};
    return venues;
  }

  @override
  Widget build(BuildContext context) {
    const title = ActivityVenuesPage._title;
    final topInset = AdaptiveNavigationScaffold.contentTopInsetOf(context);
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
          trailingItems: [
            IosNativeNavigationBarItem(
              id: 'search',
              sfSymbol: 'magnifyingglass',
              accessibilityLabel: '搜索场馆',
              hidden: !_search.showAppBarAction,
              placementGroup: 'trailing-main',
            ),
            const IosNativeNavigationBarItem(
              id: 'refresh',
              sfSymbol: 'arrow.clockwise',
              accessibilityLabel: '刷新场馆列表',
              placementGroup: 'trailing-main',
            ),
          ],
          onItemPressed: (id) {
            if (id == 'back') {
              unawaited(maybePopAdaptivePage<void>(context));
            } else if (id == 'search') {
              _search.openFloating();
            } else if (id == 'refresh') {
              _reload();
            }
          },
        ),
        material: () => BlurredAppBar(
          title: const Text(title),
          actions: [
            TpFloatingSearchAction(
              controller: _search,
              tooltip: '搜索场馆',
            ),
            TpIconButton(
              tooltip: '刷新场馆列表',
              onPressed: _reload,
              icon: TpIcons.refresh,
            ),
          ],
        ),
      ),
      body: TpFloatingSearchHost(
        controller: _search,
        maxWidth: 880,
        hintText: '搜索场馆名称或位置',
        onChanged: (value) => setState(() {
          _query = value.trim().toLowerCase();
          _expandedVenue = null;
        }),
        onClear: () => setState(() {
          _query = '';
          _expandedVenue = null;
        }),
        child: EgateVisitBody(
          topInset: topInset,
          children: [
            TpFloatingSearchInline(
              controller: _search,
              hintText: '搜索场馆名称或位置',
              onChanged: (value) => setState(() {
                _query = value.trim().toLowerCase();
                _expandedVenue = null;
              }),
              onClear: () => setState(() {
                _query = '';
                _expandedVenue = null;
              }),
            ),
          TpButton(
            variant: TpButtonVariant.primary,
            onPressed: () => pushAdaptivePage<void>(
              context,
              builder: (_) => ActivityVenueReservationsPage(
                knownVenueNames: _venueNames,
                onOpenWeb: ActivityVenuesPage._openWeb,
              ),
            ),
            icon: TpIcons.calendar,
            label: '我的预约',
          ),
          TpButton(
            variant: TpButtonVariant.secondary,
            onPressed: () => unawaited(ActivityVenuesPage._openWeb(context)),
            icon: TpIcons.externalLink,
            label: '在校园网页中预约或查看借用',
          ),
          EgateQueryResult<List<ActivityVenue>>(
            key: ValueKey(_refresh),
            load: _loadVenues,
            builder: (venues) {
              final matches = venues
                  .where(
                    (venue) =>
                        venue.name.toLowerCase().contains(_query) ||
                        venue.location.toLowerCase().contains(_query),
                  )
                  .toList();
              if (matches.isEmpty) {
                return TpStateCard.empty(
                  compact: true,
                  title: venues.isEmpty ? '学校暂无可查询场馆' : '没有找到相关场馆',
                );
              }
                return Column(
                  children: [
                    for (final venue in matches)
                      Padding(
                        key: ValueKey(venue.id),
                        padding: const EdgeInsets.only(bottom: TpTokens.space2),
                        child: _venueCard(venue),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _venueCard(ActivityVenue venue) {
    final expanded = _expandedVenue == venue.id;
    return TpCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpCell(
            title: venue.name,
            subtitle: venue.location,
            icon: TpIcons.building,
            trailing: Icon(expanded ? TpIcons.expandLess : TpIcons.expandMore),
            onTap: () => setState(() {
              _expandedVenue = expanded ? null : venue.id;
            }),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.all(TpTokens.space3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (venue.description.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: TpTokens.space3),
                      child: Text(venue.description),
                    ),
                  EgateQueryResult<ActivityVenueDateWindow>(
                    load: _service.loadDateWindow,
                    builder: (window) => _VenueSlots(
                      venue: venue,
                      window: window,
                      service: _service,
                      booking: _booking,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _VenueSlots extends StatefulWidget {
  const _VenueSlots({
    required this.venue,
    required this.window,
    required this.service,
    required this.booking,
  });

  final ActivityVenue venue;
  final ActivityVenueDateWindow window;
  final ActivityVenueService service;
  final ActivityVenueBookingService booking;

  @override
  State<_VenueSlots> createState() => _VenueSlotsState();
}

class _VenueSlotsState extends State<_VenueSlots> {
  late ActivityVenueDateWindow _window = widget.window;
  late DateTime _date = _window.first;
  int _refresh = 0;
  bool _refreshing = false;

  DateTime _withinWindow(DateTime date) {
    if (date.isBefore(_window.first)) return _window.first;
    if (date.isAfter(_window.last)) return _window.last;
    return date;
  }

  Future<void> _refreshAvailability() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final window = await widget.service.loadDateWindow();
      if (!mounted) return;
      final previous = _date;
      setState(() {
        _window = window;
        _date = _withinWindow(previous);
        _refresh++;
      });
      if (_date != previous) {
        showAdaptiveFeedback(context: context, message: '学校的可预约日期已更新，请核对当前日期。');
      }
    } catch (_) {
      if (!mounted) return;
      showAdaptiveFeedback(
        context: context,
        message: '暂时无法刷新学校的可预约日期，请稍后重试。',
        style: AdaptiveFeedbackStyle.error,
      );
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _pickDate() async {
    final date = await showAdaptiveDatePicker(
      context: context,
      title: '查询日期',
      locale: const Locale('zh', 'CN'),
      initialDate: _date,
      firstDate: _window.first,
      lastDate: _window.last,
    );
    if (!mounted || date == null) return;
    setState(() => _date = _withinWindow(DateUtils.dateOnly(date)));
  }

  Future<void> _book(DateTime date, List<ActivityVenueSlot> slots) async {
    final services = ServiceProvider.of(context);
    final receipt = await showActivityVenueBookingDialog(
      context,
      venue: widget.venue,
      date: date,
      slots: slots,
      service: widget.booking,
      accountChanges: Listenable.merge([
        services.authService,
        services.thirdPartyAuthService,
      ]),
      onOpenWeb: () {
        if (mounted) unawaited(ActivityVenuesPage._openWeb(context));
      },
    );
    if (!mounted) return;
    if (receipt == null) return;
    showAdaptiveFeedback(
      context: context,
      message: receipt.existing ? '已找到此前提交的申请，请到「我的预约」查看。' : '申请已提交，请到「我的预约」查看审核状态。',
      style: AdaptiveFeedbackStyle.success,
    );
    setState(() => _refresh++);
  }

  @override
  Widget build(BuildContext context) {
    final date = _date;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TpCell(
                title: '查询日期',
                subtitle: '${date.year}年${date.month}月${date.day}日',
                icon: TpIcons.calendar,
                showChevron: true,
                onTap: () => unawaited(_pickDate()),
              ),
            ),
            TpIconButton(
              tooltip: '刷新当天时段',
              icon: TpIcons.refresh,
              onPressed: _refreshing ? null : _refreshAvailability,
            ),
          ],
        ),
        const SizedBox(height: TpTokens.space2),
        EgateQueryResult<List<ActivityVenueSlot>>(
          key: ValueKey((date, _refresh)),
          load: () => widget.service.loadSlots(widget.venue.id, date),
          builder: (slots) {
            final available = slots.where((slot) => slot.available).toList();
            if (available.isEmpty) {
              return const TpStateCard.empty(
                title: '当天没有可选时段',
                compact: true,
              );
            }
            final colors = context.tpColors;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('可预约时段', style: TpTypography.itemTitle(colors)),
                const SizedBox(height: TpTokens.space2),
                Wrap(
                  spacing: TpTokens.space2,
                  runSpacing: TpTokens.space1,
                  children: [
                    for (final slot in available)
                      TpBadge(label: slot.time, tone: TpBadgeTone.muted),
                  ],
                ),
                const SizedBox(height: TpTokens.space3),
                TpButton(
                  variant: TpButtonVariant.primary,
                  onPressed: () => unawaited(_book(date, available)),
                  label: '填写预约申请',
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
