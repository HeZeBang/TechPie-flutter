# TechPie Design & UI Engineering Specification (`DESIGN.md`)

> 本文档是 **TechPie** 在 `dev/pie-ui` 分支确立的**长期 UI 设计与前端工程规范**，与 [docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md)、[docs/product-language.md](docs/product-language.md) 及 [CLAUDE.md](CLAUDE.md) 共同约束后续所有页面开发、组件演进与 PR 评审。
>
> **总原则：内容层 100% 统一使用 PieUI，交互与动效对齐 Telegram 12.4.0+ 精致手感与克制的 Material 3 反馈；外壳与系统控件保持各平台原生体验。**

---

## 1. 核心架构红线

### 1.1 强制使用 PieUI，严禁原生 Material 裸组件与手搓组件

所有业务页面（`lib/pages/`、`lib/widgets/`、`lib/features/`）的 UI 必须由 PieUI（`lib/components/` 与 `lib/widgets/design_system/`）及 `lib/widgets/adaptive_*.dart` 组装，禁止引入原生 Material 裸组件或私自手搓重复样式：

| 场景 | 禁止使用 | 必须使用 |
| --- | --- | --- |
| 卡片容器 | `Card(...)`、`Card.outlined`、`Card.filled`、手写圆角白底 `Container` | `TpCard`、`TpSectionCard` |
| 顶部导航栏 | `AppBar(...)` | `TpAppBar` / `TpNavScaffold` / `AdaptiveNavigationScaffold.adaptiveBar` |
| 列表行 / 设置项 | `ListTile`、`SwitchListTile`、`CheckboxListTile` | `TpCell`（含 `.toggle` / `.checkbox` / `.copyable`）、`TpListRow`、`TpAccentRow`、`TpProgressRow` |
| 按钮 | `ElevatedButton`、`FilledButton`、`OutlinedButton`、`TextButton`、`IconButton` | `TpButton`（含 `.confirm`）、`TpIconButton`、`AdaptiveButton`、`TpFab` |
| 输入框与表单选择 | `TextField`、`TextFormField`、`DropdownButton*`、`SegmentedButton`、`showDate*Picker` | `TpTextField`（`.password` / `.search` / `.area`）、`TpTextFormField`、`TpSelect` / `AdaptiveSelect`、`TpMultiSelect`、`TpTabStrip`、`AdaptiveSegmentedControl`、`showAdaptiveDate*Picker` |
| 开关 / 勾选 / 单选 / 滑块 | `Switch`、`Switch.adaptive`、`Checkbox`、`Radio`、`Slider` | `TpSwitch` / `AdaptiveSwitch`、`TpCheckbox`、`TpRadio`、`TpSlider` |
| 弹窗 / 抽屉 / 菜单 / 提示 | `AlertDialog`、`showModalBottomSheet`、`PopupMenuButton`、`showSnackBar` | `TpDialog`、`TpBottomSheet`、`TpPopupMenuButton` / `TpContextMenuRegion`、`TpPopover`、`TpToast` / `showAdaptiveFeedback`、`TpBanner`、`TpTooltip` |
| 图标 | `Icons.*`（Material Icons） | `TpIcons.*`（基于纯 Dart `flutter_lucide`）；iOS 原生壳栏保留 SF Symbols |
| 颜色与圆角 | `Color(0x...)` 字面量、`BorderRadius.circular(12)` 等魔法数 | `context.tpColors.*`、`TpTokens.radius*` |
| 空态 / 错误态 / 未绑定态 | 手写居中 `Column` + `Icon` + `Text` | `TpStateCard`（`.empty` / `.error` / `.prerequisite`） |

> **自动守卫**：[test/architecture/design_system_guard_test.dart](test/architecture/design_system_guard_test.dart) 对 `lib/pages/` 与 `lib/widgets/gym/` 默认全量开启零容忍静态扫描（`legacyMaterialTransitionPages` 已清零）。新增页面从第一笔提交就必须全部通过，禁止扩大白名单。

### 1.2 严禁手搓组件；可复用组件必须先注册为 PieUI 组件

**禁止在业务页面里私自手搓 UI 控件或重复封装局部“小组件库”。** 开发前必须先查阅 `PieUiGalleryPage`（[lib/components/gallery/](lib/components/gallery/)）与 [lib/components/components.dart](lib/components/components.dart) / [lib/widgets/design_system/design_system.dart](lib/widgets/design_system/design_system.dart)：

1. **已有同类组件 → 直接复用或扩展**：若 PieUI 已有对应语义的组件（如胶囊、卡片、标签条、抽屉、弹窗、选择器、列表行等），必须直接使用或给该 PieUI 组件补充规范参数/预设，**禁止因为差一个样式细节就在页面里另起炉灶手搓一份**。
2. **确属新形态且会被重复使用 → 先沉淀进 PieUI，再由业务调用**：如果确实需要一个 PieUI 尚未覆盖的可复用组件，**必须按以下流程完成入库后，业务页面才能调用它**：
   - **封装并命名**：以 `Tp*` 命名落盘到 `lib/components/tp_*.dart`（或 `lib/widgets/design_system/tp_*.dart`），通过 `components.dart` / `design_system.dart` 统一导出。
   - **严格遵循 PieUI 规范**：完整接入 `context.tpColors`（Light / Dark / AMOLED）、`TpTokens`、`TpTypography`、`TpIcons`、`TpDensity`、统一动效 `TgMotion` / `TgSprings`、Reduce Motion 支持与无障碍 `Semantics`；若属于异步展示型组件，**同步在同文件内提供 1:1 同构的 `Tp*Skeleton`**。
   - **注册到 PieUI Gallery**：必须添加到 `lib/components/gallery/sections/` 对应分类中提供可交互示例（并同步更新 [test/components/components_gallery_test.dart](test/components/components_gallery_test.dart) 与组件单测）。
   - **业务层统一调用 PieUI**：入库完成后，所有业务页面统一通过 PieUI 导出调用，不允许保留任何手搓拷贝。

### 1.3 统一内容层，平台原生壳层（跨平台对等）

- **内容层**：iOS、Android、HarmonyOS NEXT (OHOS)、macOS、Windows、Linux 保持 100% 一致的信息结构与视觉语言。**严禁在 `lib/pages/` 和 `lib/widgets/gym/` 中直接写 `isIos()`、`usesIosLiquidGlass()`、`Platform.is*`、`TargetPlatform.*` 或 `Theme.of(context).platform`。**
- **壳层与系统边界**（`lib/widgets/app_shell/`、`lib/widgets/adaptive_*.dart`、`lib/widgets/ios/`、`lib/utils/platform.dart`）：
  - iOS 26+ 使用 Liquid Glass 原生壳栏与 SF Symbols，旧版 iOS 完整回退。
  - Android / OHOS 使用悬浮玻璃 `TpBottomNavBar`、Edge-to-Edge 透明系统栏与 Predictive Back。
  - Desktop（macOS / Windows / Linux）使用可收展 `TpSidebar`、紧凑桌面密度与 Bento 宽屏布局。
- **跨平台对等**：任何平台分支只能做 **Idiom**（原生手感）或带能力探测的 **Capability Fallback**，严禁以「未适配」为由隐藏入口或提前 `return`（详见 [CLAUDE.md](CLAUDE.md)）。

### 1.4 产品文案红线

所有可见文案（含按钮、空态、提示语、无障碍 `semanticLabel`）必须遵守 [docs/product-language.md](docs/product-language.md)（例如统一使用 **`Deadline`**，严禁使用已废弃措辞）。

---

## 2. 色彩、间距、圆角与双密度令牌

### 2.1 语义色彩（`lib/theme/tp_colors.dart`）

通过 `context.tpColors` 访问，严禁硬编码十六进制色值：

- **中性表面三主题与描边规则**：
  - **Light**：`canvas: #F2F2F7` / `surface: #FFFFFF` / `border: transparent`（依靠白卡与浅灰画布对比度分层，无外描边，组内行分隔线用 `divider`）。
  - **Dark**：`canvas: #0A0A0A` / `surface: #1C1C1E` / `border: transparent`（对齐校园卡分组卡片样式，深色模式下的分组卡片与分栏 Cell 严禁绘制外描边，仅组内行分隔线及输入框/浮层/胶囊等非卡片控件使用 `divider`）。
  - **AMOLED 纯黑**：`canvas: #000000` / `surface: #000000` / `border: 0x1FFFFFFF`（画布、卡片、Cell 与顶栏全量纯黑 `#000000`；此时由于前景卡片与画布同为纯黑，启用 `amoledBorder` 细描边清晰区分卡片与顶栏边界）。
- **品牌色隔离原则**：默认全平台 `TechRed`（Light `#A30B19`，Dark `#E03140`，卡片内可读文字 `brandInk: #FF6470`）；切换系统取色（`AppColorScheme.system`）**只覆盖 `brand` / `brandInk` / `brandSoft` / `onBrand`**，绝不让 Material 3 seed 污染中性背景与卡片表面。
- **防透明叠脏**：悬浮控件、Banner、侧栏选中态优先使用不透明合成色 `opaqueBrandContainer` / `opaqueDangerContainer` / `opaqueSuccessContainer`。
- **校园卡桥接**：`GpColors.fromTheme` 自动继承 `TpColors`，仅保留二维码对比度与实体卡面专用安全令牌，不在 `campus_card` 内重复造表面兼容逻辑。

### 2.2 间距栅格、圆角与字体（`lib/theme/tp_tokens.dart`、`lib/theme/tp_typography.dart`）

- **4dp 间距栅格**：`space1 (4)` / `space2 (8)` / `space3 (12)` / `space4 (16)` / `space5 (24)` / `space6 (32)` / `space8 (48)`；页边距 `pageHorizontalPadding (16)` / `pageHorizontalPaddingWide (24)`；区块间距 `sectionGap (12)`。
- **6 档标准圆角**：`radiusBar (2)`、`radiusXs (6)`、`radiusS (10)`、`radiusM (16)`、`radiusL (24)`、`radiusPill (999)`。
- **数字排版**：余额、绩点、倒计时、时间轴、计数徽章**必须**启用等宽数字 `FontFeature.tabularFigures()`（优先使用 `TpTypography.numericDisplay` / `TpTypography.badge` 等内置样式），防止数值刷新时横向抖动。

### 2.3 双密度与响应式断点（`lib/theme/tp_density.dart`）

- **Mobile (`TpDensity.comfortable`)**：触控优先（卡片内边距 `16/14`、行垂直内边距 `12`、最小行高 `48`、图标 `20`）。
- **Desktop (`TpDensity.compact`)**：桌面工作台自动生效（卡片内边距 `14/12`、行垂直内边距 `9`、最小行高 `38`、图标 `18`），严禁写死固定像素跳过 `context.tpDensity`。
- **响应式断点**：单栏最大阅读宽度 `singleColumnMaxWidth = 680`（配合 `TpPageBody`），双栏 Bento 切换阈值 `bentoBreakpoint = 960`。
- **极端视口与大字号兜底**：所有顶栏锁标、标题、金额与操作栏必须在 `320dp` 窄屏与 `2.0x` 系统字体缩放下无 `RenderFlex` 溢出（必要时用 `Flexible` + `FittedBox(fit: BoxFit.scaleDown)` 或 `LayoutBuilder` 堆叠回退）。

---

## 3. PieUI 核心组件设计细则

每当新增或改动基础组件时，必须同步在 `PieUiGalleryPage`（[lib/components/gallery/](lib/components/gallery/)）中提供可交互演示。

### 3.1 液态玻璃与磨砂顶栏（`TpGlassSurface`、`TpAppBar`、`TpNavScaffold`）

- **玻璃材质（[lib/utils/glass.dart](lib/utils/glass.dart)）**：遵循 Telegram 12.4.0+ `blur3` 配方——高斯模糊（默认 `sigma = 24`）+ `3×` 饱和度提升 + `0.4dp` 顶/底不对称微高光描边 + `TgGlass.solveSrcColor` 逆向叠色，以及 32-stop 五次平滑步进 `TgEdgeFadeStrip` 消除滚动边缘色带（Mach banding）。
- **统一长内容顶栏与安全区注入（杜绝内容沉入顶栏下）**：
  - 业务页面**禁止**使用裸 `Scaffold(appBar: BlurredAppBar(...))`，必须统一使用 `AdaptiveNavigationScaffold` 或 `TpNavScaffold`，由壳层自动按真实 `max(padding.top, viewPadding.top) + appBar.preferredSize.height`（自动含 `appBar.bottom`）注入 `TpChromeInsetsScope`。
  - **可滚动长内容页**：通过 `TpChromeInsets.of(context)` / `AdaptiveNavigationScaffold.contentTopInsetOf(context)` 给首屏内容留白，让内容初始停在顶栏下方、上滑自然穿透磨砂玻璃；`PageRefreshIndicator` / `TpRefreshIndicator` 自动读取 `TpChromeInsets.maybeOf(context)?.top` 作为默认 `edgeOffset`，无需每页手写。
  - **固定 / 非滚动 / `Column` 顶部带筛选或 Tab 的页面**：直接传 `insetBodyTop: true`（或对静态空态/错误态/提示分支使用 `TpChromeSafeBody`），自动在顶栏下方留白并将内部子树的 `TpChromeInsets.top` 归零，杜绝漏留白与双倍留白；`CampusPrerequisiteView` 已内置 `TpChromeSafeBody`，调用方无需再额外包 `Padding(top: topInset)`。
  - 架构守卫 [design_system_guard_test.dart](test/architecture/design_system_guard_test.dart) 自动拦截 `Scaffold` + `BlurredAppBar` 漂移。
- **标题截断与全站统一的渐进毛玻璃顶栏（`TpFrostedBarSurface`）**：`TpAppBar` 与 `BlurredAppBar` 统一复用 `TpFrostedBarSurface`（杜绝首页与子页材质不一致）——未滚动（`scrollProgress == 0`）时完全透明无缝融入画布；随垂直滚动（`0 → 56dp`）连续拉起克制的高斯模糊（`0 → 12`）+ 渐进 `1× → 3×` 饱和度（`TgGlass.backdrop`）+ 扎实毛玻璃底色（浅色 `86%` `surface` / 深色 `84%` `surface`，避免过透夺取视线）+ `0.5dp` 细描边，**浅色（Bright）模式同步渐入柔和向下投影**（禁止二元跳变）；**AMOLED 纯黑模式**使用纯 `#000000` 顶栏底色 + `0.5dp` `amoledBorder` 底边线（不叠灰雾模糊）；若顶栏正下方紧贴固定不渐变的切换条（如课表页 `_ScheduleViewBar`），统一使用 `BlurredAppBar(flat: true)` / `TpAppBar(flat: true)` 关闭磨砂渐变与阴影并与下方切换条平接；需要大标题或首屏品牌锁标时通过 `unscrolledTitle` 与 `titleOpacity` 平滑交叉过渡。
- **顶栏图标按钮形态与间距**：顶栏左上/右上动作按钮统一采用**无外框圆形**触控形态（`TpIconButtonVariant.standard`，纯图标 + 圆形水波纹，对齐 Telegram 12.4 设置页，不套玻璃外框圈）。多动作按钮间距由 `TpAppBar` / `BlurredAppBar` **组件层统一注入**（相邻可见按钮间固定 **`TpTokens.space2` = 8dp**、最右侧固定 **`TpTokens.space3` = 12dp**，且自动过滤移动端不渲染的 `PageRefreshButton` 与多余空 `SizedBox`），业务页严禁在 `actions` 里手写零散间距或让按钮 0 间距紧贴。

### 3.2 导航栏与侧边栏（`TpBottomNavBar`、`TpSidebar`）

- **`TpSidebar` 桌面侧栏**：
  - 展开/收窄使用连续统一的宽度与元素插值动画，严禁收窄瞬间跳变或裁切。
  - 收窄态顶部必须保留品牌 Logo 与宽度严格对齐的展开按钮。
  - 侧栏底部通过 `TpSidebarAccount` 锚定账号头像与设置入口，与主页账号状态保持同步。

### 3.3 输入框与选择器（`TpTextField`、`TpFieldShell`、`TpTabStrip`）

- **聚焦零位移（铁律）**：`TpTextField` 与 `TpFieldShell` 在 `focused` / `error` 状态时，描边增粗（`1dp → 2dp`）**必须通过前景 `CustomPaint` 严格向内视觉代偿绘制**，绝不允许改变组件外部宽高或把相邻内容顶开。
- **浮动标签**：遵循 Telegram `OutlineTextContainerView` / Material 3 Outlined 规范，空态居中、聚焦或有值时平滑上浮切口；预设提供 `.password`、`.search`（胶囊搜索栏）、`.area`（多行输入）。
- **标签条统一**：不再维护与标签条重复的分段控件样式；单选标签、单选标签+分页、多选筛选统一使用 `TpTabStrip`（选中态均带主色调着色，计数徽章保持垂直基线稳定，激活时不得上漂）。

### 3.4 按钮、浮层、抽屉与滑动操作

- **`TpButton` 保守反馈与按钮组间距铁律**：通用 Fallback UI 遵循克制的 Material 3 质感——轻度压感与 `TpRipple` 水波纹，**禁止夸张的弹性放大/回弹动画**；危险操作二次确认优先使用 `TpButton.confirm`，异步提交直接传 `loading: true`。因为 PieUI 的 `TpIconButton` / `TpButton` 绘制可见圆形/胶囊边界（不像原生 Material `IconButton` 自带隐形大留白），**严禁把两个及以上按钮/图标按钮以 0 间距直接塞进 `Row`**：
  - 顶栏 `actions` 由 `TpAppBar` / `BlurredAppBar` 自动按 `TpTokens.space2 (8dp)` 间隔；
  - 卡片行尾、输入框后缀、工具条或提示条中的相邻 `TpIconButton` / `TpButton` 必须显式设置 `Row(spacing: TpTokens.space1)`（紧凑操作至少 `4dp`）或 `TpTokens.space2`（标准按钮组 `8dp`），`Wrap` 必须设置 `spacing` 与 `runSpacing`。
- **`TpBottomSheet` 底部贴合 + 默认半屏封顶 + 单手势上滑全屏**：
  1. **统一底部贴合与 Edge-to-Edge 留白**：无论紧凑抽屉还是可拉伸抽屉，统一采用**底部贴合屏幕（仅顶部圆角 `24→0`，移动端全宽、桌面端居中最大 `560dp`）**，全屏拉伸时底边完全静止，键盘弹起时由抽屉容器统一抬升并移除子树的 `viewInsets.bottom`（严禁业务页二次叠加键盘高度）；严禁在滚动列表下方放置截断内容的固定 `SafeArea` / `SizedBox` 白条，列表必须 edge-to-edge 滚过手势条下方，内部滚动底边距统一采用 `TpBottomSheet.contentBottomPaddingOf(context)`（`safeBottom + 16dp`，键盘弹起时自动归为 `16dp`）。
  2. **默认高度占比封顶**：`AdaptiveNavigationScaffold.showSheet` 默认开启 `expandable: true`，所有详情/列表抽屉（课表课程详情、选择周数、Deadline 详情、课程目录详情、第三方账号详情、首页组件库、CourseBench 回复讨论、主题色与长选项选择器等）默认初始高度严格封顶在 **`TpBottomSheet.defaultInitialChildSize`（`56%` 视口高度）**；仅极简固定高度面板（如 3 项主题模式、滚轮选择器、单行备注弹窗）使用 `expandable: false`，并由组件层强制施加 `defaultMaxCompactHeightRatio`（`58%`）高度上限，严禁任何抽屉初次弹出即占满 75%–90% 屏幕。
  3. **必须拉伸全屏再滚动查看**：当内容超出初始抽屉高度时，底部显示柔和渐隐溢出提示，且由统一 `ScrollPosition` + `FrictionSimulation` 物理引擎拦截所有上滑手势——**必须先将抽屉以真实惯性平铺展开至 100% 全屏子页**（顶栏返回条与安全区全程 `C¹` 缓慢撑开、零瞬间跳动，顶圆角 `24→0`、宽度平铺全窗口覆盖背景），再无缝把剩余位移与惯性移交给内部列表滚动查看，无需二次滑动；抽屉内含 `ListView` / `SingleChildScrollView` 时必须通过 `scrollBuilder` 挂载外部 `scrollController`，严禁嵌套未绑定的独立滚动容器。
- **`TpDialog` 与带输入弹窗的输入法避让铁律**：`TpDialog`（含 `TpDialog.showInput` 与 `showAdaptiveTextInputDialog`）以及 `showTpCommandPalette` 等浮层弹窗统一内建 `AnimatedPadding(curve: TgMotion.keyboard)` 响应 `MediaQuery.viewInsetsOf(context)` + 顶部安全区，并向子树注入 `MediaQuery.removeViewInsets(removeBottom: true)`——输入法弹出时弹窗自动平滑上移且内部 `scrollable: true` 表单可滚动，严禁输入框或底部操作按钮被软键盘遮挡，业务页**禁止**再在 `TpDialog` 外层手写 `Padding(bottom: viewInsets.bottom)` 以防双重抬升。
- **`TpPopupMenuButton` / `TpContextMenuRegion`**：上下文菜单默认优先在**锚点右侧**弹出，仅当右侧可用宽度不足时自动翻转至左侧；群组头像等带圆角容器的悬停/水波纹必须正确留白或独立裁切，不得切掉头像外圈描边。
- **`TpDismissible` 滑动操作**：
  1. 前景行必须绘制不透明背景 `surfaceColor`（默认 `colors.surface`），严禁底色操作块从透明行缝隙透出。
  2. 背景必须为**两段式状态**：未达阈值前显示**浅色底 + 彩色图标文案**；越过阈值（默认 `0.32`）瞬间切换为**深饱和底色 + 白色高对比图标**并伴随 `AppHaptics` 震动与图标微弹。
- **`TpBanner`**：单行与多行提示必须图标/文字基线精确对齐，遵循语义色 `TpBannerTone`。
- **`TpFeatureGrid`**：快捷宫格图标块与下方文字必须严格水平居中对齐。
- **`TpProfileHeader` / `TpProfileAbsorptionOverlay` / `TpProfileSnapScrollPhysics`**：个人主页与「我的」页采用 Telegram 风格的独立居中大头像（`88dp`），在状态栏下方保留适度呼吸留白（`24dp`，既不贴死也不保留整条顶栏 + 20pt 大片空白），右上角配无框三点菜单按钮（`TpPopupMenuButton(icon: TpIcons.more)`），与下方设置卡片彻底剥离；滚动时由 `TpCutoutTarget.detect` 自动识别物理挖孔/灵动岛或无挖孔顶边，通过 `ValueListenable<double>` 零重建驱动：
  1. 严格对标 Telegram Android `ProfileGooeyView` + Telegram iOS `DynamicIslandBlurNode`：头像沿滚动 1:1 匀速上移并保持 1:1 正圆等比缩小直奔挖孔/灵动岛中心或无挖孔顶边上方（远离顶部时零拖尾、零变形、零误出细线）；进入表面张力临近区后由实时高斯模糊 + Alpha 阈值色阵（`ColorFilter.matrix`）生成真液态融合（Metaball）弯月面颈部并保持外轮廓始终锐利顺滑，头像内部在锐利液态剪裁内（`BlendMode.srcATop`）渐进柔焦并叠加顶部颈口暗角自然融入挖孔/顶边，吞入后弯月面自动回弹收平零残留（Reduce Motion 下自动关闭液态融合与模糊）；
  2. 用户标题与副标题/状态徽章（如 `GeekPie Uni-Auth` + `在线`）双行同步紧随头像下方 1:1 滑向顶栏左上角停靠（保证全过程零重叠碰撞，替代静态「我的」，并为右侧 `...` 预留 `dockedTitleRight: 56dp`）；
  3. 列表绑定 `TpProfileSnapScrollPhysics(snapExtent: ...)` 提供类似 Telegram 的临界阻尼磁吸式 Scroll Snap 手感，松手时绝不停留在半折叠中间态；
  4. 顶栏毛玻璃底色通过 `AdaptiveNavigationScaffold.appBarScrollStartOffset` 延迟至下方首个功能卡片（如「第三方账号」）接近顶栏时才淡入，避免打断吸附与标题滑移动画；配套 1:1 `TpProfileHeaderSkeleton`。

---

## 4. 加载态与骨架屏铁律（核心规范）

### 4.1 最高原则：1:1 组件同构，宁缺毋滥

> **严禁使用「统一万能骨架模板」去硬套不同布局的页面或卡片。骨架屏与加载后的真实 UI 结构不匹配是大忌——宁愿不做骨架，也绝不制造加载完成瞬间的布局跳动与错位。**

- **PieUI 层**：`lib/widgets/design_system/tp_skeleton.dart` 只提供同步时钟与原子骨头原语（`TpSkeletonScope`、`TpEnsureSkeletonScope`、`TpSkeleton`、`TpSkeletonText`、`TpSkeletonTransition`）；每个展示型 PieUI 组件在**自身组件文件内**维护严格 1:1 的组件骨架（`TpCellSkeleton`、`TpListRowSkeleton`、`TpAccentRowSkeleton`、`TpProgressRowSkeleton`、`TpSectionHeaderSkeleton`、`TpSectionCardSkeleton`、`TpBannerSkeleton`、`TpAvatarSkeleton`、`TpFeatureGridSkeleton`、`TpCampusCardStripSkeleton`），确保改动组件 padding/字号时骨架同步更新。
- **业务层**：每个需要骨架屏的业务卡片或页面，必须在**真实 Widget 旁就近编写专属私有骨架**（如 `_CourseCardSkeleton`、`_ScheduleWeekGridSkeleton`、`_PaymentCardLoading`），直接复用同一套外层 `TpCard`、`padding`、宽高比（如校园卡 `707/445`、付款码 `746/984`）、`TpTypography` 行高与子组件骨架，将骨架态与真实态的高度差控制在 **≤ 4dp** 内。

### 4.2 何时用骨架屏 vs 何时保留转圈 / 进度条（决策矩阵）

| 加载场景 | 必须采用的形态 | 理由与约束 |
| --- | --- | --- |
| **首次无缓存加载**，且加载后的卡片/列表/课表/详情布局稳定可预测 | **1:1 同构骨架屏** + `TpSkeletonScope` + `TpSkeletonTransition`（200ms 淡入） | 消除白屏转圈焦虑，加载完原位无缝显现、无布局跳动 |
| **已有缓存数据**时的下拉刷新 / 后台静默同步 / 切换筛选刷新 | **保持旧数据可见** + 顶部细 `TpProgressBar()` 或页头刷新图标 | **严禁**在已有数据时用骨架屏盖掉用户正在看的内容 |
| **动态表单、多态服务端表格、状态页、多步向导**（如 `academic_certificates_page`、`pnp_minor_page`、`egate_discovery`、校园卡安全设置页、请假编辑器） | **保留干净的顶部 `TpProgressBar()` 或 `TpCircularProgress` / `AdaptiveActivityIndicator`** | 真实结构随数据/权限高度变化，硬做骨架必然错位，宁缺毋滥 |
| **按钮提交、行内导出/下载、单个刷新按钮、付款码局部刷新** | `TpButton(loading: true)` 或小尺寸 `TpCircularProgress` / `AdaptiveActivityIndicator` | 局部交互反馈，不可用骨架替代 |
| **列表底部「加载更多」分页 Footer** | 小尺寸 `AdaptiveActivityIndicator` / `TpCircularProgress` | 已有主列表可见，底部仅提示追加页 |
| **确定进度任务**（APK 下载、WebView 页面加载进度） | 确定值 `TpProgressBar(progress: p)` | 已有明确百分比，优先展示真实进度 |
| **视频播放缓冲、相机扫码初始化、启动会话恢复** | `TpCircularProgress` / 原生指示器 | 媒体流或启动态非结构化内容 |

### 4.3 骨架屏实现细节清单

1. **单时钟同步**：同一屏幕/卡片内的所有 `TpSkeleton` 必须共享同一个 `TpSkeletonScope`（避免分配几十个 `AnimationController` 造成掉帧与波纹错乱）。
2. **行高精确占位**：文字占位优先使用 `TpSkeletonText(style: TpTypography.xxx(colors), widthFactor: ...)`，它按真实 `fontSize * height * textScale` 预留精确行盒高度并在其中垂直居中绘制骨头，避免文字出现时整页抖动。
3. **浅色与深色对比度**：默认骨头底色必须同时在白色 `colors.surface` 与灰底 `colors.canvas` 上清晰柔和（浅色模式基于 `surfacePressed` 向 `textMuted` 微调，深色模式基于 `surfaceSubtle`/`surfacePressed` 柔和扫光，绝不可与 `canvas` 融为一体）。
4. **防矮视口溢出**：固定高度较长的网格骨架（如课表周视图骨架）必须包裹 `SingleChildScrollView(physics: NeverScrollableScrollPhysics())` 或响应式裁切，禁止在分屏/横屏下产生黄黑条溢出。
5. **无障碍与减弱动效**：用 `TpSkeletonTransition(semanticLabel: '正在加载…')` 为读屏软件提供明确语义并屏蔽内部碎骨节点（`ExcludeSemantics`）；当 `MediaQuery.disableAnimationsOf(context)` 为 `true` 时，`TpSkeletonScope` 自动停表显示静态骨头，过渡切为无动画直切。

---

## 5. 动效语言与交互物理规范

### 5.1 统一动效词典（禁止私造魔法曲线与时长）

所有动效参数必须从 [lib/utils/motion.dart](lib/utils/motion.dart)、[lib/utils/tg_springs.dart](lib/utils/tg_springs.dart) 与 [lib/utils/adaptive_motion.dart](lib/utils/adaptive_motion.dart) 取用：

| 类别 | 令牌 | 参数 | 适用场景 |
| --- | --- | --- | --- |
| **时长网格** | `TgMotion.fast` | `150ms` | 顶栏玻璃显隐、按钮按压水波纹/颜色切换、微状态变化 |
| | `TgMotion.short` | `200ms` | `TpSkeletonTransition` 骨架→内容淡入、徽章/图标切换、`AnimatedFloat` 默认 |
| | `TgMotion.base` | `250ms` | 常规展开收起、键盘同步位移动画（`keyboardDuration`） |
| | `TgMotion.medium` | `320ms` | 主 Tab 切换（`tabsPageSwitch`）、侧栏展开收窄、首页编辑框/拖放区展开 |
| | `TgMotion.long` / `slow` | `350ms` / `420ms` | 大型模态/跨区域布局重排 |
| **核心曲线** | `TgMotion.easeOutQuint` | `Cubic(0.23, 1, 0.32, 1)` | Telegram 标志曲线：前 20% 时间走完 80% 路程、柔长尾韵；用于 Tab、骨架淡入、卡片弹出、滑入 |
| | `TgMotion.ease` | `Cubic(0.25, 0.1, 0.25, 1)` | 常规颜色、透明度与平滑过渡 |
| | `TgMotion.keyboard` | `Cubic(0.1992, 0.0106, 0.2792, 0.9103)` | 键盘升起与底部输入栏同步刚体运动 |
| **物理弹簧** | `TgSprings.modalOpen` / `modalClose` | `k=380,c=30` / `k=540,c=46.5` | 弹窗与模态层（微过冲弹入 + 临界阻尼干脆收起，`showTgMorphDialog`） |
| | `TgSprings.revealSnap` | `k=680, ratio=0.88` | `TpDismissible` 保留手势初速度的自然回弹 |
| | `TgMotion.snappySpring` / `tactileSpring` | `k=1100,r=0.82` / `k=900,r=0.72` | 选中胶囊滑动、弹窗菜单、轻触阈值反馈（**不用于普通按钮夸张缩放**） |
| **阻尼与连续追踪** | `TgMotion.rubberBand` | 渐近橡皮筋函数 | 越界拖拽弹性阻力，禁止硬撞墙截断 |
| | `AnimatedFloat` | 可中途平滑转向的懒追踪器 | 频繁变更目标值的连续状态插值，杜绝中途跳帧 |

### 5.2 手势、长按与编辑态衔接规范

- **首页编辑态长按阈值**：防止日常上下滑误触——移动端普通态进入编辑态 **`580ms`**、桌面端 **`520ms`**、移动端已处于编辑态时拖动排序 **`340ms`**。
- **状态切换尺寸衔接**：凡会引发外框大小或位置变化的交互（如首页卡片长按弹起 → 编辑框与拖动栏出现 → Bento 拖放区展开），**必须**通过受控动画平滑展开尺寸与位移，严禁生硬闪烁跳位；卡片抬起配 Telegram 风格轻弹阴影，收起平滑落位。
- **触觉反馈**：越过操作阈值（滑动激活、长按进入编辑态、复制到剪贴板、关键开关切换）统一调用 `AppHaptics`，不直接硬编码平台震动 API。

### 5.3 Reduce Motion（减弱动态效果）与 Flutter 动效安全铁律

1. **必须尊重系统减弱动效**：所有显式动画时长均通过 `appAnimationDuration(context, TgMotion.xxx)` 计算；在 `disableAnimations == true` 时归零并停止循环动画（`TpSkeletonScope`、`TpProgressBar` 不定进度条等）。
2. **严禁 `AnimatedSize(duration: Duration.zero)`**：Flutter 在 `duration == Duration.zero` 且子约束变更时会抛出 `RenderAnimatedSize was mutated in its own performLayout` 异常。凡使用 `AnimatedSize` 之处，当 `duration == Duration.zero` 时**必须直接返回 `child`，跳过 `AnimatedSize`**。
3. **禁止 `late final AnimationController` 懒初始化**：`AnimationController` 必须在 `initState()` 中初始化并在 `dispose()` 中安全释放，防止 widget 在尚未触发 `build()` 时被销毁引发 `LateInitializationError`。

---

## 6. 开发与 PR 验收清单

提交任何涉及 UI 的改动前，必须逐项核对：

- [ ] **组件合规与无手搓**：所有新增/修改 UI 均使用 PieUI 与 `context.tpColors` / `TpTokens` / `TpIcons`；无私自手搓控件，凡新增的可复用组件均已封装为 `Tp*`、符合全部 PieUI 规范（含深浅色/双密度/动效/1:1 骨架）并注册进 `PieUiGalleryPage` 后再由业务调用；`flutter test --no-pub test/architecture/design_system_guard_test.dart` 通过。
- [ ] **加载态合规**：首次无缓存加载的骨架与真实 UI 结构 1:1 匹配（高度误差 ≤ 4dp）；已有缓存刷新未用骨架覆盖旧数据；动态/表单页未硬套失配骨架；无任何通用万能模板残留。
- [ ] **动效与无障碍合规**：所有动效均使用 `TgMotion` / `TgSprings`；在 `MediaQueryData(disableAnimations: true)` 下无崩溃、无循环动画残留、无 `AnimatedSize(Duration.zero)` 风险。
- [ ] **视觉与响应式验收**：在 Light / Dark（含 AMOLED）模式下核验对比度与对齐；核验移动端窄屏（`320dp` + `2.0×` 字体）与桌面端宽屏（`≥ 960dp`）均无溢出；如新增或调整了 PieUI 基础组件，已同步更新 Gallery 展示与单测。
- [ ] **顶栏安全区与按钮间距**：所有带顶栏页面均通过 `AdaptiveNavigationScaffold` 或 `TpNavScaffold` 自动注入 `TpChromeInsetsScope`（严禁裸 `Scaffold` + `BlurredAppBar`）；空态/错误态/固定体分支均使用 `insetBodyTop: true` 或 `TpChromeSafeBody`；相邻 `TpIconButton` / `TpButton` 不得出现 0 间距紧贴（顶栏自动 `8dp`，行内至少 `4dp`）。
- [ ] **静态检查与回归**：`flutter analyze --no-pub` 0 问题，相关与全量 `flutter test --no-pub` 全部通过。
