import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:techpie/utils/platform.dart';
import 'package:techpie/widgets/adaptive_segmented_control.dart';
import 'package:techpie/widgets/blurred_app_bar.dart';
import 'package:techpie/widgets/ios/ios_native_navigation_bar.dart';

import '../../domain/models/bill_models.dart';
import '../../domain/models/card_models.dart';
import '../../domain/models/merchant_alias_models.dart';
import '../../domain/ports/platform_ports.dart';
import '../icons/platform_icons.dart';
import '../theme/colors.dart';
import '../theme/tokens.dart';

abstract final class GeekPayAssets {
  static const widgetBackground = 'assets/campus_card/images/widget-background.png';
  static const cardFull = 'assets/campus_card/images/card-full.png';
  static const cardTop = 'assets/campus_card/images/card-top.png';
  static const cardBottom = 'assets/campus_card/images/card-bottom.png';
  static const online = 'assets/campus_card/images/network-online.png';
  static const offline = 'assets/campus_card/images/network-offline.png';
  static const warningOnline = 'assets/campus_card/images/network-warning.png';
}

String formatMoneyFen(
  int value, {
  bool symbol = true,
  bool fixedDecimals = false,
}) {
  final sign = value < 0 ? '-' : '';
  final absolute = value.abs();
  final yuan = absolute ~/ 100;
  final fen = absolute % 100;
  final grouped = yuan.toString().replaceAllMapped(
        RegExp(r'\B(?=(\d{3})+(?!\d))'),
        (_) => ',',
      );
  final number =
      fen == 0 && !fixedDecimals ? grouped : '$grouped.${fen.toString().padLeft(2, '0')}';
  return '$sign${symbol ? '¥' : ''}$number';
}

bool transactionIsIncoming(TransactionRecord record) =>
    record.amount.value > 0 && record.kind != TransactionKind.consumption;

String formatTransactionAmount(TransactionRecord record) {
  if (record.amount.value == 0) {
    return formatMoneyFen(0, fixedDecimals: true);
  }
  final incoming = transactionIsIncoming(record);
  return '${incoming ? '+' : '-'}'
      '${formatMoneyFen(record.amount.value.abs(), fixedDecimals: true)}';
}

IconData transactionIcon(BuildContext context, TransactionRecord record) => switch (record.kind) {
      TransactionKind.recharge => GpPlatformIcons.recharge(context),
      TransactionKind.creditReplenishment => GpPlatformIcons.creditReplenishment(context),
      TransactionKind.subsidy => GpPlatformIcons.gift(context),
      TransactionKind.transfer => GpPlatformIcons.transfer(context),
      TransactionKind.refund => GpPlatformIcons.refund(context),
      TransactionKind.adjustment => GpPlatformIcons.limits(context),
      TransactionKind.consumption =>
        record.isDining ? GpPlatformIcons.dining(context) : GpPlatformIcons.consumption(context),
    };

String cardTail(String masked) {
  final digits = masked.replaceAll(RegExp(r'\D'), '');
  if (digits.length <= 4) return digits;
  return digits.substring(digits.length - 4);
}

String cardholderDisplayName(String value, {required String languageCode}) {
  final normalized = value.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (languageCode == 'zh') {
    final chinese = RegExp(r'^[\u3400-\u9FFF·]{2,}').firstMatch(normalized);
    if (chinese != null) return chinese.group(0)!;
  }
  return normalized;
}

final class MaskedCardNumberText extends StatelessWidget {
  const MaskedCardNumberText({
    super.key,
    required this.maskedNumber,
    this.style,
    this.textAlign,
  });

  final String maskedNumber;
  final TextStyle? style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final tail = cardTail(maskedNumber);
    final baseStyle = style ?? DefaultTextStyle.of(context).style;
    return Text(
      '••••\u00A0$tail',
      style: baseStyle.copyWith(letterSpacing: 0),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: textAlign,
    );
  }
}

/// An eCard page's frame: the feature's background, painted edge to edge.
///
/// It deliberately does not measure anything. The readable width belongs to the
/// page *body* alone ([ApplePinnedHeaderLayout.contentWidth]): a window-wide
/// window gets a window-wide navigation bar — the same bar every other TechPie
/// page shows — with the column of content centred underneath it.
final class AppleWalletPage extends StatelessWidget {
  const AppleWalletPage({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(color: context.gpColors.bg, child: child);
}

/// Pull-to-refresh control for touch platforms, positioned below the pinned
/// eCard header. Native desktop uses the header refresh action instead.
final class EcardSliverRefreshControl extends StatelessWidget {
  const EcardSliverRefreshControl({super.key, required this.onRefresh});

  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    if (isDesktop()) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final color = context.gpColors.textSecondary;
    return CupertinoSliverRefreshControl(
      onRefresh: onRefresh,
      builder: (
        context,
        mode,
        pulledExtent,
        refreshTriggerPullDistance,
        refreshIndicatorExtent,
      ) {
        final progress = (pulledExtent / refreshTriggerPullDistance).clamp(0.0, 1.0);
        return Center(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                top: ApplePinnedHeaderLayout.contentTop(context),
                left: 0,
                right: 0,
                child: Center(
                  child: _indicator(mode, progress, color),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _indicator(
    RefreshIndicatorMode mode,
    double progress,
    Color color,
  ) {
    const key = Key('ecard-pull-to-refresh-indicator');
    return switch (mode) {
      RefreshIndicatorMode.drag => Opacity(
          opacity: const Interval(0, 0.35, curve: Curves.easeInOut).transform(progress),
          child: CupertinoActivityIndicator.partiallyRevealed(
            key: key,
            color: color,
            progress: progress,
          ),
        ),
      RefreshIndicatorMode.armed ||
      RefreshIndicatorMode.refresh =>
        CupertinoActivityIndicator(key: key, color: color),
      RefreshIndicatorMode.done => Opacity(
          opacity: progress,
          child: CupertinoActivityIndicator(key: key, color: color),
        ),
      RefreshIndicatorMode.inactive => const SizedBox.shrink(),
    };
  }
}

/// One header action rendered by TechPie's platform navigation controls.
final class CampusCardHeaderAction {
  const CampusCardHeaderAction({
    required this.id,
    required this.icon,
    required this.sfSymbol,
    required this.label,
    required this.onPressed,
    this.key,
    this.iconSize = 24,
  });

  final String id;
  final IconData icon;
  final String sfSymbol;
  final String label;
  final VoidCallback? onPressed;
  final Key? key;
  final double iconSize;
}

final class ApplePinnedHeaderLayout extends StatelessWidget {
  const ApplePinnedHeaderLayout({
    super.key,
    required this.child,
    this.leading,
    this.title,
    this.actions = const [],
    this.refreshAction,
  });

  /// The top offset of a page's scrollable content: the header's height plus the
  /// breathing room, and on non-iOS the status bar itself — matching the `topInset`
  /// the rest of TechPie uses — so content scrolls under the frosted header to the
  /// screen edge instead of clipping at it.
  static double contentTop(BuildContext context) =>
      78.0 + (isIos() ? 0.0 : MediaQuery.viewPaddingOf(context).top);

  /// The bottom inset of a page's scrollable content: [margin] above whatever
  /// the host's safe area covers at the bottom — the home indicator, or the
  /// tab bar when the page sits inside a tab. This is how UIKit insets a scroll
  /// view by its safe area: content still scrolls under the bar, but the last
  /// row settles clear of it instead of behind it.
  static double contentBottom(BuildContext context, [double margin = 52]) =>
      MediaQuery.paddingOf(context).bottom + margin;

  /// Wraps a bottom sheet opened on the feature's own navigator. The feature
  /// sits inside a tab, so the safe area it inherits counts the tab bar — but
  /// the tab bar hides while a sheet is up, and the sheet runs to the screen
  /// edge. Its content should clear the home indicator only.
  static Widget sheetInsets(BuildContext context, Widget child) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding.copyWith(bottom: media.viewPadding.bottom),
      ),
      child: child,
    );
  }

  /// The measure of the page body on a wide window. The bar is not part of it:
  /// it spans whatever the host gives the page, which is what makes an eCard
  /// page look like the rest of TechPie.
  static const contentWidth = 560.0;

  final Widget child;
  final CampusCardHeaderAction? leading;
  final String? title;
  final List<CampusCardHeaderAction> actions;
  final Widget? refreshAction;

  @override
  Widget build(BuildContext context) {
    final resolvedTitle = title ?? 'eCard';
    final body = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: contentWidth),
        child: child,
      ),
    );
    final header = isIos()
        ? ColoredBox(
            color: context.gpColors.bg,
            child: _buildIosHeader(resolvedTitle),
          )
        : BlurredAppBar(
            automaticallyImplyLeading: false,
            leading: leading == null ? null : _materialButton(leading!),
            title: Text(resolvedTitle),
            actions: [
              if (refreshAction != null) refreshAction!,
              ...actions.map(_materialButton),
            ],
          );
    if (isIos()) {
      return SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Positioned.fill(child: body),
            Positioned(top: 0, left: 0, right: 0, child: header),
          ],
        ),
      );
    }
    // The BlurredAppBar's AppBar (primary) draws behind the status bar itself;
    // wrapping it in SafeArea pushed it down and left the status bar showing the
    // raw page background (black on OHOS). The body fills the whole screen now and
    // its contentTop accounts for the status bar, so content scrolls under the
    // frosted bar to the screen edge instead of clipping at it.
    return Stack(
      children: [
        Positioned.fill(child: body),
        Positioned(top: 0, left: 0, right: 0, child: header),
      ],
    );
  }

  Widget _buildIosHeader(String resolvedTitle) => IosNativeNavigationBar(
        title: resolvedTitle,
        leadingItems: [
          if (leading != null) _nativeItem(leading!, 'leading-main'),
        ],
        // UIKit lays out trailing items from the trailing edge inward.
        trailingItems: [
          for (final action in actions.reversed) _nativeItem(action, 'trailing-main'),
        ],
        onItemPressed: (id) {
          if (id == leading?.id) {
            leading?.onPressed?.call();
            return;
          }
          for (final action in actions) {
            if (action.id == id) {
              action.onPressed?.call();
              return;
            }
          }
        },
      );

  IosNativeNavigationBarItem _nativeItem(
    CampusCardHeaderAction action,
    String placementGroup,
  ) =>
      IosNativeNavigationBarItem(
        id: action.id,
        sfSymbol: action.sfSymbol,
        accessibilityLabel: action.label,
        enabled: action.onPressed != null,
        placementGroup: placementGroup,
      );

  Widget _materialButton(CampusCardHeaderAction action) => IconButton(
        key: action.key,
        icon: Icon(action.icon, size: action.iconSize),
        tooltip: action.label,
        onPressed: action.onPressed,
      );
}

final class CampusWalletCard extends StatelessWidget {
  const CampusWalletCard({
    super.key,
    required this.card,
    this.onTap,
    this.heroTag = 'campus-card',
    this.compact = false,
  });

  final CampusCard card;
  final VoidCallback? onTap;
  final Object heroTag;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final radius = compact ? 10.0 : 20.0;
    final cardView = Hero(
      tag: heroTag,
      createRectTween: (begin, end) => MaterialRectCenterArcTween(begin: begin, end: end),
      child: Material(
        color: GpTokens.cardCanvas,
        elevation: 0,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: AspectRatio(
          aspectRatio: 707 / 445,
          child: LayoutBuilder(
            builder: (context, constraints) => Stack(
              fit: StackFit.expand,
              children: [
                Image.asset(
                  GeekPayAssets.cardFull,
                  gaplessPlayback: true,
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.high,
                ),
                if (!compact || constraints.maxWidth >= 120)
                  Positioned(
                    left: compact ? 14 : 22,
                    right: compact ? 14 : 22,
                    bottom: compact ? 10 : 16,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Text(
                            card.ownerName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: const Color(0xFF242428),
                              fontSize: compact ? 10 : 15,
                              fontWeight: FontWeight.w600,
                              height: 1.1,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        MaskedCardNumberText(
                          maskedNumber: card.maskedNumber,
                          style: TextStyle(
                            color: const Color(0xFF242428),
                            fontSize: compact ? 9 : 14,
                            fontWeight: FontWeight.w500,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    return Semantics(
      button: onTap != null,
      label: '校园卡',
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.13),
                blurRadius: compact ? 12 : 26,
                offset: Offset(0, compact ? 6 : 14),
              ),
            ],
          ),
          child: onTap == null
              ? cardView
              : Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(radius),
                    onTap: onTap,
                    child: cardView,
                  ),
                ),
        ),
      ),
    );
  }
}

final class AppleSegmentedControl extends StatelessWidget {
  const AppleSegmentedControl({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    if (isApplePlatform()) {
      return SizedBox(
        width: double.infinity,
        child: AdaptiveSegmentedControl(
          value: selectedIndex,
          segments: labels,
          onChanged: onChanged,
        ),
      );
    }
    final c = context.gpColors;
    return SizedBox(
      width: double.infinity,
      child: CupertinoSlidingSegmentedControl<int>(
        groupValue: selectedIndex,
        children: {
          for (var index = 0; index < labels.length; index++)
            index: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Text(
                labels[index],
                style: TextStyle(
                  color: c.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        },
        onValueChanged: (value) {
          if (value != null) onChanged(value);
        },
      ),
    );
  }
}

final class AppleSection extends StatelessWidget {
  const AppleSection({
    super.key,
    required this.children,
    this.header,
    this.footer,
    this.padding = EdgeInsets.zero,
  });

  final String? header;
  final String? footer;
  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final c = context.gpColors;
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (header != null)
            Padding(
              padding: const EdgeInsets.only(left: 18, bottom: 8),
              child: Text(
                header!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: c.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              children: [
                for (var index = 0; index < children.length; index++) ...[
                  children[index],
                  if (index != children.length - 1)
                    Padding(
                      padding: const EdgeInsets.only(left: 18, right: 18),
                      child: Divider(height: 1, color: c.border),
                    ),
                ],
              ],
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
              child: Text(
                footer!,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: c.textSecondary,
                      height: 1.4,
                    ),
              ),
            ),
        ],
      ),
    );
  }
}

final class AppleListRow extends StatelessWidget {
  const AppleListRow({
    super.key,
    required this.label,
    this.value,
    this.icon,
    this.iconColor,
    this.onTap,
    this.trailing,
    this.destructive = false,
    this.valueMaxLines = 1,
    this.verticalPadding = 11,
  });

  final String label;
  final String? value;
  final IconData? icon;
  final Color? iconColor;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool destructive;
  final int? valueMaxLines;
  final double verticalPadding;

  @override
  Widget build(BuildContext context) {
    final c = context.gpColors;
    final foreground = destructive ? c.danger : c.textPrimary;
    return MergeSemantics(
      child: Semantics(
        button: onTap != null,
        onTap: onTap,
        child: _ImmediatePressSurface(
          onTap: onTap,
          pressedColor: c.surfaceDisabled,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 18,
                vertical: verticalPadding,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    SizedBox.square(
                      dimension: 24,
                      child: Center(
                        child: Icon(
                          icon,
                          size: 22,
                          color: iconColor ?? foreground,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: SizedBox(
                      height: 24,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          label,
                          textAlign: TextAlign.left,
                          style: TextStyle(
                            color: foreground,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            height: 1,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (value != null) ...[
                    const SizedBox(width: 12),
                    Flexible(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          value!,
                          maxLines: valueMaxLines,
                          overflow:
                              valueMaxLines == 1 ? TextOverflow.ellipsis : TextOverflow.visible,
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            color: c.textSecondary,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (trailing != null) ...[
                    const SizedBox(width: 10),
                    trailing!,
                  ] else if (onTap != null) ...[
                    const SizedBox(width: 8),
                    Icon(
                      GpPlatformIcons.forward(context),
                      size: 17,
                      color: c.textDisabled,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A grouped transaction sliver that builds rows near the viewport only.
final class TransactionList extends StatefulWidget {
  const TransactionList({
    super.key,
    required this.items,
    this.onTap,
    this.emptyLabel,
    this.aliases,
    this.showAllRecords = false,
  });

  final List<TransactionRecord> items;
  final ValueChanged<TransactionRecord>? onTap;
  final String? emptyLabel;
  final MerchantAliasConfig? aliases;
  final bool showAllRecords;

  @override
  State<TransactionList> createState() => _TransactionListState();
}

final class _TransactionListState extends State<TransactionList> {
  late List<TransactionRecord> _sorted;
  late List<String> _dates;
  late Map<String, int> _indices;

  @override
  void initState() {
    super.initState();
    _prepareRows();
  }

  @override
  void didUpdateWidget(covariant TransactionList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showAllRecords != widget.showAllRecords ||
        !listEquals(oldWidget.items, widget.items)) {
      _prepareRows();
    }
  }

  void _prepareRows() {
    _sorted = widget.items
        .where((record) => isTransactionVisible(
              record,
              showAllRecords: widget.showAllRecords,
            ),)
        .toList()
      ..sort((a, b) {
        if (a.hasValidDate != b.hasValidDate) return a.hasValidDate ? -1 : 1;
        final time = b.occurredAt.compareTo(a.occurredAt);
        return time != 0 ? time : a.id.compareTo(b.id);
      });
    final dateFormat = DateFormat('yyyy-MM-dd');
    _dates = [
      for (final item in _sorted)
        if (item.hasValidDate) dateFormat.format(item.occurredAt.toLocal()) else '日期未知',
    ];
    _indices = {};
    for (final (index, item) in _sorted.indexed) {
      _indices.putIfAbsent(item.id, () => index);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_sorted.isEmpty) {
      return SliverToBoxAdapter(
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 18),
          decoration: BoxDecoration(
            color: context.gpColors.surface,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Text(
            widget.emptyLabel ?? '这个时间范围内没有交易',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.gpColors.textSecondary),
          ),
        ),
      );
    }
    return SliverList.builder(
      itemCount: _sorted.length,
      findChildIndexCallback: (key) {
        if (key is! ValueKey<String>) return null;
        return _indices[key.value];
      },
      itemBuilder: (context, index) {
        final record = _sorted[index];
        final date = _dates[index];
        final first = index == 0 || date != _dates[index - 1];
        final last = index == _sorted.length - 1 || date != _dates[index + 1];
        final row = ColoredBox(
          color: context.gpColors.surface,
          child: Column(
            children: [
              _TransactionRow(
                record: widget.aliases?.apply(record) ?? record,
                onTap: widget.onTap == null ? null : (_) => widget.onTap!(record),
              ),
              if (!last)
                Padding(
                  padding: const EdgeInsets.only(left: 72, right: 18),
                  child: Divider(height: 1, color: context.gpColors.border),
                ),
            ],
          ),
        );
        return Column(
          key: ValueKey(record.id),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (first)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
                child: Text(
                  date,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: context.gpColors.textSecondary,
                  ),
                ),
              ),
            ClipRRect(
              clipBehavior: first || last ? Clip.antiAlias : Clip.none,
              borderRadius: BorderRadius.vertical(
                top: first ? const Radius.circular(24) : Radius.zero,
                bottom: last ? const Radius.circular(24) : Radius.zero,
              ),
              child: row,
            ),
          ],
        );
      },
    );
  }
}

final class _TransactionRow extends StatelessWidget {
  const _TransactionRow({required this.record, required this.onTap});

  final TransactionRecord record;
  final ValueChanged<TransactionRecord>? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.gpColors;
    final incoming = transactionIsIncoming(record);
    final amount = formatTransactionAmount(record);
    final date =
        record.hasValidDate ? DateFormat('HH:mm:ss').format(record.occurredAt.toLocal()) : '时间未知';
    final icon = transactionIcon(context, record);
    return _ImmediatePressSurface(
      onTap: onTap == null ? null : () => onTap!(record),
      pressedColor: c.surfaceDisabled,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: c.action.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, size: 21, color: c.action),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    record.displayMerchantName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    date,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              amount,
              style: TextStyle(
                color: incoming ? c.success : c.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 5),
              Icon(
                GpPlatformIcons.forward(context),
                size: 15,
                color: c.textDisabled,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

final class _ImmediatePressSurface extends StatefulWidget {
  const _ImmediatePressSurface({
    required this.onTap,
    required this.pressedColor,
    required this.child,
  });

  final VoidCallback? onTap;
  final Color pressedColor;
  final Widget child;

  @override
  State<_ImmediatePressSurface> createState() => _ImmediatePressSurfaceState();
}

final class _ImmediatePressSurfaceState extends State<_ImmediatePressSurface> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value || (value && widget.onTap == null)) return;
    setState(() => _pressed = value);
  }

  @override
  void didUpdateWidget(covariant _ImmediatePressSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onTap == null && _pressed) _pressed = false;
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (_) => _setPressed(true),
        onPointerUp: (_) => _setPressed(false),
        onPointerCancel: (_) => _setPressed(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onTapCancel: widget.onTap == null ? null : () => _setPressed(false),
          child: ColoredBox(
            color: _pressed ? widget.pressedColor : Colors.transparent,
            child: widget.child,
          ),
        ),
      );
}

final class AnimatedSuccessCheck extends StatefulWidget {
  const AnimatedSuccessCheck({
    super.key,
    this.size = 104,
    this.color,
    this.reduceMotion = false,
    this.feedback,
  });

  final double size;
  final Color? color;
  final bool reduceMotion;
  final FeedbackPort? feedback;

  @override
  State<AnimatedSuccessCheck> createState() => _AnimatedSuccessCheckState();
}

class _AnimatedSuccessCheckState extends State<AnimatedSuccessCheck>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _circle;
  late final Animation<double> _check;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    final duration =
        widget.reduceMotion ? const Duration(milliseconds: 240) : const Duration(milliseconds: 720);
    _controller = AnimationController(vsync: this, duration: duration);
    _circle = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0, 0.58, curve: Curves.easeOutCubic),
    );
    _check = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.42, 0.88, curve: Curves.easeOutCubic),
    );
    _scale = TweenSequence<double>(
      [
        TweenSequenceItem(tween: Tween(begin: 0.84, end: 1.07), weight: 72),
        TweenSequenceItem(tween: Tween(begin: 1.07, end: 1), weight: 28),
      ],
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
    unawaited(_controller.forward());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(widget.feedback?.play(FeedbackEvent.paymentSuccess));
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? context.gpColors.action;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => Transform.scale(
        scale: widget.reduceMotion ? 1 : _scale.value,
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: _SuccessCheckPainter(
            circleProgress: _circle.value,
            checkProgress: _check.value,
            color: color,
          ),
        ),
      ),
    );
  }
}

final class _SuccessCheckPainter extends CustomPainter {
  const _SuccessCheckPainter({
    required this.circleProgress,
    required this.checkProgress,
    required this.color,
  });

  final double circleProgress;
  final double checkProgress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.075;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final rect = Rect.fromLTWH(
      stroke / 2,
      stroke / 2,
      size.width - stroke,
      size.height - stroke,
    );
    canvas.drawArc(rect, -1.5708, 6.28318 * circleProgress, false, paint);

    final check = Path()
      ..moveTo(size.width * 0.28, size.height * 0.53)
      ..lineTo(size.width * 0.44, size.height * 0.68)
      ..lineTo(size.width * 0.75, size.height * 0.35);
    final metric = check.computeMetrics().first;
    canvas.drawPath(
      metric.extractPath(0, metric.length * checkProgress),
      paint,
    );
  }

  @override
  bool shouldRepaint(_SuccessCheckPainter old) =>
      old.circleProgress != circleProgress ||
      old.checkProgress != checkProgress ||
      old.color != color;
}
