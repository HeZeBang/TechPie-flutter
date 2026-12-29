import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';

import '../services/elrc_study.dart';
import '../theme/theme.dart';

/// Keep ordinary dollar prices as text. Limit formula complexity before
/// handing server-provided content to the local TeX renderer.
final _formula = RegExp(
  r'(?<!\\)\$\$([^$]{1,600}?)\$\$|\\\((.{1,600}?)\\\)|\\\[(.{1,600}?)\\\]|'
  r'(?<![\\$])\$(?![\s$])([^$\n]{1,600}?)(?<![\\\s])\$(?![\d$])',
  dotAll: true,
);

/// Highlight literal matches without ever splitting a TeX expression. A match
/// inside a formula highlights the rendered formula as one unit.
class ElrcStudyText extends StatelessWidget {
  const ElrcStudyText(
    this.text, {
    super.key,
    required this.style,
    this.center = false,
    this.query = '',
    this.maxLines,
  });
  final String text;
  final TextStyle style;
  final bool center;
  final String query;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final align = center ? TextAlign.center : null;
    final overflow = maxLines == null ? null : TextOverflow.ellipsis;
    final highlight = query.isNotEmpty && text.toLowerCase().contains(query.toLowerCase());
    final math = text.contains(r'$') || text.contains(r'\(') || text.contains(r'\[');
    if (!highlight && !math) {
      return Text(text, style: style, textAlign: align, maxLines: maxLines, overflow: overflow);
    }
    final spans = <InlineSpan>[];
    final pattern = highlight ? RegExp(RegExp.escape(query), caseSensitive: false) : null;
    final matchStyle = highlight
        ? style.copyWith(backgroundColor: context.tpColors.brandSoft, fontWeight: FontWeight.w700)
        : style;
    void appendText(String value) {
      var offset = 0;
      if (pattern != null) {
        for (final match in pattern.allMatches(value)) {
          if (offset < match.start) spans.add(TextSpan(text: value.substring(offset, match.start)));
          spans.add(TextSpan(text: match.group(0), style: matchStyle));
          offset = match.end;
        }
      }
      if (offset < value.length) spans.add(TextSpan(text: value.substring(offset)));
    }

    var end = 0;
    for (final match in _formula.allMatches(text).take(math ? 24 : 0)) {
      final raw = match.group(0)!;
      final equation = match.groups([1, 2, 3, 4]).whereType<String>().first;
      if (equation.split('{').length > 50 ||
          equation.contains(RegExp(r'\\(?:def|let|newcommand|renewcommand|gdef)'))) {
        continue;
      }
      if (match.start > end) appendText(text.substring(end, match.start));
      final formulaStyle = pattern?.hasMatch(raw) == true ? matchStyle : style;
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Math.tex(
              equation,
              mathStyle: MathStyle.text,
              textStyle: formulaStyle,
              onErrorFallback: (_) => Text(raw, style: formulaStyle),
            ),
          ),
        ),
      );
      end = match.end;
    }
    if (end < text.length) appendText(text.substring(end));
    return Text.rich(
      TextSpan(children: spans),
      style: style,
      textAlign: align,
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}

/// The caller reserves space for controls outside the stack. Only the
/// subtitle box participates in hit testing. Dragging a cue does not seek.
class ElrcStudyCaptions extends StatefulWidget {
  const ElrcStudyCaptions({
    super.key,
    required this.data,
    required this.position,
    required this.language,
    this.offsetSeconds = 0,
    this.fontSize = 17,
    this.bottomInset = 12,
  });
  final ElrcStudyData data;
  final Duration position;
  final String language;
  final double offsetSeconds;
  final double fontSize;
  final double bottomInset;

  @override
  State<ElrcStudyCaptions> createState() => _ElrcStudyCaptionsState();
}

class _ElrcStudyCaptionsState extends State<ElrcStudyCaptions> {
  Alignment _placement = Alignment.bottomCenter;
  final _box = GlobalKey();
  String? _previous;
  double? _previousSize;
  Widget? _label;

  @override
  Widget build(BuildContext context) {
    final line = widget.data.captionAt(
      widget.position - Duration(milliseconds: (widget.offsetSeconds * 1000).round()),
      widget.language,
    );
    if (line.isEmpty) return const SizedBox.shrink();
    if (_previous != line || _previousSize != widget.fontSize) {
      _previous = line;
      _previousSize = widget.fontSize;
      _label = DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(TpTokens.radiusXs),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          child: ElrcStudyText(
            line,
            center: true,
            style: TextStyle(
              fontSize: widget.fontSize,
              color: Colors.white,
              height: 1.27,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(8, 4, 8, widget.bottomInset),
      child: LayoutBuilder(
        builder: (context, bounds) {
          return Align(
            alignment: _placement,
            child: GestureDetector(
              key: _box,
              onPanUpdate: (details) {
                final size = _box.currentContext?.size;
                if (size == null) return;
                final w = bounds.maxWidth - size.width;
                final h = bounds.maxHeight - size.height;
                setState(() {
                  _placement = Alignment(
                    (w < 1 ? 0.0 : _placement.x + details.delta.dx * 2 / w).clamp(-1.0, 1.0),
                    (h < 1 ? 0.0 : _placement.y + details.delta.dy * 2 / h).clamp(-1.0, 1.0),
                  );
                });
              },
              onDoubleTap: () => setState(() => _placement = Alignment.bottomCenter),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: bounds.maxWidth * .93,
                  maxHeight: bounds.maxHeight * .85,
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: bounds.maxWidth * .88),
                    child: _label,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
