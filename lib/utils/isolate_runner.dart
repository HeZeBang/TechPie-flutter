import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Runs CPU-bound parsing, serialization, or cryptographic work on a worker
/// isolate when supported, keeping main-thread frame work under 8.3ms (120Hz).
///
/// Falls back synchronously on Web or inside `TestWidgetsFlutterBinding`
/// (`FakeAsync` zones do not advance on real OS isolate wakeups without
/// `tester.runAsync`), unless [forceIsolate] is explicitly set.
Future<T> runOffMainIsolate<T>(
  FutureOr<T> Function() computation, {
  bool forceIsolate = false,
}) async {
  if (kIsWeb) {
    return await computation();
  }
  if (!forceIsolate && _isWidgetTestBinding()) {
    return await computation();
  }
  return Isolate.run(computation);
}

bool _isWidgetTestBinding() {
  try {
    final typeName = WidgetsBinding.instance.runtimeType.toString();
    return typeName.contains('TestWidgetsFlutterBinding') ||
        typeName.contains('AutomatedTestWidgetsFlutterBinding') ||
        typeName.contains('LiveTestWidgetsFlutterBinding');
  } catch (_) {
    return false;
  }
}
