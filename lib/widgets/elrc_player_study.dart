import 'package:flutter/material.dart';

import '../services/elrc_client.dart';
import '../services/elrc_settings.dart';
import '../services/elrc_study.dart';
import 'elrc_study.dart';

export '../services/elrc_study.dart' show ElrcStudyStore;

typedef PlayerMark = ({Duration time, String title, String text, bool subpoint});

/// Keeps playback usable while each kind of study material loads independently.
class PlayerStudy {
  PlayerStudy(this.store, this.course, this.lesson, this.settings);

  final ElrcStudyStore? store;
  final ElrcCourse? course;
  final ElrcLesson? lesson;
  final ElrcSettings settings;
  final _panelSession = ElrcStudyPanelSession();

  bool get available => store != null && course != null && lesson != null;
  ElrcStudyData get _data => available ? store!.data(course!, lesson!) : ElrcStudyData.empty;

  Future<void> load() async {
    if (available) await store!.load(course!, lesson!);
  }

  Map<String, String> get languages => _data.languages;

  List<PlayerMark> get marks => settings.showMarks
      ? [
          for (final mark in _data.marks)
            (time: mark.time, title: mark.title, text: mark.text, subpoint: mark.subpoint),
        ]
      : const [];

  List<Duration> get bookmarkTimes => available
      ? [for (final bookmark in store!.bookmarks(course!, lesson!)) bookmark.time]
      : const [];

  Widget captions(Duration position) => ElrcStudyCaptions(
        data: _data,
        position: position,
        language: settings.captions,
        offsetSeconds: settings.subtitleOffset,
        fontSize: settings.subtitleSize,
      );

  Widget panel(
    Duration position,
    ValueChanged<Duration> seek, {
    required bool compact,
    required Duration duration,
    VoidCallback? onRelogin,
  }) =>
      ElrcStudyPanel(
        store: store!,
        course: course!,
        lesson: lesson!,
        position: position,
        seek: seek,
        compact: compact,
        session: _panelSession,
        duration: duration,
        onRelogin: onRelogin,
      );

  Future<void> bookmark(BuildContext context, Duration position) => showElrcBookmarkEditor(
        context,
        store: store!,
        course: course!,
        lesson: lesson!,
        position: position,
      );
}
