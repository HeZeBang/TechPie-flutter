import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/study_plan.dart';
import 'package:techpie/pages/study_plan_page.dart';
import 'package:techpie/services/campus/eams_client.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/study_plan_parser.dart';
import 'package:techpie/services/study_plan_service.dart';

import 'campus/campus_fixture.dart';

const progress = '''<table><tr><td>要求学分/完成学分/实修学分:</td><td>12 / 3 / 6</td></tr></table>
<table><tr><th>课程序号</th><th>课程代码</th><th>课程名称</th><th>要求学分</th><th>完成学分</th><th>实修学分</th><th>成绩</th><th>是否通过</th><th>备注</th></tr>
<tr><td colspan="3">通识</td><td>12</td><td>3</td><td>6</td><td>缺9分</td></tr>
<tr><td style="padding-left:16px" colspan="3">数学</td><td>6</td><td>3</td><td>6</td><td>否</td></tr>
<tr><td></td><td>MA100</td><td>代数</td><td>3</td><td>3</td><td>3</td><td>A</td><td>是</td><td></td></tr>
<tr><td></td><td>MA101</td><td>分析</td><td>3</td><td>0</td><td>3</td><td>--</td><td>否</td><td>正在修读</td></tr>
<tr><td></td><td>MA102</td><td>概率</td><td>--</td><td>0</td><td>0</td><td>--</td><td>未修</td><td></td></tr>
</table><form action="myPlanCompl!compulsoryInfo.action"><input type="hidden" name="group.id" value="2"></form>''';
const catalog =
    '''<table><tr><th>课程类别</th><th>课程代码</th><th>课程名称</th><th>学分</th><th>建议修读学期</th><th>是否必修</th><th>开课院系</th></tr>
<tr><td>数学</td><td>MA100</td><td>代数</td><td>3</td><td>1</td><td>是</td><td>理学院</td></tr></table>
<form action="myPlan!exportPdf.action"><input type="hidden" name="planId" value="99"></form>''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'parses EAMS nested groups, rowspan categories, missing credit figures and status in an isolate',
    () async {
      final plan = await compute(parseStudyPlan, (page: progress, detail: '', full: false));
      expect(plan.requiredCredits, 12);
      expect(plan.completionPercent, 25);
      final child = plan.categories.single.children.single;
      expect(child.depth, 1);
      expect(child.actual, 6);
      expect(child.met, isFalse);
      expect(child.courses.map((c) => c.status), [
        PlanCourseStatus.passed,
        PlanCourseStatus.studying,
        PlanCourseStatus.pending,
      ]);
      expect(child.courses.last.credits, isNull);
      final fullPlan = await compute(parseStudyPlan, (page: catalog, detail: '', full: true));
      final course = fullPlan.categories.single.courses.single;
      expect(
        (course.name, course.term, course.requiredCourse, course.department),
        ('代数', '1', true, '理学院'),
      );

      const rowspanHtml = '''<table>
        <tr><th>课程类别</th><th>课程代码</th><th>课程名称</th><th>学分</th><th>建议修读学期</th><th>是否必修</th><th>开课院系</th></tr>
        <tr><td rowspan="2">数学</td><td>MA100</td><td>代数</td><td>3</td><td>1</td><td>是</td><td>理学院</td></tr>
        <tr><td>MA101</td><td>分析</td><td>4</td><td>2</td><td>否</td><td>数学系</td></tr>
      </table>''';
      final spanned = await compute(parseStudyPlan, (page: rowspanHtml, detail: '', full: true));
      expect(spanned.categories.single.name, '数学');
      expect(spanned.categories.single.courses, hasLength(2));
      final second = spanned.categories.single.courses.last;
      expect(
        (second.code, second.name, second.credits, second.term, second.requiredCourse, second.department),
        ('MA101', '分析', 4.0, '2', false, '数学系'),
      );
    },
  );
  test(
    'lazy catalog and structured cache survive restart, reuse PDF form fields and clear cleanly',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final changes = ChangeNotifier();
      final fixture = CampusFixture('https://eams.shanghaitech.edu.cn', (request) {
        return switch (request.uri.path) {
          '/eams/myPlanCompl.action' => respond(progress),
          '/eams/myPlanCompl!compulsoryInfo.action' => respond(''),
          '/eams/myPlan.action' => respond(catalog),
          '/eams/myPlan!exportPdf.action' => respond(
              [0x25, 0x50, 0x44, 0x46, 0x2d, 0x31, 0x2e, 0x34],
            ),
          _ => throw StateError(request.uri.path),
        };
      });
      final eams = EamsClient(fixture.session, minInterval: Duration.zero);
      StudyPlanService open() => StudyPlanService(eams, storage, () => fixture.identity, changes);
      final first = open();
      await first.load();
      expect(fixture.requests.map((r) => r.uri.path), [
        '/eams/myPlanCompl.action',
        '/eams/myPlanCompl!compulsoryInfo.action',
      ]);
      expect(fixture.requests.last.data, {'group.id': '2'});
      await first.load(full: true);
      expect(fixture.requests.where((r) => r.uri.path == '/eams/myPlan.action'), hasLength(1));
      final pdf = await first.exportPdf();
      expect(pdf.take(5), [0x25, 0x50, 0x44, 0x46, 0x2d]);
      expect(fixture.requests.where((r) => r.uri.path == '/eams/myPlan.action'), hasLength(1));
      expect(fixture.requests.last.data, {'planId': '99'});
      first.dispose();
      final reopened = open();
      expect((await reopened.load(full: true)).categories.single.courses.single.code, 'MA100');
      expect(fixture.requests, hasLength(4));
      expect(prefs.getString('campus_cache_study_plan_catalog'), isNot(contains('<table>')));
      await storage.clearCampusCaches();
      expect(storage.studyPlanCache(false), isNull);
      expect(storage.studyPlanCache(true), isNull);
      await reopened.load(full: true);
      fixture.identity = (user: 'user', ids: 'second');
      changes.notifyListeners();
      expect(reopened.cached(full: false), isNull);
      expect(reopened.cached(full: true), isNull);
      expect(storage.studyPlanCache(false), isNull);
      expect(storage.studyPlanCache(true), isNull);
      reopened.dispose();
    },
  );
  test('corrupt or unversioned persisted cache is ignored and cleared on startup', () async {
    final legacyPlan = parseStudyPlan((page: progress, detail: '', full: false));
    SharedPreferences.setMockInitialValues({
      'campus_cache_study_plan_progress':
          '{"owner":"[\\"user\\",\\"bound\\"]","snapshot":${legacyPlan.toJson().isNotEmpty ? '{}' : '{}'}}',
      'campus_cache_study_plan_catalog': '{"owner":"[\\"user\\",\\"bound\\"]","snapshot":{"bad":1}}',
    });
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    // Store a structurally valid snapshot WITHOUT `version` (pre-PR-#365 cache).
    await storage.saveStudyPlanCache(false, {
      'owner': '["user","bound"]',
      'snapshot': legacyPlan.toJson(),
    });
    final f = CampusFixture('https://eams.shanghaitech.edu.cn', (r) => respond(progress));
    final service = StudyPlanService(
      EamsClient(f.session, minInterval: Duration.zero),
      storage,
      () => f.identity,
      ChangeNotifier(),
    );
    expect(service.cached(full: false), isNull);
    expect(service.cached(full: true), isNull);
    expect(prefs.getString('campus_cache_study_plan_progress'), isNull);
    expect(prefs.getString('campus_cache_study_plan_catalog'), isNull);
    service.dispose();
  });
  testWidgets(
    'phone layout displays cached progress, filters course rows and switches to the catalog',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService(await SharedPreferences.getInstance());
      final f = CampusFixture(
        'https://eams.shanghaitech.edu.cn',
        (request) => throw StateError('offline'),
      );
      final owner = '["user","bound"]';
      for (final full in [false, true]) {
        final plan = parseStudyPlan((page: full ? catalog : progress, detail: '', full: full));
        await storage.saveStudyPlanCache(full, {
          'version': StudyPlanService.cacheVersion,
          'owner': owner,
          'snapshot': plan.toJson(),
        });
      }
      final service = StudyPlanService(
        EamsClient(f.session),
        storage,
        () => f.identity,
        ChangeNotifier(),
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(MaterialApp(home: StudyPlanPage(service: service)));
      await tester.pumpAndSettle();
      expect(find.text('已完成 3 / 12 学分'), findsOneWidget);
      await tester.tap(find.text('通识'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('数学'));
      await tester.pumpAndSettle();
      expect(find.text('代数'), findsOneWidget);
      await tester.tap(find.text('仅看未完成'));
      await tester.pumpAndSettle();
      expect(find.text('代数'), findsNothing);
      expect(find.text('分析'), findsOneWidget);
      await tester.tap(find.text('完整方案'));
      await tester.pumpAndSettle();
      expect(find.text('没有符合条件的课程或模块'), findsOneWidget);
      await tester.tap(find.text('仅看未完成'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'MA100');
      await tester.pumpAndSettle();
      expect(find.text('代数'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(f.requests, isEmpty);
      await tester.pumpWidget(const SizedBox());
      service.dispose();
    },
  );
  test('unbound plan is an empty state and a non-PDF response fails export', () async {
    SharedPreferences.setMockInitialValues({});
    final f = CampusFixture('https://eams.shanghaitech.edu.cn', (r) => respond('<p>尚未绑定培养方案</p>'));
    final change = ChangeNotifier();
    final service = StudyPlanService(
      EamsClient(f.session, minInterval: Duration.zero),
      StorageService(await SharedPreferences.getInstance()),
      () => f.identity,
      change,
    );
    expect((await service.load()).categories, isEmpty);
    await expectLater(service.exportPdf(), throwsFormatException);
    expect(f.requests.last.method, 'POST');
    expect(f.requests.last.uri.path, '/eams/myPlan!exportPdf.action');
    service.dispose();
  });

  test(
    'parses multi-column infoTable, toggle icon columns, non-colspan rows and pretty-printed padding indentation',
    () async {
      const htmlDoc = '''
      <table class="infoTable">
        <tr>
          <td class="title">专业:</td><td>计算机科学与技术</td>
          <td class="title">要求学分/完成学分/实修学分:</td><td>128 / 96 / 100</td>
        </tr>
      </table>
      <table class="gridtable">
        <thead>
          <tr>
            <th rowspan="2"></th>
            <th rowspan="2">课程代码</th>
            <th rowspan="2">课程名称</th>
            <th colspan="3">学分</th>
            <th rowspan="2">成绩</th>
            <th rowspan="2">是否通过</th>
            <th rowspan="2">备注</th>
          </tr>
          <tr>
            <th>要求</th>
            <th>完成</th>
            <th>实修</th>
          </tr>
        </thead>
        <tbody>
          <tr id="group_1">
            <td><img src="/eams/static/images/tree/minus.gif"/></td>
            <td colspan="2">
              [-] 通识教育
            </td>
            <td>30</td><td>24</td><td>27</td><td></td><td><img src="no.gif" alt="否"/></td><td>缺6分</td>
          </tr>
          <tr id="group_1_1">
            <td></td>
            <td colspan="2" style="padding-left: 16px">
              <span class="toggle">[-]</span> 数学基础
            </td>
            <td>12</td><td>12</td><td>12</td><td></td><td><img src="ok.gif" title="通过"/></td><td></td>
          </tr>
          <tr>
            <td></td><td>MATH1111</td><td>数学分析I</td><td>4</td><td>4</td><td>4</td><td>A</td><td><img src="ok.gif"/></td><td></td>
          </tr>
          <tr>
            <td>小计</td><td></td><td></td><td>12</td><td>12</td><td>12</td><td></td><td></td><td></td>
          </tr>
          <tr id="group_2">
            <td>▼</td>
            <td>专业核心</td>
            <td></td>
            <td>40</td><td>32</td><td>36</td><td></td><td>否</td><td></td>
          </tr>
          <tr>
            <td></td><td>CS101</td><td>数据结构</td><td>4</td><td>0</td><td>4</td><td>--</td><td>否</td><td>修读中</td>
          </tr>
          <tr>
            <td colspan="3">总计</td><td>128</td><td>96</td><td>100</td><td></td><td>否</td><td></td>
          </tr>
        </tbody>
      </table>
      ''';

      final plan = await compute(parseStudyPlan, (page: htmlDoc, detail: '', full: false));
      expect(plan.requiredCredits, 128);
      expect(plan.completed, 96);
      expect(plan.categories.map((c) => c.name), ['通识教育', '专业核心']);

      final genEd = plan.categories[0];
      expect((genEd.requiredCredits, genEd.completed, genEd.actual, genEd.met), (30.0, 24.0, 27.0, false));
      expect(genEd.children.single.name, '数学基础');
      expect(genEd.children.single.depth, 1);
      expect(genEd.children.single.met, isTrue);
      expect(genEd.children.single.courses.single.code, 'MATH1111');
      expect(genEd.children.single.courses.single.status, PlanCourseStatus.passed);

      final major = plan.categories[1];
      expect((major.requiredCredits, major.completed, major.actual, major.met), (40.0, 32.0, 36.0, false));
      expect(major.courses.single.code, 'CS101');
      expect(major.courses.single.status, PlanCourseStatus.studying);
    },
  );

  test(
    'parses treeTable child-of / treegrid / onclick tbody folding and nested course tables accurately',
    () async {
      const treeTableHtml = '''
      <table class="gridtable">
        <tr><th>课程组/课程</th><th>课程代码</th><th>课程名称</th><th>要求学分</th><th>完成学分</th><th>实修学分</th><th>是否通过</th></tr>
        <tr id="node-1">
          <td colspan="3">通识模块</td><td>20</td><td>10</td><td>14</td><td>否</td>
        </tr>
        <tr id="node-2" class="child-of-node-1">
          <td colspan="3">人文社科</td><td>10</td><td>6</td><td>6</td><td>否</td>
        </tr>
        <tr class="child-of-node-2" style="display:none">
          <td></td><td>GEHA1001</td><td>世界史</td><td>3</td><td>3</td><td>3</td><td>是</td>
        </tr>
        <tr class="child-of-node-1" style="display:none">
          <td></td><td>GEPE1001</td><td>体育</td><td>1</td><td>1</td><td>1</td><td>是</td>
        </tr>
        <tr id="node-3" onclick="toggleGroup('sub_3')">
          <td colspan="3">实践模块</td><td>8</td><td>0</td><td>0</td><td>否</td>
        </tr>
        <tbody id="sub_3" style="display:none">
          <tr>
            <td></td><td>PRAC1001</td><td>社会实践</td><td>2</td><td>0</td><td>0</td><td>未修</td>
          </tr>
        </tbody>
      </table>
      ''';

      final treePlan = await compute(parseStudyPlan, (page: treeTableHtml, detail: '', full: false));
      expect(treePlan.categories.map((c) => c.name), ['通识模块', '实践模块']);
      expect(treePlan.categories[0].children.single.name, '人文社科');
      expect(treePlan.categories[0].children.single.courses.single.code, 'GEHA1001');
      // Direct child course under node-1 after child group node-2 must stay under node-1.
      expect(treePlan.categories[0].courses.single.code, 'GEPE1001');
      expect(treePlan.categories[1].courses.single.code, 'PRAC1001');
      // Fallback total from root modules when no summary table exists.
      expect(treePlan.requiredCredits, 28);
      expect(treePlan.completed, 10);

      const nestedTableHtml = '''
      <table class="planTable">
        <tr><th>课程模块</th><th>要求学分</th><th>完成学分</th><th>实修学分</th><th>完成情况</th></tr>
        <tr onclick="toggle('detail_a')"><td>[-] 学科基础</td><td>16</td><td>12</td><td>12</td><td>未完成</td></tr>
        <tr id="detail_a" style="display:none">
          <td colspan="5">
            <table>
              <tr><th>课程代码</th><th>课程名称</th><th>学分</th><th>是否通过</th></tr>
              <tr><td>PHYS1001</td><td>大学物理</td><td>4</td><td>是</td></tr>
            </table>
          </td>
        </tr>
        <tr onclick="toggle('detail_b')"><td>[-] 专业选修</td><td>12</td><td>4</td><td>4</td><td>未完成</td></tr>
        <tr id="detail_b" style="display:none">
          <td colspan="5">
            <table>
              <tr><th>课程代码</th><th>课程名称</th><th>学分</th><th>是否通过</th></tr>
              <tr><td>CS2001</td><td>编译原理</td><td>4</td><td>是</td></tr>
            </table>
          </td>
        </tr>
      </table>
      ''';

      final nestedPlan = await compute(parseStudyPlan, (page: nestedTableHtml, detail: '', full: false));
      expect(nestedPlan.categories.map((c) => c.name), ['学科基础', '专业选修']);
      expect(nestedPlan.categories[0].courses.map((c) => c.code), ['PHYS1001']);
      expect(nestedPlan.categories[1].courses.map((c) => c.code), ['CS2001']);
    },
  );

  test(
    'parses full curriculum multi-level rowspan categories, empty elective rows, panel tables and compulsoryInfo detail',
    () async {
      const fullPlanHtml = '''
      <table class="planTable">
        <thead>
          <tr>
            <th colspan="2">课程类别</th>
            <th>要求学分</th>
            <th>课程代码</th>
            <th>课程名称</th>
            <th>学分</th>
            <th>建议修读学期</th>
            <th>是否必修</th>
            <th>开课院系</th>
          </tr>
        </thead>
        <tbody>
          <tr>
            <td rowspan="4">通识教育</td>
            <td rowspan="2">数学基础</td>
            <td rowspan="2">8</td>
            <td>MA100</td><td>线性代数</td><td>4</td><td>1</td><td>必修</td><td>数学学院</td>
          </tr>
          <tr>
            <td>MA101</td><td>微积分</td><td>4</td><td>2</td><td>必修</td><td>数学学院</td>
          </tr>
          <tr>
            <td>物理基础</td>
            <td>4</td>
            <td>PH100</td><td>力学</td><td>4</td><td>1</td><td>必修</td><td>物质学院</td>
          </tr>
          <tr>
            <td>人文任选</td>
            <td>6</td>
            <td colspan="6">无指定课程</td>
          </tr>
          <tr>
            <td colspan="2">毕业设计</td>
            <td>8</td>
            <td>CS4999</td><td>毕业论文</td><td>8</td><td>8</td><td>必修</td><td>信息学院</td>
          </tr>
        </tbody>
      </table>
      ''';

      final fullPlan = await compute(parseStudyPlan, (page: fullPlanHtml, detail: '', full: true));
      expect(fullPlan.categories.map((c) => c.name), ['通识教育', '毕业设计']);
      final genEd = fullPlan.categories[0];
      expect(genEd.children.map((c) => c.name), ['数学基础', '物理基础', '人文任选']);
      expect(genEd.children[0].requiredCredits, 8);
      expect(genEd.children[0].courses.map((c) => c.code), ['MA100', 'MA101']);
      expect(genEd.children[1].requiredCredits, 4);
      expect(genEd.children[1].courses.single.code, 'PH100');
      expect(genEd.children[2].requiredCredits, 6);
      expect(genEd.children[2].courses, isEmpty);
      expect(fullPlan.categories[1].requiredCredits, 8);
      expect(fullPlan.categories[1].courses.single.code, 'CS4999');

      // compulsoryInfo detail should not dump courses into the last unrelated subgroup of pages.page.
      const detailHtml = '''
      <table>
        <tr><th>课程类别</th><th>课程代码</th><th>课程名称</th><th>学分</th><th>是否通过</th></tr>
        <tr><td>数学</td><td>MA102</td><td>概率</td><td>3</td><td>已通过</td></tr>
        <tr><td>专业必修</td><td>CS100</td><td>程序设计与算法</td><td>4</td><td>未修</td></tr>
      </table>
      ''';
      final merged = await compute(parseStudyPlan, (page: progress, detail: detailHtml, full: false));
      final mathGroup = merged.categories.first.children.single;
      // Existing MA102 in `数学` is upgraded instead of duplicated.
      expect(mathGroup.courses.where((c) => c.code == 'MA102'), hasLength(1));
      expect(
        mathGroup.courses.firstWhere((c) => c.code == 'MA102').status,
        PlanCourseStatus.passed,
      );
      // New category from detail becomes its own root, not inside `数学`.
      expect(merged.categories.map((c) => c.name), ['通识', '专业必修']);
      expect(merged.categories[1].courses.single.code, 'CS100');

      // Panel-based separate tables without category columns fall back to preceding heading.
      const panelHtml = '''
      <div class="group-header" onclick="toggle('g1')">通识核心</div>
      <div id="g1">
        <table>
          <tr><th>课程代码</th><th>课程名称</th><th>学分</th></tr>
          <tr><td>GE101</td><td>导论</td><td>2</td></tr>
        </table>
      </div>
      <div class="group-header" onclick="toggle('g2')">专业方向</div>
      <div id="g2">
        <table>
          <tr><th>课程代码</th><th>课程名称</th><th>学分</th></tr>
          <tr><td>CS301</td><td>操作系统</td><td>4</td></tr>
        </table>
      </div>
      ''';
      final panelPlan = await compute(parseStudyPlan, (page: panelHtml, detail: '', full: true));
      expect(panelPlan.categories.map((c) => c.name), ['通识核心', '专业方向']);
      expect(panelPlan.categories[0].courses.single.code, 'GE101');
      expect(panelPlan.categories[1].courses.single.code, 'CS301');
    },
  );

  testWidgets(
    'identically named subgroups fold independently and empty leaf modules render cleanly',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService(await SharedPreferences.getInstance());
      final f = CampusFixture(
        'https://eams.shanghaitech.edu.cn',
        (request) => throw StateError('offline'),
      );
      final snapshot = StudyPlanSnapshot(
        [
          PlanCategoryProgress(
            '通识教育',
            0,
            requiredCredits: 10,
            completed: 6,
            met: false,
            children: [
              PlanCategoryProgress(
                '必修课',
                1,
                requiredCredits: 6,
                completed: 6,
                met: true,
                courses: const [
                  PlanCourseItem('GE101', '通识必修A', 3, '1', true, '通识中心', PlanCourseStatus.passed),
                ],
              ),
              PlanCategoryProgress(
                '人文任选',
                1,
                requiredCredits: 4,
                completed: 0,
                met: false,
              ),
            ],
          ),
          PlanCategoryProgress(
            '专业教育',
            0,
            requiredCredits: 12,
            completed: 0,
            met: false,
            children: [
              PlanCategoryProgress(
                '必修课',
                1,
                requiredCredits: 12,
                completed: 0,
                met: false,
                courses: const [
                  PlanCourseItem('CS101', '专业必修B', 4, '2', true, '信息学院', PlanCourseStatus.pending),
                ],
              ),
            ],
          ),
        ],
        22,
        6,
        DateTime(2026, 12, 31),
      );
      await storage.saveStudyPlanCache(false, {
        'version': StudyPlanService.cacheVersion,
        'owner': '["user","bound"]',
        'snapshot': snapshot.toJson(),
      });
      final service = StudyPlanService(
        EamsClient(f.session),
        storage,
        () => f.identity,
        ChangeNotifier(),
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(MaterialApp(home: StudyPlanPage(service: service)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('通识教育'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('专业教育'));
      await tester.pumpAndSettle();

      // Expand ONLY the first `必修课` (under 通识教育); the second `必修课` must remain collapsed.
      expect(find.text('必修课'), findsNWidgets(2));
      await tester.tap(find.text('必修课').first);
      await tester.pumpAndSettle();
      expect(find.text('通识必修A'), findsOneWidget);
      expect(find.text('专业必修B'), findsNothing);
      // Leaf elective module `人文任选` is rendered as a non-expandable TpCell.
      expect(find.text('人文任选'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      service.dispose();
    },
  );

  test(
    'parses real ShanghaiTech EAMS planTable (summary rows, term matrix, nbsp course index, 全程总计, 备注)',
    () async {
      const liveStylePlanTable = '''
      <table><tr><td>
      <table class="planTable">
        <tr>
          <td colspan="5" rowspan="2">分类</td>
          <td rowspan="2">课程代码</td>
          <td rowspan="2">课程名称</td>
          <td rowspan="2">学分</td>
          <td colspan="4">建议修读学期</td>
          <td rowspan="2">是否必修</td>
          <td rowspan="2">开课院系</td>
          <td rowspan="2">备注</td>
        </tr>
        <tr><td>1</td><td>2</td><td>3</td><td>4</td></tr>
        <tr>
          <td colspan="1" class="group">人文社科通识课程</td>
          <td colspan="1" class="group">思政理论课</td>
          <td colspan="3" class="group"></td>
          <td>GESS1028</td>
          <td class="course">&nbsp;1&nbsp;思想道德与法治</td>
          <td class="credit_hour">2</td>
          <td class="credit_hour">√</td>
          <td class="credit_hour">√</td>
          <td class="credit_hour"></td>
          <td class="credit_hour"></td>
          <td class="credit_hour">是</td>
          <td class="credit_hour">思政部</td>
          <td></td>
        </tr>
        <tr>
          <td colspan="1" class="group">人文社科通识课程</td>
          <td colspan="1" class="group">思政理论课</td>
          <td colspan="3" class="group">思政选修课</td>
          <td>GEHA1143</td>
          <td class="course">&nbsp;152&nbsp;1800年以后的东亚文明史</td>
          <td class="credit_hour">2</td>
          <td class="credit_hour"></td>
          <td class="credit_hour"></td>
          <td class="credit_hour"></td>
          <td class="credit_hour">√</td>
          <td class="credit_hour">否</td>
          <td class="credit_hour">人文学院</td>
          <td></td>
        </tr>
        <tr>
          <td colspan="1" class="group">人文社科通识课程</td>
          <td colspan="1" class="group">思政理论课</td>
          <td colspan="3" class="group">思政选修课</td>
          <td colspan="2" class="credit_hour summary">应修学分</td>
          <td class="credit_hour summary">2</td>
          <td></td><td></td><td></td><td></td><td></td><td></td><td></td>
        </tr>
        <tr>
          <td colspan="1" class="group">人文社科通识课程</td>
          <td colspan="1" class="group">思政理论课</td>
          <td colspan="5" class="credit_hour summary">学分小计</td>
          <td class="credit_hour summary">16</td>
          <td></td><td></td><td></td><td></td><td></td><td></td><td></td>
        </tr>
        <tr>
          <td colspan="1" class="group">人文社科通识课程</td>
          <td colspan="6" class="credit_hour summary">学分小计</td>
          <td class="credit_hour summary">38</td>
          <td></td><td></td><td></td><td></td><td></td><td></td><td></td>
        </tr>
        <tr>
          <td colspan="7" class="group">任意选修课</td>
          <td class="credit_hour">9</td>
          <td></td><td></td><td></td><td></td><td></td><td></td><td></td>
        </tr>
        <tr>
          <td colspan="7" class="summary">全程总计</td>
          <td class="credit_hour summary">47</td>
          <td></td><td></td><td></td><td></td><td></td><td></td><td></td>
        </tr>
        <tr>
          <td colspan="6">备注</td>
          <td colspan="9">培养方案中的非必修课皆以每学期选课前公布为准。</td>
        </tr>
      </table>
      </td></tr></table>
      ''';

      final plan = await compute(
        parseStudyPlan,
        (page: liveStylePlanTable, detail: '', full: true),
      );
      expect(plan.requiredCredits, 47);
      expect(plan.categories.map((c) => c.name), ['人文社科通识课程', '任意选修课']);
      final humanities = plan.categories[0];
      expect(humanities.requiredCredits, 38);
      expect(humanities.children.map((c) => c.name), ['思政理论课']);
      final politics = humanities.children.single;
      expect(politics.requiredCredits, 16);
      expect(politics.courses.single.name, '思想道德与法治');
      expect(politics.courses.single.term, '第 1、2 学期');
      expect(politics.children.map((c) => c.name), ['思政选修课']);
      final elective = politics.children.single;
      expect(elective.requiredCredits, 2);
      expect(elective.courses.single.name, '1800年以后的东亚文明史');
      expect(elective.courses.single.term, '第 4 学期');
      expect(plan.categories[1].requiredCredits, 9);
    },
  );

  test(
    'parses real ShanghaiTech EAMS myPlanCompl annotated credits, compulsoryInfo table and edge-case rows',
    () async {
      const complHtml = '''
      <table class="infoTable">
        <tr><td class="title">要求学分/完成学分/实修学分:</td><td class="content">140&nbsp;/&nbsp;140&nbsp;/&nbsp;142</td></tr>
      </table>
      <table class="formTable">
        <tr><td>序号</td><td>课程序号</td><td>课程名称</td><td>要求学分</td><td>完成学分</td><td>实修学分</td><td>成绩</td><td>是否通过</td><td>备注</td></tr>
        <tr class="darkColumn"><td colspan="3">一&nbsp;专业课程</td><td>58</td><td>58</td><td>62</td><td></td><td>是</td><td></td></tr>
        <tr class="darkColumn"><td colspan="3">(一)&nbsp;专业选修</td><td>34</td><td>34</td><td>42</td><td></td><td>是</td><td></td></tr>
        <tr class="darkColumn"><td colspan="3">1&nbsp;本学科选修</td><td>29</td><td>29</td><td>33</td><td></td><td>是</td><td></td></tr>
        <tr class="darkColumn"><td colspan="3">1.1&nbsp;方向必修</td><td>11</td><td>11</td><td>16</td><td></td><td>是</td><td></td></tr>
        <tr class="darkColumn"><td colspan="3">1.1.1&nbsp;软件与系统方向</td><td>11</td><td>4</td><td>4</td><td></td><td>缺7分 缺 2 门</td><td></td></tr>
        <tr><td>1</td><td>CS120</td><td>计算机网络</td><td>4</td><td>4</td><td>4</td><td>--</td><td>是</td><td>在读 学期：1</td></tr>
        <tr class="darkColumn"><td colspan="3">二&nbsp;任意选修课</td><td>9</td><td>9</td><td>0(另转换11学分)</td><td></td><td>是</td><td></td></tr>
      </table>
      ''';
      const compulsoryHtml = '''
      <table class="formTable">
        <tr><td>课程</td><td>代码</td><td>名称</td><td>学分</td><td>完成学分</td><td>成绩</td><td>通过否</td><td>备注</td></tr>
        <tr><td>必修</td><td>CS130</td><td>操作系统I</td><td>4</td><td>0</td><td>--</td><td>否</td><td></td></tr>
      </table>
      ''';
      final plan = await compute(
        parseStudyPlan,
        (page: complHtml, detail: compulsoryHtml, full: false),
      );
      expect((plan.requiredCredits, plan.completed), (140.0, 140.0));
      expect(plan.categories.map((c) => c.name), ['一 专业课程', '二 任意选修课', '必修课程']);
      final leaf = plan.categories[0].children.single.children.single.children.single.children.single;
      expect(leaf.depth, 4);
      expect(leaf.met, isFalse);
      expect(leaf.courses.single.status, PlanCourseStatus.studying);
      expect(plan.categories[1].actual, 0);
      expect(plan.categories[2].courses.single.code, 'CS130');
      expect(plan.categories[2].courses.single.status, PlanCourseStatus.pending);

      // Edge cases: icon-less sibling root in a toggle-icon table + multi-arg onclick.
      const toggleEdgeHtml = '''
      <table>
        <tr><th></th><th>课程代码</th><th>课程名称</th><th>要求学分</th><th>完成学分</th></tr>
        <tr onclick="toggleGroup(this, 'sub_a')"><td><img src="minus.gif"/></td><td colspan="2">模块A</td><td>10</td><td>6</td></tr>
        <tr class="sub_a"><td></td><td>CS101</td><td>课程A</td><td>4</td><td>4</td></tr>
        <tr><td></td><td colspan="2">模块B</td><td>6</td><td>6</td></tr>
      </table>
      ''';
      final edgePlan = await compute(
        parseStudyPlan,
        (page: toggleEdgeHtml, detail: '', full: false),
      );
      expect(edgePlan.categories.map((c) => c.name), ['模块A', '模块B']);
      expect(edgePlan.categories[0].courses.single.code, 'CS101');
      expect(edgePlan.categories[1].depth, 0);
    },
  );

  testWidgets(
    'TpExpansionTile preserves expanded state via PageStorageKey across tab switches',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService(await SharedPreferences.getInstance());
      final f = CampusFixture(
        'https://eams.shanghaitech.edu.cn',
        (request) => throw StateError('offline'),
      );
      final owner = '["user","bound"]';
      for (final full in [false, true]) {
        final plan = parseStudyPlan((page: full ? catalog : progress, detail: '', full: full));
        await storage.saveStudyPlanCache(full, {
          'version': StudyPlanService.cacheVersion,
          'owner': owner,
          'snapshot': plan.toJson(),
        });
      }
      final service = StudyPlanService(
        EamsClient(f.session),
        storage,
        () => f.identity,
        ChangeNotifier(),
      );
      await tester.pumpWidget(MaterialApp(home: StudyPlanPage(service: service)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('通识'));
      await tester.pumpAndSettle();
      expect(find.text('数学'), findsOneWidget);

      // Switch to 完整方案 and back to 完成进度; 通识 must stay expanded.
      await tester.tap(find.text('完整方案'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成进度'));
      await tester.pumpAndSettle();
      expect(find.text('数学'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      service.dispose();
    },
  );
}
