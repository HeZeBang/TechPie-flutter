import 'package:flutter/material.dart';

import '../services/elrc_client.dart';
import '../services/elrc_settings.dart';

typedef PlayerMark = ({Duration time, String title, String text, bool subpoint});

abstract interface class ElrcStudyStore implements Listenable {}

class PlayerStudy {
  PlayerStudy(ElrcStudyStore? store, ElrcCourse? course, ElrcLesson? lesson, ElrcSettings settings);

  bool get available => false;
  Future<void> load() async {}
  Map<String, String> get languages => const {};
  List<PlayerMark> get marks => const [];
  Widget captions(Duration position) => const SizedBox.shrink();
  Widget panel(Duration position, ValueChanged<Duration> seek, {required bool compact}) =>
      const SizedBox.shrink();
  Future<void> bookmark(BuildContext context, Duration position) async {}
}
