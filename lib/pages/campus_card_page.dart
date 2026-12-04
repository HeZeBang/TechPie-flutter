import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/campus_card/app/app_providers.dart';
import '../features/campus_card/app/app_runtime.dart';
import '../features/campus_card/domain/ports/bill_ports.dart';
import '../features/campus_card/domain/ports/platform_ports.dart';
import '../features/campus_card/presentation/app/app.dart';
import '../features/campus_card/presentation/app/navigation.dart';
import '../services/service_provider.dart';
import '../widgets/adaptive_page_navigation.dart';
import 'campus_card_account_page.dart';

/// Keeps shared feature providers alive across changes to the host route.
class CampusCardProviders extends StatelessWidget {
  const CampusCardProviders({
    super.key,
    required this.loadRuntime,
    required this.homeWidgetPort,
    required this.spendingAlertPort,
    required this.child,
  });

  final AppRuntime Function() loadRuntime;
  final HomeWidgetPort? homeWidgetPort;
  final SpendingAlertPort? spendingAlertPort;
  final Widget child;

  @override
  Widget build(BuildContext context) => ProviderScope(
        overrides: [
          appRuntimeProvider.overrideWith((ref) => loadRuntime()),
          homeWidgetPortProvider.overrideWithValue(homeWidgetPort),
          spendingAlertPortProvider.overrideWithValue(spendingAlertPort),
        ],
        child: child,
      );
}

/// Presents the campus-card routes inside TechPie's theme and navigation.
///
/// The OpenID/JSESSIONID account remains independent from TechPie's primary
/// SSO and IDS sessions, while the feature runtime is owned by TechPie.
class CampusCardPage extends StatelessWidget {
  const CampusCardPage({
    super.key,
    this.runtime,
    this.entry = CampusCardEntry.paymentCode,
  });

  /// Test-only runtime override. Production uses TechPie's process runtime.
  final AppRuntime? runtime;
  final CampusCardEntry entry;

  @override
  Widget build(BuildContext context) {
    if (kDebugMode) debugPrint('[ecard] page opened');
    void openAccount() => unawaited(
      pushAdaptivePage<void>(
        context,
        rootNavigator: true,
        builder: (_) => const CampusCardAccountPage(fromCard: true),
      ),
    );
    final hasAppScope =
        context.findAncestorWidgetOfExactType<CampusCardProviders>() != null;
    final feature = CampusCardHostScope(
      navigator: Navigator.of(context),
      entry: entry,
      onOpenAccount: openAccount,
      child: ProviderScope(
        overrides: [
          campusCardAccountProvider.overrideWithValue(openAccount),
          campusCardEntryProvider.overrideWithValue(entry),
        ],
        child: const CampusCardFeature(),
      ),
    );
    if (runtime == null && hasAppScope) return feature;

    final services = runtime == null ? ServiceProvider.of(context) : null;
    return CampusCardProviders(
      loadRuntime: () => runtime ?? services!.campusCardService.runtime,
      homeWidgetPort: services?.ecardWidgetService,
      spendingAlertPort: services?.spendingAlertService,
      child: feature,
    );
  }
}
