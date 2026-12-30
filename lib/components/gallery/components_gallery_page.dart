import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../theme/tp_colors.dart';
import '../../theme/tp_icons.dart';
import '../../theme/tp_tokens.dart';
import '../../theme/tp_typography.dart';
import '../../utils/motion.dart';
import '../components.dart';
import 'gallery_models.dart';
import 'sections/actions_sections.dart';
import 'sections/display_sections.dart';
import 'sections/inputs_sections.dart';
import 'sections/navigation_sections.dart';
import 'sections/overlay_sections.dart';
import 'sections/selection_sections.dart';

/// Debug-only component gallery: one section per component family, every
/// section with several examples (states, sizes, variants) and live
/// interactions.
///
/// `flutter run -t lib/components/gallery/gallery_main.dart`; it is not
/// registered in the app's navigation.
class ComponentsGalleryPage extends StatefulWidget {
  const ComponentsGalleryPage({super.key})
    : assert(kDebugMode, 'ComponentsGalleryPage is a debug-only surface');

  @override
  State<ComponentsGalleryPage> createState() => _ComponentsGalleryPageState();
}

class _ComponentsGalleryPageState extends State<ComponentsGalleryPage> {
  final Map<String, GlobalKey> _sectionKeys = <String, GlobalKey>{};

  List<GallerySection> _sections(BuildContext context) => <GallerySection>[
    ...actionSections(context),
    ...inputSections(context),
    ...selectionSections(context),
    ...displaySections(context),
    ...navigationSections(context),
    ...overlaySections(context),
  ];

  void _jumpTo(String title) {
    final BuildContext? target = _sectionKeys[title]?.currentContext;
    if (target == null) return;
    unawaited(
      Scrollable.ensureVisible(
        target,
        duration: TgMotion.medium,
        curve: TgMotion.easeOutQuint,
        alignment: 0.02,
      ),
    );
  }

  void _showGalleryInfo(BuildContext context, int count, int examples) {
    unawaited(
      TpDialog.show<void>(
        context: context,
        title: 'PieUI 调试画廊',
        message: '共 $count 个组件家族、$examples 个交互示例。'
            '视觉材质与动效对齐 Telegram 12.4.0+ Liquid Glass 规范。',
        actions: const <TpDialogAction>[
          TpDialogAction(label: '知道了'),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    final List<GallerySection> sections = _sections(context);
    final int exampleCount = sections.fold<int>(
      0,
      (int sum, GallerySection section) => sum + section.examples.length,
    );

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: TpAppBar(
        title: 'PieUI',
        subtitle: '${sections.length} 个组件家族 · $exampleCount 个示例',
        actions: <Widget>[
          TpIconButton(
            icon: TpIcons.info,
            variant: TpIconButtonVariant.glass,
            tooltip: '关于画廊',
            onPressed: () =>
                _showGalleryInfo(context, sections.length, exampleCount),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          TpTokens.space4,
          TpTokens.space2,
          TpTokens.space4,
          TpTokens.space8,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TpCard(
              title: '组件画廊',
              leadingIcon: TpIcons.sparkles,
              child: Text(
                '每个组件家族单独立章，覆盖 Liquid Glass 材质、Telegram 12.4+ 物理弹簧与交互反馈。',
                style: TpTypography.itemMeta(colors).copyWith(height: 1.5),
              ),
            ),
            const SizedBox(height: TpTokens.space4),
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: sections.length,
                separatorBuilder: (BuildContext context, int index) =>
                    const SizedBox(width: TpTokens.space2),
                itemBuilder: (BuildContext context, int index) {
                  final GallerySection section = sections[index];
                  return TpChip(
                    label: section.title.split(' ').first,
                    variant: TpChipVariant.action,
                    onTap: () => _jumpTo(section.title),
                  );
                },
              ),
            ),
            const SizedBox(height: TpTokens.space5),
            for (var index = 0; index < sections.length; index++) ...<Widget>[
              KeyedSubtree(
                key: _sectionKeys.putIfAbsent(
                  sections[index].title,
                  () => GlobalKey(),
                ),
                child: GallerySectionView(section: sections[index]),
              ),
              if (index != sections.length - 1) ...<Widget>[
                const SizedBox(height: TpTokens.space6),
                const TpDivider(),
                const SizedBox(height: TpTokens.space6),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
