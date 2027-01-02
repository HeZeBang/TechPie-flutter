import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/components/gallery/components_gallery_page.dart';
import 'package:techpie/theme/tp_colors.dart';

ThemeData _theme(TpColors colors) => ThemeData(
  brightness: colors.brightness,
  colorScheme: colors.toColorScheme(),
  useMaterial3: true,
  scaffoldBackgroundColor: colors.canvas,
  extensions: <ThemeExtension<dynamic>>[colors],
);

Future<void> _pumpGallery(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(500, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _theme(TpColors.light()),
      home: const ComponentsGalleryPage(),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('gallery lists every component section', (
    WidgetTester tester,
  ) async {
    await _pumpGallery(tester);

    for (final String title in <String>[
      '按钮 TpButton',
      '图标按钮与悬浮按钮 TpIconButton / TpFab',
      '列表单元 TpCell',
      '分组标题 TpSectionHeader / TpSectionFooter',
      '可展开组 TpExpansionTile',
      '滑动操作 TpDismissible',
      '输入框 TpTextField / TpTextFieldGroup',
      '折叠与悬浮搜索 TpFloatingSearchHost',
      '表单校验 TpTextFormField',
      '日期 / 年月 / 滚轮 TpDatePickerField / TpWheelPickerField',
      '开关 / 复选 / 单选',
      '单选组 TpRadioGroup',
      '标签 TpChip',
      '下拉 TpSelect / 多选 TpMultiSelect',
      '滑块 TpSlider / TpRangeSlider',
      '液态玻璃与分割线 TpGlassSurface / TpDivider',
      '横幅提示 TpBanner',
      '头像 TpAvatar / TpAvatarGroup',
      '个人资料顶栏 TpProfileHeader',
      '徽标 TpBadge / TpCountBadge',
      '进度 TpCircularProgress / TpProgressBar / TpProgressRow',
      '骨架屏 TpSkeleton',
      '卡片 TpCard / TpSectionCard',
      '状态卡 TpStateCard',
      '页头与品牌标 TpPageHeader / TpBrandMark',
      '顶栏 TpAppBar',
      '页面骨架 TpNavScaffold',
      '底部导航 TpBottomNavBar',
      '侧边导航 TpSidebar',
      '标签条 TpTabStrip / TpTabs',
      '下拉刷新与刷新按钮 TpRefreshIndicator / TpRefreshButton',
      '弹出菜单 TpPopupMenuButton',
      '锚点浮层 TpPopoverButton',
      '底部弹层与动作面板 TpBottomSheet / TpActionSheet',
      '上下文菜单 TpContextMenuRegion',
      '命令面板 showTpCommandPalette',
      '对话框 TpDialog',
      '轻提示 TpToast',
      '悬停与按压 TpRipple / TpHover',
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('gallery renders the component types', (
    WidgetTester tester,
  ) async {
    await _pumpGallery(tester);

    expect(find.byType(TpButton), findsWidgets);
    expect(find.byType(TpIconButton), findsWidgets);
    expect(find.byType(TpFab), findsNWidgets(3));
    expect(find.byType(TpCell), findsWidgets);
    expect(find.byType(TpSectionHeader), findsWidgets);
    expect(find.byType(TpSectionFooter), findsOneWidget);
    expect(find.byType(TpSwitch), findsWidgets);
    expect(find.byType(TpCheckbox), findsWidgets);
    expect(find.byType(TpRadio), findsWidgets);
    expect(
      find.byWidgetPredicate((Widget w) => w is TpRadioGroup),
      findsOneWidget,
    );
    expect(find.byType(TpChip), findsWidgets);
    expect(
      find.byWidgetPredicate((Widget w) => w is TpSelect),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate((Widget w) => w is TpMultiSelect),
      findsOneWidget,
    );
    expect(find.byType(TpSlider), findsWidgets);
    expect(find.byType(TpProfileHeader), findsOneWidget);
    expect(find.byType(TpRangeSlider), findsOneWidget);
    expect(find.byType(TpTextField), findsWidgets);
    expect(find.byType(TpTextFieldGroup), findsOneWidget);
    expect(find.byType(TpFloatingSearchHost), findsOneWidget);
    expect(find.byKey(TpFloatingSearchHost.floatingFieldKey), findsOneWidget);
    expect(find.byType(TpFloatingSearchAction), findsOneWidget);
    expect(find.byType(TpTextFormField), findsOneWidget);
    expect(find.byType(TpDatePickerField), findsOneWidget);
    expect(find.byType(TpDateRangePickerField), findsOneWidget);
    expect(find.byType(TpMonthYearPickerField), findsOneWidget);
    expect(find.byType(TpTimePickerField), findsOneWidget);
    expect(
      find.byWidgetPredicate((Widget w) => w is TpWheelPickerField),
      findsOneWidget,
    );
    expect(find.byType(TpDismissible), findsOneWidget);
    expect(find.byType(TpGlassSurface), findsWidgets);
    expect(find.byType(TpDivider), findsWidgets);
    expect(find.byType(TpBanner), findsNWidgets(2));
    expect(find.byType(TpNavScaffold), findsOneWidget);
    expect(find.byType(TpAvatar), findsWidgets);
    expect(find.byType(TpAvatarGroup), findsOneWidget);
    expect(find.byType(TpBadge), findsWidgets);
    expect(find.byType(TpCountBadge), findsWidgets);
    expect(find.byType(TpCircularProgress), findsWidgets);
    expect(find.byType(TpSkeleton), findsWidgets);
    expect(find.byType(TpCard), findsWidgets);
    expect(find.byType(TpStateCard), findsWidgets);
    expect(find.byType(TpPageHeader), findsOneWidget);
    expect(find.byType(TpAppBar), findsNWidgets(5));
    expect(find.byType(TpBottomNavBar), findsNWidgets(2));
    expect(find.byType(TpSidebar), findsOneWidget);
    expect(find.byType(TpTabStrip), findsWidgets);
    expect(find.byType(TpTabs), findsOneWidget);
    expect(find.byType(TpRefreshIndicator), findsOneWidget);
    expect(find.byType(TpRefreshButton), findsOneWidget);
    expect(find.byType(TpPopupMenuButton), findsOneWidget);
    expect(
      find.byWidgetPredicate((Widget w) => w is TpPopoverButton),
      findsOneWidget,
    );
    expect(find.byType(TpContextMenuRegion), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dialog and toast examples work in place', (
    WidgetTester tester,
  ) async {
    await _pumpGallery(tester);

    final Finder outer = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('普通提示'), 400, scrollable: outer);
    await tester.tap(find.text('普通提示'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(TpDialog), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TpDialog), findsNothing);

    await tester.scrollUntilVisible(find.text('默认'), 400, scrollable: outer);
    await tester.tap(find.text('默认'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('已复制到剪贴板'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('已复制到剪贴板'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
