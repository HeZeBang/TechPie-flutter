import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/tp_colors.dart';
import 'package:techpie/theme/tp_density.dart';
import 'package:techpie/theme/tp_tokens.dart';

ThemeData _theme() {
  final TpColors colors = TpColors.light();
  return ThemeData(
    brightness: Brightness.light,
    colorScheme: colors.toColorScheme(),
    scaffoldBackgroundColor: colors.canvas,
    extensions: <ThemeExtension<dynamic>>[colors],
  );
}

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: _theme(),
      home: TpDensityScope(
        density: TpDensity.comfortable,
        child: Scaffold(
          body: Center(
            child: SizedBox(width: 360, child: child),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('a plain text body keeps the card safe margin', (
    WidgetTester tester,
  ) async {
    await _pump(
      tester,
      const TpCard(title: '标题', child: Text('正文内容')),
    );

    final double inset =
        tester.getRect(find.text('正文内容')).left -
        tester.getRect(find.byType(TpCard)).left;
    expect(inset, closeTo(TpDensity.comfortable.cardPaddingHorizontal, 0.5));
  });

  testWidgets('text without a title is padded too', (
    WidgetTester tester,
  ) async {
    await _pump(tester, const TpCard(child: Text('正文内容')));

    final double inset =
        tester.getRect(find.text('正文内容')).left -
        tester.getRect(find.byType(TpCard)).left;
    expect(inset, closeTo(TpDensity.comfortable.cardPaddingHorizontal, 0.5));
  });

  testWidgets('row content is not double padded', (WidgetTester tester) async {
    await _pump(
      tester,
      const TpCard(
        title: '标题',
        child: TpCell(title: '行标题'),
      ),
    );

    // TpListRow supplies its own side inset; the card must not add another.
    final double inset =
        tester.getRect(find.text('行标题')).left -
        tester.getRect(find.byType(TpCard)).left;
    expect(
      inset,
      closeTo(TpDensity.comfortable.cardPaddingHorizontal, 0.5),
    );
    expect(inset, lessThan(TpTokens.cardPaddingHorizontal * 2));
  });
}
