import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Category buckets for organizing widgets inside the Home Widget Gallery.
enum HomeWidgetGroup {
  core('核心主页'),
  academics('学业与课程'),
  life('日常办事'),
  activities('活动与岗位'),
  special('专项事务');

  const HomeWidgetGroup(this.label);

  final String label;
}

/// Supported customizable widgets on the Home dashboard.
enum HomeWidgetId {
  campusCard('campus_card'),
  todayCourses('today_courses'),
  deadlines('deadlines'),
  quickActions('quick_actions'),
  campusGrades('campus_grades'),
  campusStudyPlan('campus_study_plan'),
  campusBlackboard('campus_blackboard'),
  campusElrcRecordings('campus_elrc_recordings'),
  campusEcourse('campus_ecourse'),
  campusCourseCatalog('campus_course_catalog'),
  campusCourseBench('campus_coursebench'),
  campusCertificates('campus_certificates'),
  campusOaGym('campus_oa_gym'),
  campusStudentLeave('campus_student_leave'),
  campusHolidayTravel('campus_holiday_travel'),
  campusCounseling('campus_counseling'),
  campusLibrary('campus_library'),
  campusActivities('campus_egate_xshd'),
  campusActivityVenues('campus_egate_activity_venues'),
  campusJobs('campus_jobs'),
  campusStudentAllowance('campus_student_allowance'),
  campusPnpMinor('campus_pnp_minor');

  const HomeWidgetId(this.key);

  /// Stable serialized identifier stored in [SharedPreferences].
  final String key;

  List<HomeWidgetSize> get sizes => switch (this) {
        campusCard => const [],
        campusEcourse => const [HomeWidgetSize.small, HomeWidgetSize.medium],
        _ => HomeWidgetSize.values,
      };

  HomeWidgetSize get defaultSize =>
      this == quickActions ? HomeWidgetSize.large : HomeWidgetSize.medium;

  static HomeWidgetId? fromKey(Object? raw) {
    if (raw is! String) return null;
    for (final value in values) {
      if (value.key == raw) return value;
    }
    return null;
  }
}

/// Controls how much information a Home widget displays in its column.
enum HomeWidgetSize {
  small('小号'),
  medium('中号'),
  large('大号');

  const HomeWidgetSize(this.label);

  final String label;
}

Map<HomeWidgetId, HomeWidgetSize> _parseWidgetSizes(Object? value) {
  if (value is! Map) return const {};
  return {
    for (final id in HomeWidgetId.values)
      for (final size in id.sizes)
        if (value[id.key] == size.name) id: size,
  };
}

Map<HomeWidgetId, HomeWidgetSize> _customWidgetSizes(
  Map<HomeWidgetId, HomeWidgetSize> sizes,
) =>
    Map.unmodifiable({
      for (final MapEntry(:key, :value) in sizes.entries)
        if (key.sizes.contains(value) && value != key.defaultSize) key: value,
    });

/// Visual density style for the Home campus card widget.
enum HomeCampusCardStyle {
  full('full'),
  compact('compact');

  const HomeCampusCardStyle(this.key);

  final String key;

  static HomeCampusCardStyle fromKey(
    Object? raw, {
    required HomeCampusCardStyle fallback,
  }) {
    if (raw is! String) return fallback;
    for (final value in values) {
      if (value.key == raw) return value;
    }
    return fallback;
  }
}

/// Column buckets used by the desktop 2-column Bento layout.
enum HomeBentoColumn { primary, secondary }

/// Static display metadata for a customizable Home widget.
@immutable
class HomeWidgetMeta {
  const HomeWidgetMeta({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.defaultDesktopColumn,
    required this.group,
    this.featureId,
    this.keywords = const [],
  });

  final HomeWidgetId id;
  final String title;
  final String subtitle;
  final HomeBentoColumn defaultDesktopColumn;
  final HomeWidgetGroup group;
  final String? featureId;
  final List<String> keywords;
}

const Map<HomeWidgetId, HomeWidgetMeta> homeWidgetCatalog = {
  HomeWidgetId.campusCard: HomeWidgetMeta(
    id: HomeWidgetId.campusCard,
    title: '校园卡',
    subtitle: '余额展示与付款码快捷入口',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.core,
    featureId: 'campus_card',
    keywords: ['ecard', 'xiaoyuanka', '付款码', '钱包'],
  ),
  HomeWidgetId.todayCourses: HomeWidgetMeta(
    id: HomeWidgetId.todayCourses,
    title: '今日课程',
    subtitle: '当天课表进度、教室与教师信息',
    defaultDesktopColumn: HomeBentoColumn.primary,
    group: HomeWidgetGroup.core,
    keywords: ['课表', 'schedule', '课程'],
  ),
  HomeWidgetId.deadlines: HomeWidgetMeta(
    id: HomeWidgetId.deadlines,
    title: '待办截止',
    subtitle: '近期作业、自定义事项与考试倒计时',
    defaultDesktopColumn: HomeBentoColumn.primary,
    group: HomeWidgetGroup.core,
    keywords: ['ddl', 'deadlines', '作业', '考试'],
  ),
  HomeWidgetId.quickActions: HomeWidgetMeta(
    id: HomeWidgetId.quickActions,
    title: '快捷入口',
    subtitle: '常用校园服务与工具固定入口',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.core,
    keywords: ['quick', 'shortcut', '工具'],
  ),
  HomeWidgetId.campusGrades: HomeWidgetMeta(
    id: HomeWidgetId.campusGrades,
    title: '成绩与 GPA',
    subtitle: '总绩点、已获学分与近期课程成绩概览',
    defaultDesktopColumn: HomeBentoColumn.primary,
    group: HomeWidgetGroup.academics,
    featureId: 'grades',
    keywords: ['gpa', '绩点', '成绩', 'chengji'],
  ),
  HomeWidgetId.campusStudyPlan: HomeWidgetMeta(
    id: HomeWidgetId.campusStudyPlan,
    title: '培养计划',
    subtitle: '修读学分进度与分类达标状态',
    defaultDesktopColumn: HomeBentoColumn.primary,
    group: HomeWidgetGroup.academics,
    featureId: 'study_plan',
    keywords: ['培养计划', '培养方案', '学分', 'study plan', 'peiyang'],
  ),
  HomeWidgetId.campusBlackboard: HomeWidgetMeta(
    id: HomeWidgetId.campusBlackboard,
    title: 'Blackboard 课程',
    subtitle: '最新学期课程直达与最新公告速览',
    defaultDesktopColumn: HomeBentoColumn.primary,
    group: HomeWidgetGroup.academics,
    featureId: 'blackboard',
    keywords: ['blackboard', 'bb', 'elearning', '课件', '公告'],
  ),
  HomeWidgetId.campusElrcRecordings: HomeWidgetMeta(
    id: HomeWidgetId.campusElrcRecordings,
    title: '课程录播',
    subtitle: '进入课程录播查找已发布的课堂回放',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.academics,
    featureId: 'elrc_recordings',
    keywords: ['elrc', 'recordings', 'lubo', '回放', '录播'],
  ),
  HomeWidgetId.campusEcourse: HomeWidgetMeta(
    id: HomeWidgetId.campusEcourse,
    title: 'E云课堂',
    subtitle: '查看已同步的作业与截止时间',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.academics,
    featureId: 'ecourse',
    keywords: ['ecourse', 'classroom', 'yunketang', '云课堂'],
  ),
  HomeWidgetId.campusCourseCatalog: HomeWidgetMeta(
    id: HomeWidgetId.campusCourseCatalog,
    title: '本科课程目录',
    subtitle: '重新运行近期课程搜索，或进入本科课程目录',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.academics,
    featureId: 'course_catalog',
    keywords: ['课程目录', '选课', 'catalog', '搜课', 'kecheng'],
  ),
  HomeWidgetId.campusCourseBench: HomeWidgetMeta(
    id: HomeWidgetId.campusCourseBench,
    title: 'CourseBench 评教',
    subtitle: '查看已缓存的热门课程评分与最新评教',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.academics,
    featureId: 'coursebench',
    keywords: ['coursebench', '评教', '课程评价', '评分', 'pingjiao'],
  ),
  HomeWidgetId.campusCertificates: HomeWidgetMeta(
    id: HomeWidgetId.campusCertificates,
    title: '成绩单与证明',
    subtitle: '成绩单、GPA 排名与证明申请记录概览',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.academics,
    featureId: 'academic_certificates',
    keywords: ['成绩单', '排名', '证明', 'transcript', 'certificate'],
  ),
  HomeWidgetId.campusOaGym: HomeWidgetMeta(
    id: HomeWidgetId.campusOaGym,
    title: '场馆预约',
    subtitle: '按运动项目查询场地和可预约时段',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.life,
    featureId: 'oa_gym',
    keywords: ['gym', 'changguan', '体育', '羽毛球', '健身'],
  ),
  HomeWidgetId.campusStudentLeave: HomeWidgetMeta(
    id: HomeWidgetId.campusStudentLeave,
    title: '学生请假',
    subtitle: '最近请假审批状态与申请历史速览',
    defaultDesktopColumn: HomeBentoColumn.primary,
    group: HomeWidgetGroup.life,
    featureId: 'student_leave',
    keywords: ['qingjia', 'leave', '请假'],
  ),
  HomeWidgetId.campusHolidayTravel: HomeWidgetMeta(
    id: HomeWidgetId.campusHolidayTravel,
    title: '节假日离返校',
    subtitle: '最近假期去向登记与返校状态追踪',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.life,
    featureId: 'holiday_travel',
    keywords: ['节假日', '离校', '返校', 'travel', 'holiday'],
  ),
  HomeWidgetId.campusCounseling: HomeWidgetMeta(
    id: HomeWidgetId.campusCounseling,
    title: '心理咨询',
    subtitle: '查看排班与个人预约（不持久化个人记录）',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.life,
    featureId: 'counseling',
    keywords: ['心理', '咨询', '辅导', 'counseling', 'xin li', 'zi xun', '预约'],
  ),
  HomeWidgetId.campusLibrary: HomeWidgetMeta(
    id: HomeWidgetId.campusLibrary,
    title: '图书馆预约',
    subtitle: '讨论室、个人研习室与静音舱快速预约',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.life,
    featureId: 'library_reservation',
    keywords: ['图书馆', '讨论室', '研习室', '静音舱', 'library', 'tushuguan', '预约'],
  ),
  HomeWidgetId.campusActivities: HomeWidgetMeta(
    id: HomeWidgetId.campusActivities,
    title: '学生活动',
    subtitle: '近期活动签到记录与扫码签到入口',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.activities,
    featureId: 'egate_xshd',
    keywords: ['egate', 'huodong', '活动报名', '签到'],
  ),
  HomeWidgetId.campusActivityVenues: HomeWidgetMeta(
    id: HomeWidgetId.campusActivityVenues,
    title: '活动场馆',
    subtitle: '按日期查看时段并填写场馆预约申请',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.activities,
    featureId: 'egate_activity_venues',
    keywords: ['场馆预约', '场馆借用', '琴房', '活动中心', 'venue'],
  ),
  HomeWidgetId.campusJobs: HomeWidgetMeta(
    id: HomeWidgetId.campusJobs,
    title: '校园岗位',
    subtitle: '助教与勤工助学开放岗位速览',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.activities,
    featureId: 'campus_jobs',
    keywords: ['勤工', '助教', '兼职', 'ta', 'job', '工资'],
  ),
  HomeWidgetId.campusStudentAllowance: HomeWidgetMeta(
    id: HomeWidgetId.campusStudentAllowance,
    title: '学生津贴',
    subtitle: '近三个月补助实发金额按需查询',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.special,
    featureId: 'student_allowance',
    keywords: ['jintie', 'allowance', '补助', '津贴'],
  ),
  HomeWidgetId.campusPnpMinor: HomeWidgetMeta(
    id: HomeWidgetId.campusPnpMinor,
    title: 'P/NP 与辅修',
    subtitle: 'P/NP 与辅修申请窗口及提交记录',
    defaultDesktopColumn: HomeBentoColumn.secondary,
    group: HomeWidgetGroup.special,
    featureId: 'pnp_minor',
    keywords: ['pnp', 'p/np', '辅修', 'minor', 'fuxiu'],
  ),
};

HomeWidgetMeta homeWidgetMetaFor(HomeWidgetId id) => homeWidgetCatalog[id]!;

List<HomeWidgetId> _parseUniqueWidgetList(
  Object? raw, {
  Set<HomeWidgetId>? seen,
}) {
  if (raw is! List) return const [];
  final tracker = seen ?? <HomeWidgetId>{};
  final result = <HomeWidgetId>[];
  for (final item in raw) {
    final parsed = HomeWidgetId.fromKey(item);
    if (parsed != null && tracker.add(parsed)) {
      result.add(parsed);
    }
  }
  return result;
}

/// Single-column widget arrangement and preferences for narrow/mobile viewports.
@immutable
class HomeMobileLayout {
  HomeMobileLayout({
    required List<HomeWidgetId> order,
    this.campusCardStyle = defaultCampusCardStyle,
    Map<HomeWidgetId, HomeWidgetSize> widgetSizes = const {},
  })  : order = List<HomeWidgetId>.unmodifiable(_dedupe(order)),
        widgetSizes = _customWidgetSizes(widgetSizes);

  factory HomeMobileLayout.defaults() => HomeMobileLayout(
        order: defaultOrder,
        campusCardStyle: defaultCampusCardStyle,
      );

  static const List<HomeWidgetId> defaultOrder = [
    HomeWidgetId.campusCard,
    HomeWidgetId.todayCourses,
    HomeWidgetId.deadlines,
    HomeWidgetId.quickActions,
  ];

  static const HomeCampusCardStyle defaultCampusCardStyle =
      HomeCampusCardStyle.compact;

  final List<HomeWidgetId> order;
  final HomeCampusCardStyle campusCardStyle;
  final Map<HomeWidgetId, HomeWidgetSize> widgetSizes;

  HomeWidgetSize sizeOf(HomeWidgetId id) => widgetSizes[id] ?? id.defaultSize;

  HomeMobileLayout withWidgetSize(HomeWidgetId id, HomeWidgetSize size) =>
      copyWith(widgetSizes: {...widgetSizes, id: size});

  bool get isEmpty => order.isEmpty;

  bool contains(HomeWidgetId id) => order.contains(id);

  List<HomeWidgetId> get availableToAdd => [
        for (final id in HomeWidgetId.values)
          if (!order.contains(id)) id,
      ];

  HomeMobileLayout copyWith({
    List<HomeWidgetId>? order,
    HomeCampusCardStyle? campusCardStyle,
    Map<HomeWidgetId, HomeWidgetSize>? widgetSizes,
  }) =>
      HomeMobileLayout(
        order: order ?? this.order,
        campusCardStyle: campusCardStyle ?? this.campusCardStyle,
        widgetSizes: widgetSizes ?? this.widgetSizes,
      );

  /// Reorders using Flutter's [ReorderableListView] index convention
  /// (`oldIndex < newIndex` adjusts `newIndex` down by 1).
  HomeMobileLayout reorder(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= order.length) return this;
    var target = newIndex.clamp(0, order.length);
    if (oldIndex < target) {
      target -= 1;
    }
    if (target == oldIndex) return this;
    final next = order.toList();
    final item = next.removeAt(oldIndex);
    next.insert(target, item);
    return copyWith(order: next);
  }

  /// Shifts [id] up (`delta < 0`) or down (`delta > 0`) within [order].
  HomeMobileLayout moveBy(HomeWidgetId id, int delta) {
    final oldIndex = order.indexOf(id);
    if (oldIndex < 0 || delta == 0) return this;
    final target = (oldIndex + delta).clamp(0, order.length - 1);
    if (target == oldIndex) return this;
    final next = order.toList();
    final item = next.removeAt(oldIndex);
    next.insert(target, item);
    return copyWith(order: next);
  }

  HomeMobileLayout removeWidget(HomeWidgetId id) {
    if (!order.contains(id)) return this;
    return copyWith(
      order: [
        for (final item in order)
          if (item != id) item,
      ],
    );
  }

  HomeMobileLayout addWidget(HomeWidgetId id, {int? atIndex}) {
    if (order.contains(id)) return this;
    final next = order.toList();
    final insertAt = (atIndex ?? next.length).clamp(0, next.length);
    next.insert(insertAt, id);
    return copyWith(order: next);
  }

  Map<String, dynamic> toJson() => {
        'v': 1,
        'order': [for (final id in order) id.key],
        'campusCardStyle': campusCardStyle.key,
        if (widgetSizes.isNotEmpty)
          'widgetSizes': {
            for (final MapEntry(:key, :value) in widgetSizes.entries) key.key: value.name,
          },
      };

  String encode() => jsonEncode(toJson());

  static HomeMobileLayout decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return HomeMobileLayout.defaults();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return HomeMobileLayout.defaults();
      }
      if (!decoded.containsKey('order') || decoded['order'] is! List) {
        return HomeMobileLayout.defaults();
      }
      final order = _parseUniqueWidgetList(decoded['order']);
      final style = HomeCampusCardStyle.fromKey(
        decoded['campusCardStyle'],
        fallback: defaultCampusCardStyle,
      );
      return HomeMobileLayout(
        order: order,
        campusCardStyle: style,
        widgetSizes: _parseWidgetSizes(decoded['widgetSizes']),
      );
    } catch (_) {
      return HomeMobileLayout.defaults();
    }
  }

  static List<HomeWidgetId> _dedupe(List<HomeWidgetId> items) {
    final seen = <HomeWidgetId>{};
    return [
      for (final item in items)
        if (seen.add(item)) item,
    ];
  }

  @override
  bool operator ==(Object other) =>
      other is HomeMobileLayout &&
      other.campusCardStyle == campusCardStyle &&
      mapEquals(other.widgetSizes, widgetSizes) &&
      listEquals(other.order, order);

  @override
  int get hashCode => Object.hash(
        campusCardStyle,
        Object.hashAll(order),
        Object.hashAllUnordered(
          widgetSizes.entries.map((entry) => Object.hash(entry.key, entry.value)),
        ),
      );
}

/// Dual-column Bento widget arrangement and preferences for wide/desktop views.
@immutable
class HomeDesktopLayout {
  const HomeDesktopLayout._({
    required this.primary,
    required this.secondary,
    required this.campusCardStyle,
    required this.widgetSizes,
  });

  factory HomeDesktopLayout({
    required List<HomeWidgetId> primary,
    required List<HomeWidgetId> secondary,
    HomeCampusCardStyle campusCardStyle = defaultCampusCardStyle,
    Map<HomeWidgetId, HomeWidgetSize> widgetSizes = const {},
  }) {
    final seen = <HomeWidgetId>{};
    final cleanPrimary = <HomeWidgetId>[
      for (final id in primary)
        if (seen.add(id)) id,
    ];
    final cleanSecondary = <HomeWidgetId>[
      for (final id in secondary)
        if (seen.add(id)) id,
    ];
    return HomeDesktopLayout._(
      primary: List<HomeWidgetId>.unmodifiable(cleanPrimary),
      secondary: List<HomeWidgetId>.unmodifiable(cleanSecondary),
      campusCardStyle: campusCardStyle,
      widgetSizes: _customWidgetSizes(widgetSizes),
    );
  }

  factory HomeDesktopLayout.defaults() => HomeDesktopLayout(
        primary: defaultPrimary,
        secondary: defaultSecondary,
        campusCardStyle: defaultCampusCardStyle,
      );

  static const List<HomeWidgetId> defaultPrimary = [
    HomeWidgetId.todayCourses,
    HomeWidgetId.deadlines,
  ];

  static const List<HomeWidgetId> defaultSecondary = [
    HomeWidgetId.campusCard,
    HomeWidgetId.quickActions,
  ];

  static const HomeCampusCardStyle defaultCampusCardStyle =
      HomeCampusCardStyle.full;

  final List<HomeWidgetId> primary;
  final List<HomeWidgetId> secondary;
  final HomeCampusCardStyle campusCardStyle;
  final Map<HomeWidgetId, HomeWidgetSize> widgetSizes;

  HomeWidgetSize sizeOf(HomeWidgetId id) => widgetSizes[id] ?? id.defaultSize;

  HomeDesktopLayout withWidgetSize(HomeWidgetId id, HomeWidgetSize size) =>
      copyWith(widgetSizes: {...widgetSizes, id: size});

  bool get isEmpty => primary.isEmpty && secondary.isEmpty;

  bool contains(HomeWidgetId id) =>
      primary.contains(id) || secondary.contains(id);

  List<HomeWidgetId> get availableToAdd => [
        for (final id in HomeWidgetId.values)
          if (!contains(id)) id,
      ];

  List<HomeWidgetId> columnItems(HomeBentoColumn column) => switch (column) {
        HomeBentoColumn.primary => primary,
        HomeBentoColumn.secondary => secondary,
      };

  HomeBentoColumn? columnOf(HomeWidgetId id) {
    if (primary.contains(id)) return HomeBentoColumn.primary;
    if (secondary.contains(id)) return HomeBentoColumn.secondary;
    return null;
  }

  int indexOf(HomeWidgetId id) {
    final pIdx = primary.indexOf(id);
    if (pIdx >= 0) return pIdx;
    return secondary.indexOf(id);
  }

  HomeDesktopLayout copyWith({
    List<HomeWidgetId>? primary,
    List<HomeWidgetId>? secondary,
    HomeCampusCardStyle? campusCardStyle,
    Map<HomeWidgetId, HomeWidgetSize>? widgetSizes,
  }) =>
      HomeDesktopLayout(
        primary: primary ?? this.primary,
        secondary: secondary ?? this.secondary,
        campusCardStyle: campusCardStyle ?? this.campusCardStyle,
        widgetSizes: widgetSizes ?? this.widgetSizes,
      );

  /// Moves [id] to drop slot [slotIndex] in [targetColumn].
  ///
  /// [slotIndex] follows pre-removal insertion slot semantics (`0..len`):
  /// dropping below an item's own slot in the same column adjusts by `-1`.
  HomeDesktopLayout moveToSlot(
    HomeWidgetId id,
    HomeBentoColumn targetColumn,
    int slotIndex,
  ) {
    final sourceColumn = columnOf(id);
    if (sourceColumn == null) {
      return addWidget(id, column: targetColumn, atIndex: slotIndex);
    }

    final nextPrimary = primary.toList();
    final nextSecondary = secondary.toList();
    final sourceList =
        sourceColumn == HomeBentoColumn.primary ? nextPrimary : nextSecondary;
    final targetList =
        targetColumn == HomeBentoColumn.primary ? nextPrimary : nextSecondary;

    final oldIndex = sourceList.indexOf(id);
    var insertAt = slotIndex.clamp(0, targetList.length);
    if (sourceColumn == targetColumn && oldIndex < insertAt) {
      insertAt -= 1;
    }
    if (sourceColumn == targetColumn && oldIndex == insertAt) {
      return this;
    }
    sourceList.removeAt(oldIndex);
    targetList.insert(insertAt.clamp(0, targetList.length), id);
    return copyWith(primary: nextPrimary, secondary: nextSecondary);
  }

  /// Shifts [id] up (`delta < 0`) or down (`delta > 0`) within its column.
  HomeDesktopLayout moveBy(HomeWidgetId id, int delta) {
    final column = columnOf(id);
    if (column == null || delta == 0) return this;
    final list = columnItems(column).toList();
    final oldIndex = list.indexOf(id);
    final target = (oldIndex + delta).clamp(0, list.length - 1);
    if (target == oldIndex) return this;
    list.removeAt(oldIndex);
    list.insert(target, id);
    return column == HomeBentoColumn.primary
        ? copyWith(primary: list)
        : copyWith(secondary: list);
  }

  /// Moves [id] to the opposite Bento column, clamped to a matching index.
  HomeDesktopLayout swapColumn(HomeWidgetId id) {
    final sourceColumn = columnOf(id);
    if (sourceColumn == null) return this;
    final targetColumn = sourceColumn == HomeBentoColumn.primary
        ? HomeBentoColumn.secondary
        : HomeBentoColumn.primary;
    final currentIndex = indexOf(id);
    final targetLen = columnItems(targetColumn).length;
    return moveToSlot(id, targetColumn, currentIndex.clamp(0, targetLen));
  }

  HomeDesktopLayout removeWidget(HomeWidgetId id) {
    if (!contains(id)) return this;
    return copyWith(
      primary: [
        for (final item in primary)
          if (item != id) item,
      ],
      secondary: [
        for (final item in secondary)
          if (item != id) item,
      ],
    );
  }

  HomeDesktopLayout addWidget(
    HomeWidgetId id, {
    HomeBentoColumn? column,
    int? atIndex,
  }) {
    if (contains(id)) return this;
    final targetCol = column ?? homeWidgetMetaFor(id).defaultDesktopColumn;
    final nextPrimary = primary.toList();
    final nextSecondary = secondary.toList();
    final targetList =
        targetCol == HomeBentoColumn.primary ? nextPrimary : nextSecondary;
    final insertAt = (atIndex ?? targetList.length).clamp(0, targetList.length);
    targetList.insert(insertAt, id);
    return copyWith(primary: nextPrimary, secondary: nextSecondary);
  }

  Map<String, dynamic> toJson() => {
        'v': 1,
        'primary': [for (final id in primary) id.key],
        'secondary': [for (final id in secondary) id.key],
        'campusCardStyle': campusCardStyle.key,
        if (widgetSizes.isNotEmpty)
          'widgetSizes': {
            for (final MapEntry(:key, :value) in widgetSizes.entries) key.key: value.name,
          },
      };

  String encode() => jsonEncode(toJson());

  static HomeDesktopLayout decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return HomeDesktopLayout.defaults();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return HomeDesktopLayout.defaults();
      }
      if (!decoded.containsKey('primary') ||
          !decoded.containsKey('secondary') ||
          decoded['primary'] is! List ||
          decoded['secondary'] is! List) {
        return HomeDesktopLayout.defaults();
      }
      final seen = <HomeWidgetId>{};
      final primary = _parseUniqueWidgetList(decoded['primary'], seen: seen);
      final secondary = _parseUniqueWidgetList(decoded['secondary'], seen: seen);
      final style = HomeCampusCardStyle.fromKey(
        decoded['campusCardStyle'],
        fallback: defaultCampusCardStyle,
      );
      return HomeDesktopLayout(
        primary: primary,
        secondary: secondary,
        campusCardStyle: style,
        widgetSizes: _parseWidgetSizes(decoded['widgetSizes']),
      );
    } catch (_) {
      return HomeDesktopLayout.defaults();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is HomeDesktopLayout &&
      other.campusCardStyle == campusCardStyle &&
      mapEquals(other.widgetSizes, widgetSizes) &&
      listEquals(other.primary, primary) &&
      listEquals(other.secondary, secondary);

  @override
  int get hashCode => Object.hash(
        campusCardStyle,
        Object.hashAll(primary),
        Object.hashAll(secondary),
        Object.hashAllUnordered(
          widgetSizes.entries.map((entry) => Object.hash(entry.key, entry.value)),
        ),
      );
}
