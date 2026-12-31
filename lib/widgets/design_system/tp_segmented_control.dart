import 'dart:async';

import 'package:flutter/material.dart';

import '../../components/tp_tab_strip.dart';
import '../../utils/haptics.dart';

/// Unified capsule tab strip adapter backed directly by PieUI [TpTabStrip].
///
/// Retained under `TpSegmentedControl` for compatibility with existing callers
/// and `AdaptiveSegmentedControl`, while rendering the exact Telegram 12.4+
/// single-select [TpTabStrip] design with zero duplicated track/thumb chrome.
class TpSegmentedControl extends StatelessWidget {
  const TpSegmentedControl({
    super.key,
    required this.value,
    required this.segments,
    required this.onChanged,
    this.enabled = true,
    this.shrinkWrap = false,
    this.height,
    this.semanticLabel,
  });

  final int value;
  final List<String> segments;
  final ValueChanged<int> onChanged;
  final bool enabled;
  final bool shrinkWrap;
  final double? height;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    if (segments.isEmpty) return const SizedBox.shrink();
    final int clamped = value.clamp(0, segments.length - 1);
    return TpTabStrip(
      tabs: <TpTabItem>[
        for (final String label in segments) TpTabItem(label: label),
      ],
      selected: <int>{clamped},
      height: height ?? 36,
      enabled: enabled,
      semanticLabel: semanticLabel,
      onChanged: (Set<int> next) {
        if (!enabled || next.isEmpty) return;
        final int target = next.first;
        if (target == clamped) return;
        unawaited(AppHaptics.play(AppHaptics.selection));
        onChanged(target);
      },
    );
  }
}
