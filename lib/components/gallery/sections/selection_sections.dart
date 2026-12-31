import 'package:flutter/material.dart';

import '../../../theme/tp_icons.dart';
import '../../../theme/tp_tokens.dart';
import '../../components.dart';
import '../gallery_models.dart';
import 'actions_sections.dart' show Wrapper;

typedef _ToggleTriple = ({bool on, bool checked, bool radio});

List<GallerySection> selectionSections(BuildContext context) =>
    <GallerySection>[
      GallerySection(
        title: '开关 / 复选 / 单选',
        description: 'Telegram 12.4 液态胶囊弹簧开关、触觉缩放勾选与单选反馈。',
        examples: <GalleryExample>[
          GalleryExample(
            title: '可交互',
            child: GalleryValue<_ToggleTriple>(
              initial: (on: true, checked: true, radio: true),
              builder: (
                BuildContext context,
                _ToggleTriple value,
                ValueChanged<_ToggleTriple> update,
              ) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    TpSwitch(
                      value: value.on,
                      onChanged: (bool next) => update((
                        on: next,
                        checked: value.checked,
                        radio: value.radio,
                      ),),
                    ),
                    const SizedBox(width: TpTokens.space5),
                    TpCheckbox(
                      value: value.checked,
                      onChanged: (bool next) => update((
                        on: value.on,
                        checked: next,
                        radio: value.radio,
                      ),),
                    ),
                    const SizedBox(width: TpTokens.space5),
                    TpRadio(
                      value: value.radio,
                      onChanged: (bool next) => update((
                        on: value.on,
                        checked: value.checked,
                        radio: next,
                      ),),
                    ),
                  ],
                );
              },
            ),
          ),
          GalleryExample(
            title: '禁用',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TpSwitch(value: true, enabled: false, onChanged: (_) {}),
                const SizedBox(width: TpTokens.space5),
                TpCheckbox(value: true, enabled: false, onChanged: (_) {}),
                const SizedBox(width: TpTokens.space5),
                TpRadio(value: true, enabled: false, onChanged: (_) {}),
              ],
            ),
          ),
        ],
      ),
      GallerySection(
        title: '单选组 TpRadioGroup',
        examples: <GalleryExample>[
          GalleryExample(
            title: '三选一',
            child: GalleryValue<String>(
              initial: '标准',
              builder: (
                BuildContext context,
                String value,
                ValueChanged<String> update,
              ) {
                return Wrapper(
                  child: TpRadioGroup<String>(
                    value: value,
                    onChanged: update,
                    options: const <TpRadioOption<String>>[
                      TpRadioOption(
                        value: '标准',
                        label: '标准提醒',
                        subtitle: '按 Deadline 提前 1 天',
                      ),
                      TpRadioOption(
                        value: '提前',
                        label: '提前提醒',
                        subtitle: '提前 3 天',
                      ),
                      TpRadioOption(value: '关闭', label: '不提醒'),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
      GallerySection(
        title: '标签 TpChip',
        examples: <GalleryExample>[
          GalleryExample(
            title: 'choice / filter / action / 可删除',
            child: Wrap(
              spacing: TpTokens.space2,
              runSpacing: TpTokens.space2,
              alignment: WrapAlignment.center,
              children: <Widget>[
                TpChip(label: '已选中', selected: true, onTap: () {}),
                TpChip(label: '未选中', onTap: () {}),
                TpChip(
                  label: '筛选',
                  variant: TpChipVariant.filter,
                  selected: true,
                  onTap: () {},
                ),
                TpChip(
                  label: '操作',
                  variant: TpChipVariant.action,
                  icon: TpIcons.add,
                  onTap: () {},
                ),
                TpChip(label: '可删除', onDeleted: () {}),
                const TpChip(label: '禁用', enabled: false),
              ],
            ),
          ),
        ],
      ),
      GallerySection(
        title: '下拉 TpSelect / 多选 TpMultiSelect',
        examples: <GalleryExample>[
          GalleryExample(
            title: '单选与多选',
            child: GalleryValue<String>(
              initial: 'B',
              builder: (
                BuildContext context,
                String level,
                ValueChanged<String> setLevel,
              ) {
                return GalleryValue<Set<String>>(
                  initial: const <String>{'A', 'C'},
                  builder: (
                    BuildContext context,
                    Set<String> values,
                    ValueChanged<Set<String>> setValues,
                  ) {
                    return Wrapper(
                      child: Column(
                        children: <Widget>[
                          TpSelect<String>(
                            label: '等级',
                            placeholder: '请选择等级',
                            value: level,
                            onChanged: setLevel,
                            options: const <TpSelectOption<String>>[
                              TpSelectOption(
                                value: 'A',
                                label: 'A 级',
                                icon: TpIcons.star,
                              ),
                              TpSelectOption(
                                value: 'B',
                                label: 'B 级',
                                icon: TpIcons.star,
                              ),
                              TpSelectOption(
                                value: 'C',
                                label: 'C 级',
                                icon: TpIcons.star,
                              ),
                            ],
                          ),
                          const SizedBox(height: TpTokens.space3),
                          TpMultiSelect<String>(
                            label: '关注的模块',
                            values: values,
                            onChanged: setValues,
                            options: const <TpMultiSelectOption<String>>[
                              TpMultiSelectOption(value: 'A', label: '课程'),
                              TpMultiSelectOption(value: 'B', label: 'Deadline'),
                              TpMultiSelectOption(value: 'C', label: '校园卡'),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
      GallerySection(
        title: '滑块 TpSlider / TpRangeSlider',
        examples: <GalleryExample>[
          GalleryExample(
            title: '单值 / 区间',
            child: GalleryValue<double>(
              initial: 0.4,
              builder: (
                BuildContext context,
                double value,
                ValueChanged<double> setValue,
              ) {
                return GalleryValue<RangeValues>(
                  initial: const RangeValues(0.2, 0.7),
                  builder: (
                    BuildContext context,
                    RangeValues range,
                    ValueChanged<RangeValues> setRange,
                  ) {
                    return Wrapper(
                      child: Column(
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: TpSlider(
                                  value: value,
                                  onChanged: setValue,
                                ),
                              ),
                              SizedBox(
                                width: 44,
                                child: Text('${(value * 100).round()}%'),
                              ),
                            ],
                          ),
                          TpRangeSlider(
                            values: range,
                            onChanged: setRange,
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ];
