import 'dart:async';

import 'package:flutter/material.dart';

import '../services/announcement_service.dart';
import 'announcement_reader.dart';

/// Mounted inside PrivacyGate, independently of the usage-statistics setting.
class AnnouncementHost extends StatefulWidget {
  const AnnouncementHost({super.key, required this.service, required this.child});
  final AnnouncementService service;
  final Widget child;

  @override
  State<AnnouncementHost> createState() => _AnnouncementHostState();
}

class _AnnouncementHostState extends State<AnnouncementHost> with WidgetsBindingObserver {
  Timer? _timer;
  DialogRoute<void>? _route;
  int? _visibleId;
  bool _foreground = false;
  bool _waitingForUpdate = false;
  late int _generation = widget.service.generation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.service.addListener(_changed);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _timer?.cancel();
    if (_foreground) unawaited(_check());
  }

  @override
  void didUpdateWidget(AnnouncementHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.service == oldWidget.service) return;
    oldWidget.service.removeListener(_changed);
    widget.service.addListener(_changed);
    _generation = widget.service.generation;
    scheduleMicrotask(() {
      if (!mounted) return;
      _dismiss();
      unawaited(_check());
    });
  }

  void _dismiss() {
    final old = _route;
    _route = null;
    _visibleId = null;
    if (old != null && old.isActive) old.navigator?.removeRoute(old);
  }

  void _changed() {
    if (_generation != widget.service.generation) {
      _generation = widget.service.generation;
      _dismiss();
      unawaited(_check());
      return;
    }
    final id = _visibleId;
    if (id != null &&
        !widget.service.failed &&
        widget.service.hasSnapshot &&
        !widget.service.items.any((item) => item.id == id && !item.read)) {
      _dismiss();
      unawaited(_check());
      return;
    }
    if (_waitingForUpdate && !widget.service.updatePromptActive) {
      _waitingForUpdate = false;
      unawaited(_check());
    }
  }

  Future<void> _check() async {
    if (!mounted || !_foreground) return;
    final service = widget.service;
    final generation = service.generation;
    final fresh = await service.refresh();
    if (!mounted || !_foreground || service != widget.service || generation != service.generation) {
      return;
    }
    if (fresh && _route == null) {
      for (final item in service.items) {
        if (!item.read) {
          if (service.updatePromptActive) {
            _waitingForUpdate = true;
          } else {
            _present(item, generation);
          }
          break;
        }
      }
    }
    _timer?.cancel();
    _timer = Timer(
      fresh && _route == null ? const Duration(minutes: 2) : const Duration(seconds: 15),
      _check,
    );
  }

  void _present(AppAnnouncement item, int generation) {
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<void>(
      context: context,
      settings: const RouteSettings(name: 'announcement'),
      barrierDismissible: false,
      builder: (_) => AnnouncementReader(
        announcement: item,
        onConfirm: () => widget.service.confirm(item.id, generation),
      ),
    );
    _route = route;
    _visibleId = item.id;
    final service = widget.service;
    final closed = navigator.push(route);
    service.readerClosed = closed;
    unawaited(
      closed.then((_) {
        if (service.readerClosed == closed) service.readerClosed = null;
        if (!mounted || _route != route) return;
        _route = null;
        _visibleId = null;
        unawaited(_check());
      }),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.service.removeListener(_changed);
    _timer?.cancel();
    // Removing a parent route may dispose its descendants while the navigator is locked.
    final old = _route;
    if (old != null) {
      scheduleMicrotask(() {
        if (old.isActive) old.navigator?.removeRoute(old);
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
