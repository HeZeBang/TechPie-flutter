import 'package:flutter/material.dart';

import '../services/elrc_settings.dart';
import '../theme/theme.dart';

class ElrcDirectorySplit extends StatefulWidget {
  const ElrcDirectorySplit({
    super.key,
    required this.settings,
    required this.directory,
    required this.child,
  });

  final ElrcSettings settings;
  final Widget? directory;
  final Widget child;

  @override
  State<ElrcDirectorySplit> createState() => _ElrcDirectorySplitState();
}

class _ElrcDirectorySplitState extends State<ElrcDirectorySplit> {
  static const _handle = 14.0;
  static const _minDirectory = 240.0;
  static const _minPlayer = 620.0;
  double? _dragWidth;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final limit = box.maxWidth - _minPlayer - _handle;
          final visible = widget.directory != null && limit >= _minDirectory;
          double bound(double value) => value.clamp(_minDirectory, limit).toDouble();
          final width = visible ? bound(_dragWidth ?? widget.settings.directoryWidth) : 0.0;
          return Row(
            children: [
              if (visible) ...[
                SizedBox(width: width, child: widget.directory),
                MouseRegion(
                  cursor: SystemMouseCursors.resizeColumn,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onDoubleTap: () =>
                        widget.settings.directoryWidth = ElrcSettings.defaultDirectoryWidth,
                    onHorizontalDragUpdate: (event) {
                      setState(() => _dragWidth = bound((_dragWidth ?? width) + event.delta.dx));
                    },
                    onHorizontalDragCancel: () => setState(() => _dragWidth = null),
                    onHorizontalDragEnd: (_) {
                      if (_dragWidth case final value?) {
                        widget.settings.directoryWidth = bound(value);
                      }
                      setState(() => _dragWidth = null);
                    },
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        const VerticalDivider(width: _handle),
                        Container(
                          width: 4,
                          height: 36,
                          decoration: BoxDecoration(
                            color: context.tpColors.textMuted,
                            borderRadius: BorderRadius.circular(TpTokens.radiusBar),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              Expanded(child: widget.child),
            ],
          );
        },
      ),
    );
  }
}
