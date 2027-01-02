import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/components/components.dart';
import 'package:techpie/theme/theme.dart';
import 'package:techpie/widgets/design_system/design_system.dart';

void main() {
  testWidgets(
    'TpSkeletonScope drives per-component skeletons and respects disableAnimations',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TpSkeletonScope(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TpSectionCardSkeleton(
                      children: [
                        TpCellSkeleton(
                          hasLeading: true,
                          hasSubtitle: true,
                          hasTrailing: true,
                          showDivider: true,
                        ),
                        TpCellSkeleton.toggle(
                          hasLeading: true,
                          hasSubtitle: true,
                          showDivider: true,
                        ),
                        TpCellSkeleton.copyable(hasSubtitle: true),
                      ],
                    ),
                    TpAccentRowSkeleton(
                      hasSubtitle: true,
                      hasTrailing: true,
                      showDivider: true,
                    ),
                    TpProgressRowSkeleton(hasSubtitle: true),
                    TpBannerSkeleton(hasTitle: true, hasAction: true),
                    TpAvatarSkeleton(size: 44),
                    TpFeatureGridSkeleton(itemCount: 4, columns: 4),
                    TpCampusCardStripSkeleton(expandedCard: false),
                    TpCampusCardStripSkeleton(expandedCard: true),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(TpSkeletonScope), findsOneWidget);
      expect(find.byType(TpCellSkeleton), findsNWidgets(3));
      expect(find.byType(TpAccentRowSkeleton), findsOneWidget);
      expect(find.byType(TpProgressRowSkeleton), findsOneWidget);
      expect(find.byType(TpCampusCardStripSkeleton), findsNWidgets(2));

      // Under Reduce Motion, renders static bones with zero exceptions.
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: TpSkeletonScope(
                child: TpCellSkeleton(hasLeading: true, hasSubtitle: true),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(TpCellSkeleton), findsOneWidget);
    },
  );

  testWidgets(
    'per-component skeletons closely match the height of their real components',
    (tester) async {
      final accentRealKey = GlobalKey();
      final accentSkelKey = GlobalKey();
      final progressRealKey = GlobalKey();
      final progressSkelKey = GlobalKey();
      final cellRealKey = GlobalKey();
      final cellSkelKey = GlobalKey();
      final compactCardRealKey = GlobalKey();
      final compactCardSkelKey = GlobalKey();
      final expandedCardRealKey = GlobalKey();
      final expandedCardSkelKey = GlobalKey();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TpSkeletonScope(
                child: Column(
                  children: [
                    KeyedSubtree(
                      key: accentRealKey,
                      child: const TpAccentRow(
                        accentColor: Colors.blue,
                        title: '计算机体系结构',
                        subtitle: '08:15 – 09:55 · 1A-204',
                      ),
                    ),
                    KeyedSubtree(
                      key: accentSkelKey,
                      child: const TpAccentRowSkeleton(hasSubtitle: true),
                    ),
                    KeyedSubtree(
                      key: progressRealKey,
                      child: const TpProgressRow(
                        title: 'Lab 3: RISC-V',
                        subtitle: 'CS110 · Gradescope',
                        trailingLabel: '剩 5 小时',
                        progress: 0.7,
                        color: Colors.red,
                      ),
                    ),
                    KeyedSubtree(
                      key: progressSkelKey,
                      child: const TpProgressRowSkeleton(hasSubtitle: true),
                    ),
                    KeyedSubtree(
                      key: cellRealKey,
                      child: const TpCell(
                        icon: TpIcons.course,
                        title: '课程名称',
                        subtitle: '详细信息',
                      ),
                    ),
                    KeyedSubtree(
                      key: cellSkelKey,
                      child: const TpCellSkeleton(
                        hasLeading: true,
                        hasSubtitle: true,
                      ),
                    ),
                    KeyedSubtree(
                      key: compactCardRealKey,
                      child: TpCampusCardStrip(
                        configured: true,
                        balanceText: '¥ 128.50',
                        onToggleHideBalance: () {},
                        onOpenPayCode: () {},
                      ),
                    ),
                    KeyedSubtree(
                      key: compactCardSkelKey,
                      child: const TpCampusCardStripSkeleton(
                        expandedCard: false,
                      ),
                    ),
                    KeyedSubtree(
                      key: expandedCardRealKey,
                      child: TpCampusCardStrip(
                        configured: true,
                        balanceText: '¥ 128.50',
                        expandedCard: true,
                        onToggleHideBalance: () {},
                        onOpenPayCode: () {},
                      ),
                    ),
                    KeyedSubtree(
                      key: expandedCardSkelKey,
                      child: const TpCampusCardStripSkeleton(
                        expandedCard: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        (tester.getSize(find.byKey(accentRealKey)).height -
                tester.getSize(find.byKey(accentSkelKey)).height)
            .abs(),
        lessThanOrEqualTo(4.0),
      );
      expect(
        (tester.getSize(find.byKey(progressRealKey)).height -
                tester.getSize(find.byKey(progressSkelKey)).height)
            .abs(),
        lessThanOrEqualTo(4.0),
      );
      expect(
        (tester.getSize(find.byKey(cellRealKey)).height -
                tester.getSize(find.byKey(cellSkelKey)).height)
            .abs(),
        lessThanOrEqualTo(4.0),
      );
      expect(
        (tester.getSize(find.byKey(compactCardRealKey)).height -
                tester.getSize(find.byKey(compactCardSkelKey)).height)
            .abs(),
        lessThanOrEqualTo(4.0),
      );
      expect(
        (tester.getSize(find.byKey(expandedCardRealKey)).height -
                tester.getSize(find.byKey(expandedCardSkelKey)).height)
            .abs(),
        lessThanOrEqualTo(4.0),
      );
    },
  );

  testWidgets(
    'TpSkeletonTransition fades smoothly from skeleton to loaded child',
    (tester) async {
      var loading = true;
      late StateSetter setStateFn;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setStateFn = setState;
                return TpSkeletonTransition(
                  loading: loading,
                  semanticLabel: '正在加载数据',
                  skeleton: const TpCellSkeleton(hasSubtitle: true),
                  child: const TpCell(title: '已加载数据', subtitle: '副标题'),
                );
              },
            ),
          ),
        ),
      );

      expect(find.byType(TpCellSkeleton), findsOneWidget);
      expect(find.text('已加载数据'), findsNothing);

      setStateFn(() => loading = false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('已加载数据'), findsOneWidget);
      expect(find.byType(TpCellSkeleton), findsNothing);
    },
  );
}
