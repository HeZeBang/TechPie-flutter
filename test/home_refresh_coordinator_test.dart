import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/models/home_layout.dart';
import 'package:techpie/widgets/home/home_refresh_coordinator.dart';

void main() {
  const ids = [
    HomeWidgetId.todayCourses,
    HomeWidgetId.deadlines,
    HomeWidgetId.campusCard,
    HomeWidgetId.campusGrades,
  ];

  test('limits simultaneous reads, shares requests and continues after error', () async {
    final coordinator = HomeRefreshCoordinator();
    addTearDown(coordinator.dispose);
    coordinator.setIdentity('account');
    final gates = {for (final id in ids) id: Completer<void>()};
    final started = <HomeWidgetId>[];
    final owners = {for (final id in ids) id: Object()};
    for (final id in ids) {
      coordinator.register(id, owners[id]!, () {
        started.add(id);
        return gates[id]!.future;
      });
    }
    final refreshing = coordinator.refresh(ids);
    final duplicate = coordinator.refresh([ids.first]);
    expect(started, ids.take(3).toList());
    gates[ids.first]!.completeError(StateError('offline'));
    await duplicate;
    expect(coordinator.statusOf(ids.first), HomeRefreshStatus.failed);
    expect(started, ids);
    for (final id in ids.skip(1)) {
      gates[id]!.complete();
    }
    await refreshing;
    expect(coordinator.statusOf(ids.last), HomeRefreshStatus.succeeded);
  });

  test('old identity cannot publish a completion to a new session', () async {
    final coordinator = HomeRefreshCoordinator();
    addTearDown(coordinator.dispose);
    coordinator.setIdentity('first');
    final old = Completer<void>();
    final owner = Object();
    coordinator.register(ids.first, owner, () => old.future);
    final refreshing = coordinator.refresh([ids.first]);

    coordinator.setIdentity('second');
    final next = Completer<void>();
    var nextStarted = false;
    coordinator.register(ids.first, owner, () {
      nextStarted = true;
      return next.future;
    });
    final nextRefresh = coordinator.refresh([ids.first]);
    expect(nextStarted, isFalse);
    old.completeError(StateError('old account'));
    await refreshing;
    expect(nextStarted, isTrue);
    expect(coordinator.statusOf(ids.first), HomeRefreshStatus.loading);
    next.complete();
    await nextRefresh;
    expect(coordinator.statusOf(ids.first), HomeRefreshStatus.succeeded);
  });
}
