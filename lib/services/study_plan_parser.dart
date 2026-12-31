import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../models/study_plan.dart';

typedef PlanPages = ({String page, String detail, bool full});

final _whitespacePattern = RegExp(r'\s+');
final _codePattern = RegExp(r'^[A-Za-z]{1,10}[- ]?\d[\w.\-]*$');
final _numericCodePattern = RegExp(r'^\d{4,12}(?:[.\-]\d+)?$');
final _emptyNoticePattern = RegExp(
  '未绑定|未设置培养|暂无培养|没有培养|未制定培养|无培养方案|没有找到培养',
);
final _placeholderTextPattern = RegExp(
  r'^(?:无记录|暂无记录|暂无数据|没有记录|暂无|无|—+|-+|--|/|\\|N/A|无指定课程|任选)$',
  caseSensitive: false,
);
final _toggleOnlyPattern = RegExp(
  r'^(?:[\[\(（]?\s*[+\-−–▼▲▶◀▾▴▸◂▽△▷◁⊕⊖●○•]\s*[\]\)）]?|展开|收起|折叠|展开/收起|收起/展开)$',
);
final _leadingToggleChromePattern = RegExp(
  r'^(?:[\u00A0\u3000\s]*'
  r'(?:[\[\(（]\s*(?:[+\-−–▼▲▶◀▾▴▸◂▽△▷◁⊕⊖]|展开|收起|折叠)\s*[\]\)）]'
  r'|[▼▲▶◀▾▴▸◂▽△▷◁⊕⊖]'
  r'|[│├└─┬┤┼┃┣┗━]+'
  r'|[+\-−]\s+))+',
);
final _trailingToggleTextPattern = RegExp(
  r'(?:[\[\(（]\s*(?:展开|收起|折叠|查看详情|详情)\s*[\]\)）])+$',
);
final _summarySlashPattern = RegExp(
  r'(?:要求|应修|计划)学分\s*[/／]\s*(?:已?完成|已?获得|已修)学分(?:\s*[/／]\s*(?:实修|在修)学分)?',
);
final _totalRowPattern = RegExp(
  r'^(?:合计|总计|总学分|学分总计|全程总计|方案总计|培养总计|计划总计|培养方案总计|培养计划总计|毕业总学分|毕业要求总学分|合计学分|总计学分)$',
);
final _subtotalRowPattern = RegExp(r'^(?:小计|学分小计|模块小计|分组小计|课程组小计)$');
final _categorySummaryLabelPattern = RegExp(
  r'^(?:小计|学分小计|模块小计|分组小计|课程组小计|应修学分|要求学分|计划学分|最低学分|学分要求|合计|总计|全程总计)$',
);
final _noteRowPattern = RegExp(r'^(?:备注|说明|注|注释|培养方案备注|方案说明)[:：]?$');
final _courseNatureOnlyPattern = RegExp(
  r'^(?:必修|选修|必修课|选修课|限选|任选|限选课|任选课|必|选)$',
);

String _collapseWhitespace(String raw) =>
    raw.replaceAll('\u00A0', ' ').replaceAll(_whitespacePattern, ' ').trim();

String _normalizeHeader(String raw) =>
    raw.replaceAll('\u00A0', '').replaceAll(_whitespacePattern, '').replaceAll(RegExp(r'[:：]+$'), '');

double? _parseCredit(String raw) {
  final cleaned = raw.replaceAll('\u00A0', ' ').trim();
  if (cleaned.isEmpty || cleaned == '--' || cleaned == '-' || cleaned == '—') {
    return null;
  }
  final direct = double.tryParse(cleaned);
  if (direct != null) return direct;
  final stripped = cleaned.replaceFirst(RegExp(r'学分$'), '').trim();
  final afterUnit = double.tryParse(stripped);
  if (afterUnit != null) return afterUnit;
  final annotated = RegExp(r'^(\d+(?:\.\d+)?)\s*(?:学分)?\s*[\(（].*[\)）]$')
      .firstMatch(cleaned);
  if (annotated != null) {
    return double.tryParse(annotated.group(1)!);
  }
  return null;
}

class _LogicalCell {
  const _LogicalCell({
    required this.text,
    required this.rawText,
    this.element,
    this.carried = false,
    this.spanCols = 1,
    this.isSpanContinuation = false,
  });

  final String text;
  final String rawText;
  final Element? element;
  final bool carried;
  final int spanCols;
  final bool isSpanContinuation;
}

class _RowspanCarry {
  const _RowspanCarry({
    required this.text,
    required this.rawText,
    required this.element,
    required this.spanCols,
    required this.isSpanContinuation,
    required this.remaining,
  });

  final String text;
  final String rawText;
  final Element? element;
  final int spanCols;
  final bool isSpanContinuation;
  final int remaining;
}

List<_LogicalCell> _expandRowWithRowspans(
  List<Element> cells,
  Map<int, _RowspanCarry> rowspans,
) {
  final next = <int, _RowspanCarry>{};
  final logical = <_LogicalCell>[];
  var cellIdx = 0;
  var col = 0;

  void consumeCarried() {
    while (rowspans.containsKey(col)) {
      final span = rowspans.remove(col)!;
      logical.add(
        _LogicalCell(
          text: span.text,
          rawText: span.rawText,
          element: span.element,
          carried: true,
          spanCols: span.spanCols,
          isSpanContinuation: span.isSpanContinuation,
        ),
      );
      if (span.remaining > 1) {
        next[col] = _RowspanCarry(
          text: span.text,
          rawText: span.rawText,
          element: span.element,
          spanCols: span.spanCols,
          isSpanContinuation: span.isSpanContinuation,
          remaining: span.remaining - 1,
        );
      }
      col++;
    }
  }

  while (cellIdx < cells.length) {
    consumeCarried();
    final cell = cells[cellIdx++];
    final rawText = cell.text;
    final text = _collapseWhitespace(rawText);
    final colspan = int.tryParse(cell.attributes['colspan'] ?? '') ?? 1;
    final rawRowspan = cell.attributes['rowspan']?.trim();
    final rowspan = rawRowspan == '0'
        ? 1 << 20
        : (int.tryParse(rawRowspan ?? '') ?? 1);
    final spanCols = colspan < 1 ? 1 : colspan;
    for (var k = 0; k < spanCols; k++) {
      final isCont = k > 0;
      final cellText = isCont ? '' : text;
      final cellRaw = isCont ? '' : rawText;
      logical.add(
        _LogicalCell(
          text: cellText,
          rawText: cellRaw,
          element: cell,
          carried: false,
          spanCols: spanCols,
          isSpanContinuation: isCont,
        ),
      );
      if (rowspan > 1) {
        next[col] = _RowspanCarry(
          text: cellText,
          rawText: cellRaw,
          element: cell,
          spanCols: spanCols,
          isSpanContinuation: isCont,
          remaining: rowspan - 1,
        );
      }
      col++;
    }
  }

  if (rowspans.isNotEmpty) {
    final remainingCols = rowspans.keys.toList()..sort();
    for (final c in remainingCols) {
      while (col < c) {
        logical.add(const _LogicalCell(text: '', rawText: ''));
        col++;
      }
      final span = rowspans.remove(c)!;
      logical.add(
        _LogicalCell(
          text: span.text,
          rawText: span.rawText,
          element: span.element,
          carried: true,
          spanCols: span.spanCols,
          isSpanContinuation: span.isSpanContinuation,
        ),
      );
      if (span.remaining > 1) {
        next[col] = _RowspanCarry(
          text: span.text,
          rawText: span.rawText,
          element: span.element,
          spanCols: span.spanCols,
          isSpanContinuation: span.isSpanContinuation,
          remaining: span.remaining - 1,
        );
      }
      col++;
    }
  }

  rowspans
    ..clear()
    ..addAll(next);
  return logical;
}

class _TableSchema {
  _TableSchema(this.headers, this.effectiveHeaders)
      : categoryCols = _findCategoryCols(headers, effectiveHeaders),
        codeCol = _findCol(headers, const ['课程代码', '课程编号', '课号', '代码']),
        nameCol = _findCol(
          headers,
          const ['课程名称', '课程名', '课程中文名称', '名称'],
          containsFallback: const ['课程名称', '课程名'],
        ),
        courseCreditCol = _findCol(headers, const ['学分', '课程学分', '总学分']),
        reqCreditCol = _findCol(
          headers,
          const ['要求学分', '应修学分', '计划学分', '学分要求', '最低学分', '要求'],
        ),
        doneCreditCol = _findCol(
          headers,
          const ['完成学分', '已完成学分', '已获学分', '获得学分', '通过学分', '已通过学分', '已修学分', '完成'],
        ),
        actualCreditCol = _findCol(
          headers,
          const ['实修学分', '实际学分', '在修学分', '实修'],
        ),
        termCol = _findCol(headers, _termHeaderNames),
        termMatrixCols = _findTermMatrixCols(headers),
        requiredFlagCol = _findCol(
          headers,
          const ['是否必修', '课程性质', '必修', '课程属性', '属性', '修读要求', '必/选修'],
        ),
        deptCol = _findCol(
          headers,
          const ['开课院系', '开课部门', '开课单位', '开课学院', '承担单位', '开设院系', '院系', '学院'],
        ),
        gradeCol = _findCol(headers, const ['成绩', '总评成绩', '最终成绩', '分数']),
        statusCol = _findCol(
          headers,
          const [
            '修读状态',
            '状态',
            '是否通过',
            '通过否',
            '完成情况',
            '完成状态',
            '审核结果',
            '是否完成',
            '修读情况',
            '通过情况',
            '审核状态',
          ],
        ),
        remarkCol = _findCol(headers, const ['备注', '说明', '审核备注', '状态备注']);

  final List<String> headers;
  final List<String> effectiveHeaders;
  final List<int> categoryCols;
  final int codeCol;
  final int nameCol;
  final int courseCreditCol;
  final int reqCreditCol;
  final int doneCreditCol;
  final int actualCreditCol;
  final int termCol;
  final List<({int col, String label})> termMatrixCols;
  final int requiredFlagCol;
  final int deptCol;
  final int gradeCol;
  final int statusCol;
  final int remarkCol;

  static const _termHeaderNames = [
    '建议修读学期',
    '建议学期',
    '开课学期',
    '修读学期',
    '推荐学期',
    '计划学期',
    '学年学期',
    '学期',
  ];

  static List<({int col, String label})> _findTermMatrixCols(
    List<String> headers,
  ) {
    final result = <({int col, String label})>[];
    for (var i = 0; i < headers.length; i++) {
      final h = headers[i];
      final slash = h.indexOf('/');
      if (slash <= 0) continue;
      final prefix = h.substring(0, slash);
      final suffix = h.substring(slash + 1);
      if (_termHeaderNames.contains(prefix) && suffix.isNotEmpty) {
        result.add((col: i, label: suffix));
      }
    }
    return result;
  }

  static const _categoryHeaderNames = {
    '课程类别',
    '课程分类',
    '课程大类',
    '课程小类',
    '大类',
    '小类',
    '模块',
    '模块名称',
    '课程模块',
    '一级模块',
    '二级模块',
    '三级模块',
    '课程组',
    '子课程组',
    '类别',
    '分类',
    '组名',
    '课程类别/课程组',
    '课程组/课程类别',
  };

  static List<int> _findCategoryCols(
    List<String> headers,
    List<String> effectiveHeaders,
  ) {
    final result = <int>[];
    for (var i = 0; i < effectiveHeaders.length; i++) {
      final eff = effectiveHeaders[i];
      if (_categoryHeaderNames.contains(eff) ||
          (eff.contains('课程类别') && !eff.contains('代码')) ||
          (eff.contains('课程模块') && !eff.contains('代码')) ||
          (eff.contains('课程组') && !eff.contains('代码') && !eff.contains('名称'))) {
        result.add(i);
      }
    }
    return result;
  }

  static int _findCol(
    List<String> headers,
    List<String> names, {
    List<String> containsFallback = const [],
  }) {
    for (final name in names) {
      final idx = headers.indexOf(name);
      if (idx >= 0) return idx;
    }
    for (final token in containsFallback) {
      final idx = headers.indexWhere((h) => h.contains(token));
      if (idx >= 0) return idx;
    }
    return -1;
  }

  int get firstDataCol {
    final candidates = [
      reqCreditCol,
      doneCreditCol,
      actualCreditCol,
      courseCreditCol,
      gradeCol,
      statusCol,
    ].where((i) => i >= 0);
    if (candidates.isEmpty) return headers.length;
    return candidates.reduce((a, b) => a < b ? a : b);
  }

  String textAt(List<_LogicalCell> logical, int col) =>
      col < 0 || col >= logical.length ? '' : logical[col].text;

  _LogicalCell? cellAt(List<_LogicalCell> logical, int col) =>
      col < 0 || col >= logical.length ? null : logical[col];
}

class _CategoryNode {
  _CategoryNode(
    this.name, {
    this.requiredCredits,
    this.completed,
    this.actual,
    this.met,
    this.parent,
  });

  final String name;
  double? requiredCredits;
  double? completed;
  double? actual;
  bool? met;
  _CategoryNode? parent;
  final List<_CategoryNode> children = [];
  final List<PlanCourseItem> courses = [];

  Iterable<_CategoryNode> get descendants sync* {
    yield this;
    for (final child in children) {
      yield* child.descendants;
    }
  }

  PlanCategoryProgress toModel(int depth) => PlanCategoryProgress(
        name,
        depth,
        requiredCredits: requiredCredits,
        completed: completed,
        actual: actual,
        met: met,
        children: [for (final child in children) child.toModel(depth + 1)],
        courses: List.unmodifiable(courses),
      );
}

enum _IndentKind { explicit, visual, section }

typedef _IndentMetric = ({_IndentKind kind, int value});

class _PlanParseContext {
  _PlanParseContext({required this.full});

  final bool full;
  final List<_CategoryNode> roots = [];
  final Set<Element> visitedTables = {};
  double? requiredCredits;
  double? completedCredits;
  bool sawEmptyNotice = false;

  _CategoryNode? findDescendantByName(String name) {
    for (final root in roots) {
      for (final node in root.descendants) {
        if (node.name == name) return node;
      }
    }
    return null;
  }

  bool upgradeCourseIfExists(PlanCourseItem incoming) {
    final normalized = incoming.code.trim().toUpperCase();
    for (final root in roots) {
      for (final node in root.descendants) {
        for (var i = 0; i < node.courses.length; i++) {
          final existing = node.courses[i];
          if (existing.code.trim().toUpperCase() == normalized) {
            if (_courseStatusRank(incoming.status) >
                    _courseStatusRank(existing.status) ||
                (existing.credits == null && incoming.credits != null) ||
                (existing.term.isEmpty && incoming.term.isNotEmpty) ||
                (existing.requiredCourse == null &&
                    incoming.requiredCourse != null) ||
                (existing.department.isEmpty &&
                    incoming.department.isNotEmpty)) {
              node.courses[i] = PlanCourseItem(
                existing.code,
                existing.name.isNotEmpty ? existing.name : incoming.name,
                existing.credits ?? incoming.credits,
                existing.term.isNotEmpty ? existing.term : incoming.term,
                existing.requiredCourse ?? incoming.requiredCourse,
                existing.department.isNotEmpty
                    ? existing.department
                    : incoming.department,
                _courseStatusRank(incoming.status) >
                        _courseStatusRank(existing.status)
                    ? incoming.status
                    : existing.status,
              );
            }
            return true;
          }
        }
      }
    }
    return false;
  }

  void addCourseToNode(_CategoryNode node, PlanCourseItem item) {
    final normalized = item.code.trim().toUpperCase();
    for (var i = 0; i < node.courses.length; i++) {
      final existing = node.courses[i];
      if (existing.code.trim().toUpperCase() == normalized &&
          existing.name == item.name) {
        if (_courseStatusRank(item.status) >
            _courseStatusRank(existing.status)) {
          node.courses[i] = PlanCourseItem(
            existing.code,
            existing.name,
            existing.credits ?? item.credits,
            existing.term.isNotEmpty ? existing.term : item.term,
            existing.requiredCourse ?? item.requiredCourse,
            existing.department.isNotEmpty
                ? existing.department
                : item.department,
            item.status,
          );
        }
        return;
      }
    }
    node.courses.add(item);
  }
}

StudyPlanSnapshot parseStudyPlan(PlanPages pages) {
  final ctx = _PlanParseContext(full: pages.full);
  final sources = <(String, bool)>[
    (pages.page, false),
    if (pages.detail.isNotEmpty) (pages.detail, true),
  ];

  for (final (source, isDetail) in sources) {
    final doc = html.parse(source);
    ctx.sawEmptyNotice |= _emptyNoticePattern.hasMatch(doc.body?.text ?? '');
    final topLevelTables = doc
        .querySelectorAll('table')
        .where((table) => !_hasAncestorTable(table))
        .toList();
    for (final table in topLevelTables) {
      _parseTable(
        table,
        ctx,
        isDetail: isDetail,
        inheritedParent: null,
        headingFallback: _precedingHeadingForTable(table),
      );
    }
  }

  if (ctx.requiredCredits == null && ctx.roots.isNotEmpty) {
    final withReq = ctx.roots.where((r) => r.requiredCredits != null).toList();
    if (withReq.length == ctx.roots.length) {
      ctx.requiredCredits = withReq.fold<double>(
        0,
        (sum, r) => sum + r.requiredCredits!,
      );
    }
  }
  if (ctx.completedCredits == null && ctx.roots.isNotEmpty) {
    final withDone = ctx.roots.where((r) => r.completed != null).toList();
    if (withDone.length == ctx.roots.length) {
      ctx.completedCredits = withDone.fold<double>(
        0,
        (sum, r) => sum + r.completed!,
      );
    }
  }

  if (ctx.roots.isEmpty && ctx.requiredCredits == null && !ctx.sawEmptyNotice) {
    throw const FormatException('无法识别教务系统返回的培养计划');
  }

  return StudyPlanSnapshot(
    [for (final root in ctx.roots) root.toModel(0)],
    ctx.requiredCredits,
    ctx.completedCredits,
    DateTime.now(),
  );
}

bool _hasAncestorTable(Element table) {
  var current = table.parent;
  while (current != null) {
    if (current.localName == 'table') return true;
    current = current.parent;
  }
  return false;
}

String? _precedingHeadingForTable(Element table) {
  final caption = table.children
      .where((c) => c.localName == 'caption')
      .map((c) => _cleanGroupName(c.text))
      .firstOrNull;
  if (caption != null && caption.isNotEmpty) return caption;

  Element? cursor = table;
  for (var depth = 0; depth < 3 && cursor != null; depth++) {
    var prev = cursor.previousElementSibling;
    while (prev != null) {
      final tag = prev.localName ?? '';
      if (tag == 'table') break;
      final isHeadingTag = const {
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'h6',
        'legend',
      }.contains(tag);
      final classes = prev.classes.join(' ').toLowerCase();
      final isGroupHeader = isHeadingTag ||
          prev.attributes.containsKey('onclick') ||
          RegExp(r'(?:group|module|category|panel|accordion|card|section|plan)[-_]?(?:title|head|header|bar)').hasMatch(classes);
      if (isGroupHeader && prev.querySelector('table') == null) {
        final cleaned = _cleanGroupName(prev.text);
        if (cleaned.isNotEmpty &&
            cleaned.length <= 80 &&
            !_placeholderTextPattern.hasMatch(cleaned) &&
            !RegExp(r'培养计划|培养方案|完成情况|查询条件|基本信息').hasMatch(cleaned)) {
          return cleaned;
        }
      }
      prev = prev.previousElementSibling;
    }
    cursor = cursor.parent;
  }
  return null;
}

List<Element> _directTableRows(Element table) {
  final rows = <Element>[];
  for (final child in table.children) {
    if (child.localName == 'tr') {
      rows.add(child);
    } else if (const {'thead', 'tbody', 'tfoot'}.contains(child.localName)) {
      for (final tr in child.children) {
        if (tr.localName == 'tr') rows.add(tr);
      }
    }
  }
  return rows;
}

void _parseTable(
  Element table,
  _PlanParseContext ctx, {
  required bool isDetail,
  required _CategoryNode? inheritedParent,
  required String? headingFallback,
}) {
  if (!ctx.visitedTables.add(table)) return;

  final stack = <(_IndentMetric, _CategoryNode)>[];
  final nodesById = <String, _CategoryNode>{};
  final nodesByToggleTarget = <String, _CategoryNode>{};
  var hasExplicitGroupRows = false;
  var tableHasLeadingToggleCol = false;
  var sawDataRow = false;
  var inPlan = false;
  _TableSchema? schema;
  var mergedHeaders = <String>[];
  var mergedEffectiveHeaders = <String>[];
  final rowspans = <int, _RowspanCarry>{};
  Element? lastSectionParent;
  _CategoryNode? fallbackGroupNode;

  final rows = _directTableRows(table);
  for (final row in rows) {
    final sectionParent = row.parent;
    if (lastSectionParent != null &&
        sectionParent != lastSectionParent &&
        sectionParent?.localName != 'thead') {
      rowspans.clear();
    }
    lastSectionParent = sectionParent;

    final cells = row.children
        .where((c) => c.localName == 'td' || c.localName == 'th')
        .toList();
    if (cells.isEmpty) continue;

    final nestedTables = cells
        .expand((c) => c.querySelectorAll('table'))
        .where((nested) => !_hasAncestorTableBetween(nested, table))
        .toList();
    if (nestedTables.isNotEmpty) {
      final owner = _resolveExplicitParent(
            row,
            nodesById,
            nodesByToggleTarget,
          ) ??
          (stack.isNotEmpty ? stack.last.$2 : inheritedParent);
      for (final nested in nestedTables) {
        _parseTable(
          nested,
          ctx,
          isDetail: isDetail,
          inheritedParent: owner,
          headingFallback: null,
        );
      }
      continue;
    }

    final logical = _expandRowWithRowspans(cells, rowspans);
    if (!inPlan && _extractSummaryFromRow(cells, ctx)) {
      continue;
    }

    final normalizedRow = logical.map((c) => _normalizeHeader(c.text)).toList();
    final isHeaderCandidate = _isHeaderRow(
      row,
      cells,
      logical,
      normalizedRow,
      inPlan: inPlan,
      sawDataRow: sawDataRow,
    );
    if (isHeaderCandidate) {
      if (!inPlan || sawDataRow) {
        mergedHeaders = List<String>.from(normalizedRow);
        mergedEffectiveHeaders = _buildEffectiveHeaders(logical, normalizedRow);
      } else {
        final width = logical.length > mergedHeaders.length
            ? logical.length
            : mergedHeaders.length;
        final nextHeaders = List<String>.filled(width, '');
        final nextEffective = List<String>.filled(width, '');
        final rowEffective = _buildEffectiveHeaders(logical, normalizedRow);
        for (var i = 0; i < width; i++) {
          final prev = i < mergedHeaders.length ? mergedHeaders[i] : '';
          final prevEff =
              i < mergedEffectiveHeaders.length ? mergedEffectiveHeaders[i] : '';
          final curr = i < normalizedRow.length ? normalizedRow[i] : '';
          final currEff = i < rowEffective.length ? rowEffective[i] : '';
          final carried = i < logical.length && logical[i].carried;
          if (curr.isNotEmpty && !carried) {
            nextHeaders[i] = _combineSubHeader(prevEff, curr);
            nextEffective[i] = _combineSubHeader(prevEff, currEff);
          } else {
            nextHeaders[i] = prev.isNotEmpty ? prev : curr;
            nextEffective[i] = prevEff.isNotEmpty ? prevEff : currEff;
          }
        }
        mergedHeaders = nextHeaders;
        mergedEffectiveHeaders = nextEffective;
      }
      schema = _TableSchema(mergedHeaders, mergedEffectiveHeaders);
      inPlan = true;
      sawDataRow = false;
      continue;
    }

    if (!inPlan || schema == null) {
      _extractSummaryFromRow(cells, ctx);
      continue;
    }

    final activeSchema = schema;
    final courseCodeCol = _findCourseCodeColumn(logical, activeSchema);
    if (courseCodeCol >= 0) {
      sawDataRow = true;
      final item = _buildCourseItem(logical, activeSchema, courseCodeCol, ctx.full);
      if (isDetail && ctx.upgradeCourseIfExists(item)) {
        continue;
      }

      final explicitParent = _resolveExplicitParent(
        row,
        nodesById,
        nodesByToggleTarget,
      );
      _CategoryNode? target;
      if (explicitParent != null) {
        target = explicitParent;
      } else {
        final categoryPath = _extractCategoryPath(
          logical,
          activeSchema,
          courseCode: item.code,
          courseName: item.name,
        );
        final useCategoryPath = categoryPath.isNotEmpty &&
            (!hasExplicitGroupRows ||
                _categoryCellsUseRowspan(logical, activeSchema) ||
                (categoryPath.length > 1 &&
                    !_courseNatureOnlyPattern.hasMatch(categoryPath.first)));
        if (useCategoryPath) {
          final leafReq = _leafCategoryRequiredCredit(logical, activeSchema);
          final categoryParent =
              hasExplicitGroupRows && stack.isNotEmpty
                  ? stack.last.$2
                  : inheritedParent;
          target = _ensureCategoryPath(
            ctx,
            categoryPath,
            inheritedParent: categoryParent,
            preferExistingDescendant: isDetail,
            leafRequiredCredits: leafReq,
          );
          if (!hasExplicitGroupRows) {
            stack
              ..clear()
              ..add(((kind: _IndentKind.explicit, value: 0), target));
          }
        } else if (stack.isNotEmpty) {
          target = stack.last.$2;
        } else if (inheritedParent != null) {
          target = inheritedParent;
        } else {
          final defaultTitle = headingFallback ?? (isDetail ? '必修课程' : '课程明细');
          fallbackGroupNode ??= _findOrCreateChild(
            ctx.roots,
            defaultTitle,
            parent: null,
          );
          target = fallbackGroupNode;
          stack.add(((kind: _IndentKind.explicit, value: 0), target));
        }
      }

      ctx.addCourseToNode(target, item);
      continue;
    }

    // Non-course row inside plan table: check summary/subtotal/module row.
    final nameInfo = _extractModuleNameCell(cells, logical, activeSchema);
    if (nameInfo == null) continue;
    final rawName = nameInfo.cleanedName;
    if (rawName.isEmpty || _placeholderTextPattern.hasMatch(rawName)) continue;

    final normalizedLabel = _normalizeHeader(rawName);
    if (_subtotalRowPattern.hasMatch(normalizedLabel) ||
        _noteRowPattern.hasMatch(normalizedLabel)) {
      sawDataRow = true;
      continue;
    }
    if (_totalRowPattern.hasMatch(normalizedLabel)) {
      sawDataRow = true;
      final credits = _extractModuleCredits(
        cells,
        logical,
        activeSchema,
        nameInfo,
      );
      ctx.requiredCredits ??= credits.req;
      ctx.completedCredits ??= credits.done;
      continue;
    }

    // Check if this is a category credit summary row (e.g. `通识教育 | 数学 | 应修学分 | 8`,
    // `通识教育 | 学分小计 | 38`) or an empty elective category row in a category-column table.
    final explicitRowParent = _resolveExplicitParent(
      row,
      nodesById,
      nodesByToggleTarget,
    );
    final hasTreeHint = _rowHasTreeHint(row, cells);
    final hasSpanningName = nameInfo.spanCols > 1;
    final hasGroupClass = nameInfo.cellElement.classes.contains('group');
    final hasSummaryCell = cells.any(
      (c) =>
          (c.classes.contains('summary') && !c.classes.contains('group')) ||
          _categorySummaryLabelPattern.hasMatch(_normalizeHeader(c.text)),
    );
    if (!hasExplicitGroupRows &&
        explicitRowParent == null &&
        !hasTreeHint &&
        (!hasSpanningName || hasGroupClass || hasSummaryCell) &&
        activeSchema.categoryCols.isNotEmpty) {
      final catPath = _extractCategoryPath(
        logical,
        activeSchema,
        courseCode: '',
        courseName: '',
      );
      final credits = _extractModuleCredits(
        cells,
        logical,
        activeSchema,
        nameInfo,
      );
      if (catPath.isNotEmpty &&
          (catPath.length > 1 ||
              _categoryCellsUseRowspan(logical, activeSchema) ||
              hasSummaryCell ||
              hasGroupClass) &&
          (credits.req != null || credits.done != null)) {
        sawDataRow = true;
        final leaf = _ensureCategoryPath(
          ctx,
          catPath,
          inheritedParent: inheritedParent,
          preferExistingDescendant: isDetail,
          leafRequiredCredits: credits.req,
        );
        leaf.completed ??= credits.done;
        leaf.actual ??= credits.actual;
        leaf.met ??= _extractModuleMet(
          cells,
          logical,
          activeSchema,
          nameInfo,
          req: leaf.requiredCredits,
          done: leaf.completed,
        );
        _registerRowNodeIds(row, cells, leaf, nodesById, nodesByToggleTarget);
        continue;
      }
    }

    final credits = _extractModuleCredits(
      cells,
      logical,
      activeSchema,
      nameInfo,
    );
    final hasCredits =
        credits.req != null || credits.done != null || credits.actual != null;
    if (!hasCredits && !hasSpanningName && !hasTreeHint) {
      continue;
    }

    sawDataRow = true;
    hasExplicitGroupRows = true;

    final met = _extractModuleMet(
      cells,
      logical,
      activeSchema,
      nameInfo,
      req: credits.req,
      done: credits.done,
    );

    final node = _CategoryNode(
      credits.displayName,
      requiredCredits: credits.req,
      completed: credits.done,
      actual: credits.actual,
      met: met,
    );

    final explicitParent = explicitRowParent;
    if (_hasLeadingToggleCell(cells, nameInfo.cellElement)) {
      tableHasLeadingToggleCol = true;
    }
    final indent = _computeIndent(
      row,
      nameInfo.cellElement,
      nameInfo.rawText,
      nameInfo.logicalIndex,
      cells,
      stack,
      tableHasLeadingToggleCol: tableHasLeadingToggleCol,
    );

    if (explicitParent != null) {
      node.parent = explicitParent;
      explicitParent.children.add(node);
      _rebuildStackForNode(stack, node);
    } else {
      while (stack.isNotEmpty && _shouldPopStack(stack.last.$1, indent)) {
        stack.removeLast();
      }
      final parent = stack.isNotEmpty ? stack.last.$2 : inheritedParent;
      node.parent = parent;
      if (parent == null) {
        ctx.roots.add(node);
      } else {
        parent.children.add(node);
      }
      stack.add((indent, node));
    }

    _registerRowNodeIds(row, cells, node, nodesById, nodesByToggleTarget);
  }
}

bool _hasAncestorTableBetween(Element inner, Element outer) {
  var current = inner.parent;
  while (current != null && current != outer) {
    if (current.localName == 'table') return true;
    current = current.parent;
  }
  return false;
}

bool _extractSummaryFromRow(List<Element> cells, _PlanParseContext ctx) {
  var matched = false;
  final texts = cells.map((c) => _collapseWhitespace(c.text)).toList();

  for (var i = 0; i < texts.length; i++) {
    final normalized = texts[i].replaceAll(_whitespacePattern, '');
    if (_summarySlashPattern.hasMatch(normalized)) {
      final afterColon = texts[i].contains(':') || texts[i].contains('：')
          ? texts[i].split(RegExp(r'[:：]')).skip(1).join(':').trim()
          : '';
      final valueText = afterColon.contains('/') || afterColon.contains('／')
          ? afterColon
          : (i + 1 < texts.length ? texts[i + 1] : '');
      final parts = valueText.split(RegExp(r'[/／]'));
      if (parts.length >= 2) {
        ctx.requiredCredits ??= _parseCredit(parts[0]);
        ctx.completedCredits ??= _parseCredit(parts[1]);
        matched = true;
      }
      continue;
    }

    final reqInline = RegExp(
      r'(?:计划|培养方案|毕业|总)?(?:要求|应修)学分\s*[:：]\s*(\d+(?:\.\d+)?)',
    ).firstMatch(texts[i]);
    if (reqInline != null) {
      ctx.requiredCredits ??= double.tryParse(reqInline.group(1)!);
      matched = true;
    }
    final doneInline = RegExp(
      r'(?:已)?(?:完成|获得|通过|已修)学分\s*[:：]\s*(\d+(?:\.\d+)?)',
    ).firstMatch(texts[i]);
    if (doneInline != null) {
      ctx.completedCredits ??= double.tryParse(doneInline.group(1)!);
      matched = true;
    }

    if (i + 1 < texts.length) {
      if (RegExp(r'^(?:计划|培养方案|毕业|总)?(?:要求|应修|计划总)学分[:：]?$')
          .hasMatch(normalized)) {
        final v = _parseCredit(texts[i + 1]);
        if (v != null) {
          ctx.requiredCredits ??= v;
          matched = true;
        }
      } else if (RegExp(r'^(?:已)?(?:完成|获得|通过|已修)学分[:：]?$')
          .hasMatch(normalized)) {
        final v = _parseCredit(texts[i + 1]);
        if (v != null) {
          ctx.completedCredits ??= v;
          matched = true;
        }
      }
    }
  }
  return matched;
}

bool _isHeaderRow(
  Element row,
  List<Element> cells,
  List<_LogicalCell> logical,
  List<String> normalizedRow, {
  required bool inPlan,
  required bool sawDataRow,
}) {
  if (normalizedRow.every((h) => h.isEmpty)) return false;

  // Multi-row thead / consecutive th header continuation (ignore th group rows
  // that already carry numeric credits).
  final allTh = cells.every((c) => c.localName == 'th');
  if (inPlan &&
      !sawDataRow &&
      (row.parent?.localName == 'thead' ||
          (allTh && !cells.any((c) => _parseCredit(c.text) != null)))) {
    return true;
  }

  final hasCourseName = normalizedRow.any(
    (h) => h == '课程名称' || h == '课程名' || h == '课程中文名称' || h.endsWith('/课程名称'),
  );
  final hasCourseCode = normalizedRow.any(
    (h) => h == '课程代码' || h == '课程编号' || h == '课号',
  );
  final hasReqCredits = normalizedRow.any(
    (h) => const {'要求学分', '应修学分', '计划学分', '学分要求'}.contains(h),
  );
  final hasDoneOrStatus = normalizedRow.any(
    (h) => const {
      '完成学分',
      '已完成学分',
      '已获学分',
      '获得学分',
      '实修学分',
      '已修学分',
      '是否通过',
      '通过否',
      '完成情况',
      '审核结果',
    }.contains(h),
  );
  final hasShortCodeAndName =
      normalizedRow.contains('代码') &&
      normalizedRow.contains('名称') &&
      normalizedRow.any(
        (h) => const {'学分', '要求学分', '完成学分', '通过否', '是否通过'}.contains(h),
      );
  final hasCategoryAndCredits =
      normalizedRow.any(_TableSchema._categoryHeaderNames.contains) &&
      normalizedRow.any(
        (h) => const {'学分', '要求学分', '课程名称', '课程代码', '课程名'}.contains(h),
      );

  if (hasCourseName ||
      hasCourseCode ||
      hasShortCodeAndName ||
      (hasReqCredits && hasDoneOrStatus) ||
      hasCategoryAndCredits) {
    // Reject data rows that happen to contain a word like "课程名称" inside prose
    // if there is a clear course code in the row.
    if (logical.any((c) => _codePattern.hasMatch(c.text))) return false;
    return true;
  }
  return false;
}

List<String> _buildEffectiveHeaders(
  List<_LogicalCell> logical,
  List<String> normalizedRow,
) {
  final result = List<String>.from(normalizedRow);
  String activeSpanHeader = '';
  for (var i = 0; i < logical.length; i++) {
    if (logical[i].isSpanContinuation) {
      result[i] = activeSpanHeader;
    } else {
      activeSpanHeader = normalizedRow[i];
    }
  }
  return result;
}

String _combineSubHeader(String parent, String child) {
  if (parent.isEmpty || child.contains(parent)) return child;
  if (parent == '学分' && const {'要求', '完成', '实修', '已修', '应修', '获得'}.contains(child)) {
    return '$child学分';
  }
  if (_TableSchema._termHeaderNames.contains(parent) &&
      RegExp(r'^(?:第?\d+学期?|\d+)$').hasMatch(child)) {
    return '$parent/$child';
  }
  return child;
}

int _findCourseCodeColumn(List<_LogicalCell> logical, _TableSchema schema) {
  if (schema.codeCol >= 0 && schema.codeCol < logical.length) {
    final codeCell = logical[schema.codeCol];
    if (!codeCell.isSpanContinuation && codeCell.text.isNotEmpty) {
      final text = codeCell.text;
      if (_codePattern.hasMatch(text)) return schema.codeCol;
      if (_numericCodePattern.hasMatch(text) &&
          schema.nameCol >= 0 &&
          schema.textAt(logical, schema.nameCol).isNotEmpty &&
          !_totalRowPattern.hasMatch(_normalizeHeader(schema.textAt(logical, schema.nameCol)))) {
        return schema.codeCol;
      }
    }
    // If there is an explicit 课程代码 column and it's empty or non-code,
    // do NOT fall back to scanning remark/status columns for course-code-like tokens.
    return -1;
  }

  for (var i = 0; i < logical.length; i++) {
    if (i == schema.remarkCol ||
        i == schema.statusCol ||
        i == schema.gradeCol ||
        i == schema.reqCreditCol ||
        i == schema.doneCreditCol ||
        i == schema.actualCreditCol) {
      continue;
    }
    final cell = logical[i];
    if (cell.isSpanContinuation) continue;
    if (_codePattern.hasMatch(cell.text) && i + 1 < logical.length) {
      return i;
    }
  }
  return -1;
}

String _cleanCourseName(String raw) {
  final withoutIndex = raw.replaceFirst(
    RegExp(r'^[ \t\r\n]*\u00A0+\d+\u00A0+'),
    '',
  );
  return _collapseWhitespace(withoutIndex);
}

bool _isTermCheckedCell(_LogicalCell cell) {
  final text = cell.text.trim();
  if (const {'√', '✓', '✔', '●', '★', '是', 'Y', 'y'}.contains(text)) {
    return true;
  }
  return _parseMetFromElement(cell.element) == true;
}

PlanCourseItem _buildCourseItem(
  List<_LogicalCell> logical,
  _TableSchema schema,
  int codeCol,
  bool full,
) {
  final code = logical[codeCol].text;
  final nameCell = schema.cellAt(logical, schema.nameCol);
  final nameFromHeader =
      nameCell != null ? _cleanCourseName(nameCell.rawText) : '';
  final name = nameFromHeader.isNotEmpty
      ? nameFromHeader
      : (codeCol + 1 < logical.length
          ? _cleanCourseName(logical[codeCol + 1].rawText)
          : '');
  final courseCredit = _parseCredit(schema.textAt(logical, schema.courseCreditCol)) ??
      _parseCredit(schema.textAt(logical, schema.reqCreditCol));
  final doneCredit = _parseCredit(schema.textAt(logical, schema.doneCreditCol));
  final reqCredit = _parseCredit(schema.textAt(logical, schema.reqCreditCol));
  var term = schema.textAt(logical, schema.termCol);
  if (term.isEmpty && schema.termMatrixCols.isNotEmpty) {
    final checked = <String>[];
    for (final entry in schema.termMatrixCols) {
      final cell = schema.cellAt(logical, entry.col);
      if (cell == null || cell.isSpanContinuation) continue;
      if (_isTermCheckedCell(cell)) {
        checked.add(entry.label);
      }
    }
    if (checked.isNotEmpty) {
      term = '第 ${checked.join('、')} 学期';
    }
  }
  final requiredFlag = schema.textAt(logical, schema.requiredFlagCol);
  final department = schema.textAt(logical, schema.deptCol);
  final grade = schema.textAt(logical, schema.gradeCol);
  final statusCell = schema.cellAt(logical, schema.statusCol);
  final remark = schema.textAt(logical, schema.remarkCol);

  var status = _courseStatus(
    statusCell?.text ?? '',
    remark,
    statusElement: statusCell?.element,
  );
  if (status == PlanCourseStatus.unknown && !full) {
    status = _fallbackCourseStatus(
      grade: grade,
      reqCredit: reqCredit,
      doneCredit: doneCredit,
    );
  }

  return PlanCourseItem(
    code,
    name,
    courseCredit,
    term,
    _parseRequiredFlag(requiredFlag),
    department,
    status,
  );
}

bool? _parseRequiredFlag(String raw) {
  final v = raw.trim();
  if (v.isEmpty) return null;
  if (v == '必修' ||
      v == '是' ||
      v == '必' ||
      v == 'Y' ||
      v == 'true' ||
      v == '√' ||
      v == '✓' ||
      v.endsWith('必修')) {
    return true;
  }
  if (v == '选修' ||
      v == '否' ||
      v == '选' ||
      v == 'N' ||
      v == 'false' ||
      v == '限选' ||
      v == '任选' ||
      v.endsWith('选修')) {
    return false;
  }
  return null;
}

List<String> _extractCategoryPath(
  List<_LogicalCell> logical,
  _TableSchema schema, {
  required String courseCode,
  required String courseName,
}) {
  final path = <String>[];
  for (final col in schema.categoryCols) {
    if (col < 0 || col >= logical.length) continue;
    final cell = logical[col];
    if (cell.isSpanContinuation) continue;
    final el = cell.element;
    if (el != null &&
        el.classes.contains('summary') &&
        !el.classes.contains('group')) {
      continue;
    }
    final cleaned = _cleanGroupName(cell.text);
    final normalized = _normalizeHeader(cleaned);
    if (cleaned.isEmpty ||
        cleaned == courseCode ||
        cleaned == courseName ||
        _placeholderTextPattern.hasMatch(cleaned) ||
        _categorySummaryLabelPattern.hasMatch(normalized) ||
        _noteRowPattern.hasMatch(normalized)) {
      continue;
    }
    if (path.isEmpty || path.last != cleaned) {
      path.add(cleaned);
    }
  }
  return path;
}

bool _categoryCellsUseRowspan(List<_LogicalCell> logical, _TableSchema schema) {
  for (final col in schema.categoryCols) {
    if (col < 0 || col >= logical.length) continue;
    final cell = logical[col];
    if (cell.carried) return true;
    final rs = int.tryParse(cell.element?.attributes['rowspan'] ?? '');
    if (rs != null && (rs > 1 || rs == 0)) return true;
  }
  return false;
}

double? _leafCategoryRequiredCredit(
  List<_LogicalCell> logical,
  _TableSchema schema,
) {
  if (schema.reqCreditCol < 0 || schema.reqCreditCol == schema.courseCreditCol) {
    return null;
  }
  // Only treat 要求学分 as a category-level credit when a separate course 学分 column exists.
  if (schema.courseCreditCol < 0) return null;
  return _parseCredit(schema.textAt(logical, schema.reqCreditCol));
}

_CategoryNode _ensureCategoryPath(
  _PlanParseContext ctx,
  List<String> path, {
  required _CategoryNode? inheritedParent,
  required bool preferExistingDescendant,
  double? leafRequiredCredits,
}) {
  _CategoryNode? current = inheritedParent;
  for (var i = 0; i < path.length; i++) {
    final parsed = _extractInlineCredits(path[i]);
    final label = parsed.displayName;
    if (i == 0 && current == null && preferExistingDescendant) {
      final existing = ctx.findDescendantByName(label);
      if (existing != null) {
        current = existing;
        current.requiredCredits ??= parsed.req;
        current.completed ??= parsed.done;
        current.actual ??= parsed.actual;
        continue;
      }
    }
    final siblings = current == null ? ctx.roots : current.children;
    final next = _findOrCreateChild(
      siblings,
      label,
      parent: current,
      requiredCredits: parsed.req,
      completed: parsed.done,
      actual: parsed.actual,
    );
    current = next;
  }
  if (leafRequiredCredits != null && current != null) {
    current.requiredCredits ??= leafRequiredCredits;
  }
  return current!;
}

_CategoryNode _findOrCreateChild(
  List<_CategoryNode> list,
  String name, {
  required _CategoryNode? parent,
  double? requiredCredits,
  double? completed,
  double? actual,
}) {
  for (final existing in list) {
    if (existing.name == name) {
      existing.requiredCredits ??= requiredCredits;
      existing.completed ??= completed;
      existing.actual ??= actual;
      return existing;
    }
  }
  final created = _CategoryNode(
    name,
    requiredCredits: requiredCredits,
    completed: completed,
    actual: actual,
    parent: parent,
  );
  list.add(created);
  return created;
}

class _ModuleNameInfo {
  const _ModuleNameInfo({
    required this.cleanedName,
    required this.rawText,
    required this.cellElement,
    required this.cellIndex,
    required this.logicalIndex,
    required this.spanCols,
  });

  final String cleanedName;
  final String rawText;
  final Element cellElement;
  final int cellIndex;
  final int logicalIndex;
  final int spanCols;
}

_ModuleNameInfo? _extractModuleNameCell(
  List<Element> cells,
  List<_LogicalCell> logical,
  _TableSchema schema,
) {
  final limit = schema.firstDataCol;
  var col = 0;
  for (var cellIdx = 0; cellIdx < cells.length; cellIdx++) {
    final cell = cells[cellIdx];
    final spanCols =
        (int.tryParse(cell.attributes['colspan'] ?? '') ?? 1).clamp(1, 100);
    // Find the first logical column matching this cell.
    while (col < logical.length && logical[col].element != cell) {
      col++;
    }
    final logicalCol = col < logical.length ? col : cellIdx;
    col += spanCols;

    if (logicalCol >= limit && cellIdx > 0) break;
    final raw = cell.text;
    final collapsed = _collapseWhitespace(raw);
    if (collapsed.isEmpty || _toggleOnlyPattern.hasMatch(collapsed)) {
      continue;
    }
    // Skip pure numeric index cells in column 0 (e.g., 序号 = 1) when another
    // text label cell follows before the data columns.
    if (cellIdx == 0 &&
        RegExp(r'^\d+$').hasMatch(collapsed) &&
        cellIdx + 1 < cells.length &&
        _collapseWhitespace(cells[cellIdx + 1].text).isNotEmpty &&
        _parseCredit(cells[cellIdx + 1].text) == null) {
      continue;
    }
    final cleaned = _cleanGroupName(collapsed);
    if (cleaned.isEmpty) continue;
    return _ModuleNameInfo(
      cleanedName: cleaned,
      rawText: raw,
      cellElement: cell,
      cellIndex: cellIdx,
      logicalIndex: logicalCol,
      spanCols: spanCols,
    );
  }
  return null;
}

String _cleanGroupName(String raw) {
  var text = _collapseWhitespace(raw);
  text = text.replaceFirst(_leadingToggleChromePattern, '').trim();
  text = text.replaceFirst(_trailingToggleTextPattern, '').trim();
  return text;
}

({String displayName, double? req, double? done, double? actual})
    _extractInlineCredits(String name) {
  double? req, done, actual;
  final slashMatch = RegExp(
    r'[\(（\[]\s*(?:要求|应修)?(?:学分)?\s*[:：]?\s*(\d+(?:\.\d+)?)\s*[/／]\s*(\d+(?:\.\d+)?)(?:\s*[/／]\s*(\d+(?:\.\d+)?))?\s*[\)）\]]\s*$',
  ).firstMatch(name);
  if (slashMatch != null) {
    req = double.tryParse(slashMatch.group(1)!);
    done = double.tryParse(slashMatch.group(2)!);
    if (slashMatch.group(3) != null) {
      actual = double.tryParse(slashMatch.group(3)!);
    }
    return (displayName: name, req: req, done: done, actual: actual);
  }

  final reqMatch = RegExp(
    r'(?:要求|应修|计划|最低)学分\s*[:：]?\s*(\d+(?:\.\d+)?)|(?:要求|应修)\s*(\d+(?:\.\d+)?)\s*学分',
  ).firstMatch(name);
  if (reqMatch != null) {
    req = double.tryParse(reqMatch.group(1) ?? reqMatch.group(2)!);
  }
  final doneMatch = RegExp(
    r'(?:已?完成|已?获得|已修|通过)学分\s*[:：]?\s*(\d+(?:\.\d+)?)|(?:已?完成|已修)\s*(\d+(?:\.\d+)?)\s*学分',
  ).firstMatch(name);
  if (doneMatch != null) {
    done = double.tryParse(doneMatch.group(1) ?? doneMatch.group(2)!);
  }
  final actualMatch = RegExp(
    r'实修学分\s*[:：]?\s*(\d+(?:\.\d+)?)|实修\s*(\d+(?:\.\d+)?)\s*学分',
  ).firstMatch(name);
  if (actualMatch != null) {
    actual = double.tryParse(actualMatch.group(1) ?? actualMatch.group(2)!);
  }
  if (req == null && done == null) {
    final bareCredit = RegExp(r'[\(（\[]\s*(\d+(?:\.\d+)?)\s*学分\s*[\)）\]]\s*$')
        .firstMatch(name);
    if (bareCredit != null) {
      req = double.tryParse(bareCredit.group(1)!);
    }
  }
  return (displayName: name, req: req, done: done, actual: actual);
}

({String displayName, double? req, double? done, double? actual})
    _extractModuleCredits(
  List<Element> cells,
  List<_LogicalCell> logical,
  _TableSchema schema,
  _ModuleNameInfo nameInfo,
) {
  final trailing = cells
      .skip(nameInfo.cellIndex + 1)
      .map((c) => _collapseWhitespace(c.text))
      .toList();
  final compactRow = logical.length < schema.headers.length &&
      nameInfo.logicalIndex + nameInfo.spanCols < schema.firstDataCol &&
      trailing.isNotEmpty &&
      _parseCredit(trailing.first) != null;

  double? req, done, actual;
  if (!compactRow) {
    req = _parseCredit(schema.textAt(logical, schema.reqCreditCol));
    done = _parseCredit(schema.textAt(logical, schema.doneCreditCol));
    actual = _parseCredit(schema.textAt(logical, schema.actualCreditCol));

    if (req == null &&
        schema.reqCreditCol < 0 &&
        schema.courseCreditCol >= 0) {
      req = _parseCredit(schema.textAt(logical, schema.courseCreditCol));
    }
  }

  // Fallback for compact module rows whose colspan didn't align with headers
  // (e.g., `<td>通识</td><td>12</td><td>3</td><td>6</td>` under a wider header).
  if (compactRow || (req == null && done == null && actual == null)) {
    if (trailing.length >= 2) {
      final firstNum = _parseCredit(trailing[0]);
      final secondNum = _parseCredit(trailing[1]);
      final thirdNum = trailing.length >= 3 ? _parseCredit(trailing[2]) : null;
      if (firstNum != null || secondNum != null || thirdNum != null) {
        req = firstNum;
        done = secondNum;
        actual = thirdNum;
      }
    } else if (trailing.length == 1) {
      req = _parseCredit(trailing[0]);
    }
  }

  final inline = _extractInlineCredits(nameInfo.cleanedName);
  req ??= inline.req;
  done ??= inline.done;
  actual ??= inline.actual;

  return (
    displayName: inline.displayName,
    req: req,
    done: done,
    actual: actual,
  );
}

bool? _extractModuleMet(
  List<Element> cells,
  List<_LogicalCell> logical,
  _TableSchema schema,
  _ModuleNameInfo nameInfo, {
  required double? req,
  required double? done,
}) {
  final candidates = <_LogicalCell>[];
  final statusCell = schema.cellAt(logical, schema.statusCol);
  if (statusCell != null) candidates.add(statusCell);
  final remarkCell = schema.cellAt(logical, schema.remarkCol);
  if (remarkCell != null) candidates.add(remarkCell);

  // Also inspect any trailing cells after the credit columns (handles short
  // group rows where status/deficit text sits in the cell right after credits).
  final afterCreditCol = [
    schema.actualCreditCol,
    schema.doneCreditCol,
    schema.reqCreditCol,
    nameInfo.logicalIndex + nameInfo.spanCols - 1,
  ].reduce((a, b) => a > b ? a : b);
  for (var i = afterCreditCol + 1; i < logical.length; i++) {
    if (i == schema.statusCol || i == schema.remarkCol) continue;
    candidates.add(logical[i]);
  }
  for (final cell in cells.skip(nameInfo.cellIndex + 1)) {
    final text = _collapseWhitespace(cell.text);
    if (_parseCredit(text) == null && text.isNotEmpty) {
      candidates.add(_LogicalCell(text: text, rawText: cell.text, element: cell));
    }
  }

  for (final candidate in candidates) {
    final byText = _parseMetToken(candidate.text);
    if (byText != null) return byText;
    final byIcon = _parseMetFromElement(candidate.element);
    if (byIcon != null) return byIcon;
  }

  if (req == null || done == null) return null;
  return done >= req;
}

bool? _parseMetToken(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed == '否' ||
      trimmed == '×' ||
      trimmed == '✗' ||
      trimmed == '✘' ||
      trimmed.toLowerCase() == 'no' ||
      RegExp('未完成|缺|未通过|未达标|不通过').hasMatch(trimmed)) {
    return false;
  }
  if (trimmed == '是' ||
      trimmed == '√' ||
      trimmed == '✓' ||
      trimmed == '✔' ||
      trimmed.toLowerCase() == 'yes' ||
      RegExp('已完成|完成|达标|已通过|通过').hasMatch(trimmed)) {
    return true;
  }
  return null;
}

bool? _parseMetFromElement(Element? element) {
  if (element == null) return null;
  for (final node in element.querySelectorAll('img, i, span, svg')) {
    final cues = [
      node.attributes['alt'] ?? '',
      node.attributes['title'] ?? '',
      node.attributes['src'] ?? '',
      node.classes.join(' '),
    ].join(' ').toLowerCase();
    if (cues.trim().isEmpty) continue;
    if (RegExp(r'unpass|notpass|fail|cross|error|delete|cancel|red|no\.(?:gif|png|jpg|svg)|未通过|未完成|否')
        .hasMatch(cues)) {
      return false;
    }
    if (RegExp(r'(?:^|[^a-z])(ok|pass|passed|yes|tick|check|checked|success|accept|green|通过|已完成|是)(?:[^a-z]|$)')
        .hasMatch(cues)) {
      return true;
    }
  }
  return null;
}

bool _rowHasTreeHint(Element row, List<Element> cells) {
  if (row.attributes.containsKey('data-depth') ||
      row.attributes.containsKey('data-level') ||
      row.attributes.containsKey('data-tt-id') ||
      row.attributes.containsKey('data-tt-parent-id') ||
      row.attributes.containsKey('data-parent') ||
      row.attributes.containsKey('data-parent-id') ||
      row.attributes.containsKey('data-pid') ||
      row.attributes.containsKey('pid') ||
      row.attributes.containsKey('parent') ||
      row.attributes.containsKey('parentid') ||
      row.attributes.containsKey('level') ||
      row.attributes.containsKey('depth') ||
      row.attributes.containsKey('aria-level') ||
      row.attributes.containsKey('onclick')) {
    return true;
  }
  final rowClass = row.classes.join(' ').toLowerCase();
  if (RegExp(
    r'\b(?:child-of-|treegrid-|group|category|module|parent|branch|folder|expanded|collapsed|level[-_]?\d|depth[-_]?\d|plan[-_]?group|tr[-_]?group)',
  ).hasMatch(rowClass)) {
    return true;
  }
  final rowId = row.id.toLowerCase();
  if (RegExp(r'^(?:node-|group[_-]|tr[_-]|plan[_-]?group|cat[_-])').hasMatch(rowId)) {
    return true;
  }
  for (final cell in cells.take(2)) {
    if (cell.attributes.containsKey('onclick')) return true;
    if (cell.querySelector('[onclick], .indenter, .expander, .toggle, .fold, .tree-indent') !=
        null) {
      return true;
    }
    if (_toggleOnlyPattern.hasMatch(_collapseWhitespace(cell.text))) {
      return true;
    }
    final imgs = cell.querySelectorAll('img');
    for (final img in imgs) {
      final src = (img.attributes['src'] ?? '').toLowerCase();
      if (RegExp(r'plus|minus|fold|expand|collapse|folder|tree|blank|elbow|tee|arrow')
          .hasMatch(src)) {
        return true;
      }
    }
  }
  return false;
}

String? _extractRowId(Element row) {
  for (final attr in const [
    'data-tt-id',
    'data-id',
    'data-node-id',
    'data-group-id',
    'groupid',
    'group-id',
    'node-id',
  ]) {
    final value = row.attributes[attr]?.trim();
    if (value != null && value.isNotEmpty) return value;
  }
  for (final cls in row.classes) {
    final m = RegExp(r'^treegrid-(?!parent-)(.+)$').firstMatch(cls);
    if (m != null) return m.group(1)!;
  }
  final id = row.id.trim();
  return id.isEmpty ? null : id;
}

List<String> _extractToggleTargets(Element row, List<Element> cells) {
  final targets = <String>[];
  void inspect(Element el) {
    for (final attr in const ['data-target', 'data-bs-target', 'aria-controls']) {
      final v = el.attributes[attr]?.trim();
      if (v != null && v.isNotEmpty) {
        targets.add(v.replaceFirst(RegExp(r'^[#.]'), ''));
      }
    }
    final jsSources = [
      el.attributes['onclick'],
      if ((el.attributes['href'] ?? '').trim().toLowerCase().startsWith('javascript:'))
        el.attributes['href'],
    ];
    for (final script in jsSources) {
      if (script == null || script.isEmpty) continue;
      for (final match in RegExp(
        r'''(?:toggle|display|show|hide|fold|expand|collapse|open|close)[A-Za-z0-9_]*\s*\((?:[^)'"]*,\s*)?['"]?([A-Za-z0-9_.\-#]+)['"]?''',
        caseSensitive: false,
      ).allMatches(script)) {
        final target = match.group(1)!.trim().replaceFirst(RegExp(r'^[#.]'), '');
        if (target.isNotEmpty &&
            target != 'this' &&
            target != 'event' &&
            target != 'true' &&
            target != 'false' &&
            target != 'null') {
          targets.add(target);
        }
      }
    }
  }

  inspect(row);
  for (final cell in cells.take(2)) {
    inspect(cell);
    for (final child in cell.querySelectorAll('[onclick], [href^="javascript:"], [data-target], [aria-controls]')) {
      inspect(child);
    }
  }
  return targets;
}

void _registerRowNodeIds(
  Element row,
  List<Element> cells,
  _CategoryNode node,
  Map<String, _CategoryNode> nodesById,
  Map<String, _CategoryNode> nodesByToggleTarget,
) {
  final rowId = _extractRowId(row);
  if (rowId != null) {
    nodesById[rowId] = node;
    // Also register normalized bare ID (e.g. `node-1` -> `node-1`, `group_1` -> `1`).
    final suffix = RegExp(r'^(?:node|group|tr|row|planGroup)[_-](.+)$', caseSensitive: false)
        .firstMatch(rowId)
        ?.group(1);
    if (suffix != null && suffix.isNotEmpty) {
      nodesById.putIfAbsent(suffix, () => node);
    }
  }
  for (final target in _extractToggleTargets(row, cells)) {
    nodesByToggleTarget[target] = node;
  }
}

_CategoryNode? _resolveExplicitParent(
  Element row,
  Map<String, _CategoryNode> nodesById,
  Map<String, _CategoryNode> nodesByToggleTarget,
) {
  if (nodesById.isEmpty && nodesByToggleTarget.isEmpty) return null;

  _CategoryNode? lookup(String? rawId) {
    if (rawId == null) return null;
    final key = rawId.trim().replaceFirst(RegExp(r'^[#.]'), '');
    if (key.isEmpty) return null;
    return nodesById[key] ?? nodesByToggleTarget[key];
  }

  // 1. jQuery treeTable v2 (`child-of-<id>`) & treegrid (`treegrid-parent-<id>`).
  for (final cls in row.classes) {
    final childOf = RegExp(r'^child-of-(.+)$').firstMatch(cls);
    if (childOf != null) {
      final found = lookup(childOf.group(1));
      if (found != null) return found;
    }
    final tgParent = RegExp(r'^treegrid-parent-(.+)$').firstMatch(cls);
    if (tgParent != null) {
      final found = lookup(tgParent.group(1));
      if (found != null) return found;
    }
  }

  // 2. Explicit parent attributes on `<tr>`.
  for (final attr in const [
    'data-tt-parent-id',
    'data-parent-id',
    'data-parent',
    'data-pid',
    'parent-id',
    'parentid',
    'parent_id',
    'parent',
    'pid',
    'p-id',
    'data-group-id',
    'data-group',
    'group',
  ]) {
    final found = lookup(row.attributes[attr]);
    if (found != null) return found;
  }

  // 3. Row `id`, `name`, or class matching an `onclick` toggle target or known parent class.
  final directTarget = lookup(row.id) ?? lookup(row.attributes['name']);
  if (directTarget != null && nodesByToggleTarget.containsValue(directTarget)) {
    return directTarget;
  }
  for (final cls in row.classes) {
    final byTarget = nodesByToggleTarget[cls];
    if (byTarget != null) return byTarget;
    final parentCls = RegExp(r'^(?:parent|pid|of|group|sub)[_-](.+)$').firstMatch(cls);
    if (parentCls != null) {
      final found = lookup(parentCls.group(1));
      if (found != null) return found;
    }
  }

  // 4. Parent `<tbody>` matching a toggle target (e.g. `<tbody id="detail_1" style="display:none">`).
  final tbody = row.parent;
  if (tbody != null && tbody.localName == 'tbody') {
    final tbodyMatch = nodesByToggleTarget[tbody.id] ??
        tbody.classes.map((c) => nodesByToggleTarget[c]).whereType<_CategoryNode>().firstOrNull;
    if (tbodyMatch != null) return tbodyMatch;
  }

  // 5. Hierarchical path ID prefix (e.g. `group_1_2` -> `group_1`, `node-1-2` -> `node-1`, `1.2.3` -> `1.2`).
  final rowId = _extractRowId(row);
  if (rowId != null) {
    var candidate = rowId;
    while (true) {
      final cut = RegExp(r'^(.*)[._-][^._-]+$').firstMatch(candidate);
      if (cut == null) break;
      candidate = cut.group(1)!;
      if (candidate.isEmpty) break;
      final found = nodesById[candidate];
      if (found != null) return found;
    }
  }

  return null;
}

_IndentMetric _computeIndent(
  Element row,
  Element cell,
  String rawCellText,
  int logicalColIndex,
  List<Element> cells,
  List<(_IndentMetric, _CategoryNode)> stack, {
  bool tableHasLeadingToggleCol = false,
}) {
  // 1. Explicit depth/level attributes or classes.
  for (final attr in const ['data-depth', 'data-level', 'depth', 'level', 'aria-level']) {
    final v = int.tryParse(row.attributes[attr] ?? '');
    if (v != null) return (kind: _IndentKind.explicit, value: v);
  }
  for (final cls in row.classes) {
    final m = RegExp(r'^(?:tree-|group-|plan-)?(?:level|depth|indent)[-_]?(\d+)$', caseSensitive: false)
        .firstMatch(cls);
    if (m != null) {
      return (kind: _IndentKind.explicit, value: int.parse(m.group(1)!));
    }
  }

  // 2. Visual CSS indentation on the name cell OR inner indenter elements.
  final cssPx = _extractCssIndentPx(cell);
  if (cssPx > 0) return (kind: _IndentKind.visual, value: cssPx);

  // 3. DOM spacer elements inside the name cell (classic EAMS tree icons/indents).
  final spacerUnits = _countSpacerElements(cell);
  if (spacerUnits > 0) {
    return (kind: _IndentKind.visual, value: spacerUnits * 16);
  }

  // 4. Real non-HTML text indentation (`&nbsp;`, full-width `\u3000`, tree-box prefixes).
  final nbspIndent = _countExplicitTextIndent(rawCellText);
  if (nbspIndent > 0) {
    return (kind: _IndentKind.visual, value: nbspIndent);
  }

  // 5. Leading blank column offset (only when cells before the name cell are empty spacers,
  //    not when the table uses column 0 as a toggle-icon column).
  if (logicalColIndex > 0 &&
      !tableHasLeadingToggleCol &&
      !_hasLeadingToggleCell(cells, cell)) {
    return (kind: _IndentKind.visual, value: logicalColIndex * 100);
  }

  // 6. Section numbering (`一、`, `（一）`, `1.`, `1.1`, `1.1.1`) when compatible with stack.
  final sectionLevel = _sectionNumberLevel(_cleanGroupName(rawCellText), stack);
  if (sectionLevel != null) {
    return (kind: _IndentKind.section, value: sectionLevel);
  }

  // Default root level: match the active stack's kind so an unindented root
  // properly sits above indented children regardless of HTML pretty-printing.
  if (stack.isNotEmpty && stack.first.$1.kind == _IndentKind.explicit) {
    return (kind: _IndentKind.explicit, value: 0);
  }
  return (kind: _IndentKind.visual, value: 0);
}

int _extractCssIndentPx(Element cell) {
  int parseStyle(String? style) {
    if (style == null || style.isEmpty) return 0;
    var best = 0;
    for (final m in RegExp(
      r'(?:padding-left|margin-left|text-indent)\s*:\s*(\d+(?:\.\d+)?)\s*(px|em|rem|pt|%)?',
      caseSensitive: false,
    ).allMatches(style)) {
      final numVal = double.tryParse(m.group(1)!) ?? 0;
      final unit = (m.group(2) ?? 'px').toLowerCase();
      final px = switch (unit) {
        'em' || 'rem' => (numVal * 16).round(),
        'pt' => (numVal * 1.33).round(),
        '%' => (numVal * 10).round(),
        _ => numVal.round(),
      };
      if (px > best) best = px;
    }
    return best;
  }

  var total = parseStyle(cell.attributes['style']);
  for (final child in cell.querySelectorAll('span, div, a, p')) {
    final childPx = parseStyle(child.attributes['style']);
    if (childPx > total) total = childPx;
  }
  return total;
}

int _countSpacerElements(Element cell) {
  var count = 0;
  for (final img in cell.querySelectorAll('img')) {
    final src = (img.attributes['src'] ?? '').toLowerCase();
    final cls = img.classes.join(' ').toLowerCase();
    if (RegExp(r'blank|space|spacer|empty|line|elbow|tee|vert|indent|tree[_-]?[lti]\b')
        .hasMatch('$src $cls')) {
      count++;
    }
  }
  for (final el in cell.querySelectorAll('span, i, div')) {
    final cls = el.classes.join(' ').toLowerCase();
    if (RegExp(r'\b(?:tree-indent|indent|spacer)\b').hasMatch(cls)) {
      count++;
    }
  }
  return count;
}

int _countExplicitTextIndent(String rawText) {
  // Ignore leading HTML source whitespace (spaces/tabs/newlines) and count only
  // intentional indentation characters: `&nbsp;` (\u00A0), ideographic space (\u3000),
  // and tree-drawing characters (`│`, `├`, `└`, `─`).
  final trimmedHtml = rawText.replaceFirst(RegExp(r'^[ \t\r\n]+'), '');
  var score = 0;
  for (var i = 0; i < trimmedHtml.length; i++) {
    final ch = trimmedHtml[i];
    if (ch == '\u00A0') {
      score += 1;
    } else if (ch == '\u3000') {
      score += 2;
    } else if (ch == '│' || ch == '├' || ch == '└' || ch == '─' || ch == '┃' || ch == '┣' || ch == '┗' || ch == '━') {
      score += 2;
    } else if (ch == ' ') {
      // Allow spaces interspersed with tree-box or &nbsp; characters only if we already started.
      if (score == 0) break;
    } else {
      break;
    }
  }
  return score;
}

bool _hasLeadingToggleCell(List<Element> cells, Element nameCell) {
  for (final cell in cells) {
    if (cell == nameCell) break;
    if (cell.querySelector('img, button, a, input, span, i') != null ||
        cell.attributes.containsKey('onclick') ||
        _toggleOnlyPattern.hasMatch(_collapseWhitespace(cell.text))) {
      return true;
    }
  }
  return false;
}

int? _sectionNumberLevel(
  String cleanedName,
  List<(_IndentMetric, _CategoryNode)> stack,
) {
  final decimal = RegExp(r'^(\d+(?:\.\d+)*)[、.\s]').firstMatch(cleanedName);
  if (decimal != null) {
    return decimal.group(1)!.split('.').length - 1;
  }
  if (RegExp(r'^[一二三四五六七八九十]+[、.\s]').hasMatch(cleanedName)) {
    return -2;
  }
  if (RegExp(r'^[（(][一二三四五六七八九十]+[）)]').hasMatch(cleanedName)) {
    return -1;
  }
  return null;
}

bool _shouldPopStack(_IndentMetric top, _IndentMetric incoming) {
  if (top.kind == incoming.kind) {
    return top.value >= incoming.value;
  }
  // Never let an unindented root (visual 0) stay under an explicit/section child,
  // and treat visual indent > 0 as nested under a section/explicit parent of depth 0.
  if (incoming.kind == _IndentKind.visual && incoming.value > 0) {
    return false;
  }
  if (incoming.kind == _IndentKind.visual && incoming.value == 0) {
    return true;
  }
  if (top.kind == _IndentKind.visual && top.value == 0) {
    if (incoming.kind == _IndentKind.section && incoming.value < 0) {
      return true;
    }
    return false;
  }
  return top.value >= incoming.value;
}

void _rebuildStackForNode(
  List<(_IndentMetric, _CategoryNode)> stack,
  _CategoryNode node,
) {
  final chain = <_CategoryNode>[];
  _CategoryNode? cursor = node;
  while (cursor != null) {
    chain.add(cursor);
    cursor = cursor.parent;
  }
  stack.clear();
  for (var i = chain.length - 1; i >= 0; i--) {
    final depth = chain.length - 1 - i;
    stack.add(((kind: _IndentKind.explicit, value: depth), chain[i]));
  }
}

int _courseStatusRank(PlanCourseStatus s) => switch (s) {
      PlanCourseStatus.passed => 4,
      PlanCourseStatus.studying => 3,
      PlanCourseStatus.failed => 2,
      PlanCourseStatus.pending => 1,
      PlanCourseStatus.unknown => 0,
    };

PlanCourseStatus _statusFromToken(String text, {required bool allowBareYesNo}) {
  if (text.isEmpty) return PlanCourseStatus.unknown;
  if (RegExp('在读|在修|修读中|正在修读').hasMatch(text)) {
    return PlanCourseStatus.studying;
  }
  if (RegExp('未通过|不及格|不通过|挂科').hasMatch(text)) {
    return PlanCourseStatus.failed;
  }
  if ((allowBareYesNo && (text == '否' || text == '×' || text == '✗')) ||
      RegExp('未修|未完成').hasMatch(text)) {
    return PlanCourseStatus.pending;
  }
  if ((allowBareYesNo && (text == '是' || text == '√' || text == '✓' || text == '✔')) ||
      RegExp('已通过|通过|已完成|免修|替代').hasMatch(text)) {
    return PlanCourseStatus.passed;
  }
  return PlanCourseStatus.unknown;
}

PlanCourseStatus _courseStatus(
  String value,
  String remark, {
  Element? statusElement,
}) {
  final remarkStatus = _statusFromToken(remark.trim(), allowBareYesNo: false);
  if (remarkStatus == PlanCourseStatus.studying) return remarkStatus;
  final primary = _statusFromToken(value.trim(), allowBareYesNo: true);
  if (primary != PlanCourseStatus.unknown) return primary;
  final iconMet = _parseMetFromElement(statusElement);
  if (iconMet == true) return PlanCourseStatus.passed;
  if (iconMet == false) return PlanCourseStatus.pending;
  return remarkStatus;
}

PlanCourseStatus _fallbackCourseStatus({
  required String grade,
  required double? reqCredit,
  required double? doneCredit,
}) {
  final g = grade.trim().toUpperCase();
  if (g == 'F' || g == 'NP' || g == '不及格' || g == '未通过') {
    return PlanCourseStatus.failed;
  }
  if (g == 'P' || g == '通过' || g == '免修') {
    return PlanCourseStatus.passed;
  }
  if (doneCredit != null && reqCredit != null && reqCredit > 0 && doneCredit >= reqCredit) {
    return PlanCourseStatus.passed;
  }
  return PlanCourseStatus.unknown;
}
