import 'package:flutter/material.dart';

import '../../../theme/tp_icons.dart';
import '../../../theme/tp_tokens.dart';
import '../../components.dart';
import '../gallery_models.dart';
import 'actions_sections.dart' show Wrapper;

List<GallerySection> inputSections(BuildContext context) => <GallerySection>[
  GallerySection(
    title: '输入框 TpTextField / TpTextFieldGroup',
    description: 'Telegram / Material 3 轮廓浮动标签、内绘聚焦环（零尺寸抖动）、辅助提示、字数计数与胶囊搜索栏。',
    examples: <GalleryExample>[
      const GalleryExample(
        title: '浮动标签 / 辅助说明 / 计数 / 错误',
        child: Wrapper(
          child: Column(
            children: <Widget>[
              TpTextField(
                label: '昵称',
                hintText: '输入展示名称',
                helperText: '将在课程评价与群组中显示',
                maxLength: 20,
              ),
              SizedBox(height: TpTokens.space3),
              TpTextField(
                label: '校园邮箱',
                hintText: 'name@shanghaitech.edu.cn',
                prefixIcon: TpIcons.messageCircle,
              ),
              SizedBox(height: TpTokens.space3),
              TpTextField(
                label: '预算上限',
                prefixText: '¥',
                suffixText: '元/月',
                keyboardType: TextInputType.number,
              ),
              SizedBox(height: TpTokens.space3),
              TpTextField(
                label: '学号',
                hintText: '请输入学号',
                errorText: '该项不能为空',
              ),
            ],
          ),
        ),
      ),
      GalleryExample(
        title: '密码 / 胶囊搜索 / 多行文本域 / 禁用',
        child: Wrapper(
          child: Column(
            children: <Widget>[
              const TpTextField.password(label: '密码'),
              const SizedBox(height: TpTokens.space3),
              TpTextField.search(
                hintText: '搜索课程、同学',
                onChanged: (String value) {},
              ),
              const SizedBox(height: TpTokens.space3),
              TpTextField.search(
                hintText: '悬浮搜索胶囊（elevated: true）',
                elevated: true,
                onChanged: (String value) {},
              ),
              const SizedBox(height: TpTokens.space3),
              const TpTextField.area(
                label: '请假说明',
                hintText: '请输入具体原因…',
                maxLength: 200,
              ),
              const SizedBox(height: TpTokens.space3),
              const TpTextField(label: '只读/禁用', initialValue: '20260001', enabled: false),
            ],
          ),
        ),
      ),
      const GalleryExample(
        title: '分组输入栈 TpTextFieldGroup',
        child: Wrapper(
          child: TpTextFieldGroup(
            label: '统一身份认证',
            footer: '学号与密码仅保存在本机安全存储中',
            items: <TpTextFieldGroupItem>[
              TpTextFieldGroupItem(
                hintText: '学号',
                prefixIcon: TpIcons.profile,
                textInputAction: TextInputAction.next,
              ),
              TpTextFieldGroupItem(
                hintText: '密码',
                prefixIcon: TpIcons.lock,
                obscureText: true,
                textInputAction: TextInputAction.done,
              ),
            ],
          ),
        ),
      ),
    ],
  ),
  const GallerySection(
    title: '折叠与悬浮搜索 TpFloatingSearchHost',
    description:
        'Telegram 主页风格：顶栏下方胶囊搜索随滚动隐藏，顶栏右侧动画显现搜索图标；下拉或点击图标滑出带阴影悬浮胶囊，不遮挡下方内容。',
    examples: <GalleryExample>[
      GalleryExample(
        title: '滚动隐藏 + 下拉/图标呼出悬浮搜索',
        child: _FloatingSearchGalleryDemo(),
      ),
    ],
  ),
  GallerySection(
    title: '表单校验 TpTextFormField',
    description: '绑定 Form + validator，支持 initialValue 与清除同步。',
    examples: <GalleryExample>[
      GalleryExample(
        title: '必填校验',
        child: GalleryValue<bool>(
          initial: false,
          builder: (
            BuildContext context,
            bool submitted,
            ValueChanged<bool> setSubmitted,
          ) {
            return Wrapper(
              child: Form(
                child: Column(
                  children: <Widget>[
                    TpTextFormField(
                      label: '用户名',
                      hintText: '至少 3 个字符',
                      autovalidateMode: submitted
                          ? AutovalidateMode.always
                          : AutovalidateMode.disabled,
                      validator: (String? value) =>
                          (value ?? '').length < 3 ? '至少 3 个字符' : null,
                    ),
                    const SizedBox(height: TpTokens.space3),
                    TpButton(
                      label: '提交',
                      expand: true,
                      onPressed: () => setSubmitted(true),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ],
  ),
  GallerySection(
    title: '日期 / 年月 / 滚轮 TpDatePickerField / TpWheelPickerField',
    examples: <GalleryExample>[
      GalleryExample(
        title: '单日、日期范围、年月、时间与通用滚轮',
        child: GalleryValue<DateTime?>(
          initial: null,
          builder: (
            BuildContext context,
            DateTime? date,
            ValueChanged<DateTime?> setDate,
          ) {
            return GalleryValue<DateTimeRange?>(
              initial: null,
              builder: (
                BuildContext context,
                DateTimeRange? range,
                ValueChanged<DateTimeRange?> setRange,
              ) {
                return GalleryValue<TpYearMonth?>(
                  initial: const TpYearMonth(2026, 9),
                  builder: (
                    BuildContext context,
                    TpYearMonth? ym,
                    ValueChanged<TpYearMonth?> setYm,
                  ) {
                    return GalleryValue<TimeOfDay?>(
                      initial: null,
                      builder: (
                        BuildContext context,
                        TimeOfDay? time,
                        ValueChanged<TimeOfDay?> setTime,
                      ) {
                        return GalleryValue<String>(
                          initial: '2026 春季学期',
                          builder: (
                            BuildContext context,
                            String term,
                            ValueChanged<String> setTerm,
                          ) {
                            return Wrapper(
                              child: Column(
                                children: <Widget>[
                                  TpDatePickerField(
                                    label: 'Deadline',
                                    value: date,
                                    onChanged: setDate,
                                  ),
                                  const SizedBox(height: TpTokens.space3),
                                  TpDateRangePickerField(
                                    label: '假期出行时段',
                                    value: range,
                                    onChanged: setRange,
                                  ),
                                  const SizedBox(height: TpTokens.space3),
                                  TpMonthYearPickerField(
                                    label: '补助账单月份',
                                    value: ym,
                                    onChanged: setYm,
                                  ),
                                  const SizedBox(height: TpTokens.space3),
                                  TpTimePickerField(
                                    label: '提醒时间',
                                    value: time,
                                    onChanged: setTime,
                                  ),
                                  const SizedBox(height: TpTokens.space3),
                                  TpWheelPickerField<String>(
                                    label: '学期滚轮选择',
                                    prefixIcon: TpIcons.schedule,
                                    value: term,
                                    items: const <String>[
                                      '2025 秋季学期',
                                      '2026 春季学期',
                                      '2026 暑期小学期',
                                      '2026 秋季学期',
                                    ],
                                    labelBuilder: (String s) => s,
                                    onChanged: setTerm,
                                  ),
                                ],
                              ),
                            );
                          },
                        );
                      },
                    );
                  },
                );
              },
            );
          },
        ),
      ),
    ],
  ),
];

class _FloatingSearchGalleryDemo extends StatefulWidget {
  const _FloatingSearchGalleryDemo();

  @override
  State<_FloatingSearchGalleryDemo> createState() =>
      _FloatingSearchGalleryDemoState();
}

class _FloatingSearchGalleryDemoState
    extends State<_FloatingSearchGalleryDemo> {
  final TpFloatingSearchController _search = TpFloatingSearchController();
  String _query = '';

  static const List<String> _items = <String>[
    '课程录播',
    'E云课堂',
    '校园卡',
    '场馆预约',
    '活动场馆',
    '培养计划',
    '成绩与 GPA',
    'CourseBench 评教',
    '本科课程目录',
    '校园岗位',
  ];

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final List<String> filtered = _query.isEmpty
        ? _items
        : _items
            .where((String item) => item.toLowerCase().contains(_query))
            .toList();

    return ClipRRect(
      borderRadius: BorderRadius.circular(TpTokens.radiusM),
      child: SizedBox(
        height: 280,
        child: Scaffold(
          appBar: TpAppBar(
            title: '校园服务示例',
            glass: false,
            actions: <Widget>[
              TpFloatingSearchAction(
                controller: _search,
                tooltip: '搜索服务',
              ),
            ],
          ),
          body: TpFloatingSearchHost(
            controller: _search,
            hintText: '搜索校园服务',
            onChanged: (String v) =>
                setState(() => _query = v.trim().toLowerCase()),
            onClear: () => setState(() => _query = ''),
            child: ListView(
              padding: const EdgeInsets.all(TpTokens.space3),
              children: <Widget>[
                TpFloatingSearchInline(
                  controller: _search,
                  hintText: '搜索校园服务',
                  onChanged: (String v) =>
                      setState(() => _query = v.trim().toLowerCase()),
                  onClear: () => setState(() => _query = ''),
                ),
                const SizedBox(height: TpTokens.space3),
                TpCard(
                  child: Column(
                    children: <Widget>[
                      for (var i = 0; i < filtered.length; i++)
                        TpCell(
                          title: filtered[i],
                          showDivider: i < filtered.length - 1,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
