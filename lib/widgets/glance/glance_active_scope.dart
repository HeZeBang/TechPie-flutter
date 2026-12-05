import 'package:flutter/widgets.dart';

/// Marks the full app subtree as hidden behind the glance surface.
///
/// The shell reads this from an event handler (a pending eCard entry), where
/// registering an inherited dependency is not appropriate, so [isActive] is a
/// non-subscribing lookup.
class GlanceActiveScope extends InheritedWidget {
  static final ValueNotifier<bool> readiness = ValueNotifier<bool>(true);

  const GlanceActiveScope({
    super.key,
    required this.active,
    required this.ready,
    required super.child,
  });

  final bool active;
  final bool ready;

  static GlanceActiveScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlanceActiveScope>();

  static bool isActive(BuildContext context) =>
      context.getInheritedWidgetOfExactType<GlanceActiveScope>()?.active ?? false;

  static bool isReady(BuildContext context) =>
      context.getInheritedWidgetOfExactType<GlanceActiveScope>()?.ready ?? true;

  static void setReady(bool value) {
    if (readiness.value != value) readiness.value = value;
  }

  @override
  bool updateShouldNotify(GlanceActiveScope oldWidget) =>
      oldWidget.active != active || oldWidget.ready != ready;
}
