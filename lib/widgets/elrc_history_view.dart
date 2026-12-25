import 'package:flutter/material.dart';
import '../pages/elrc_recordings_page.dart';
import '../services/elrc_history.dart';
import '../services/service_provider.dart';
import '../theme/theme.dart';
import 'adaptive_page_navigation.dart';
import 'design_system/design_system.dart';

class ElrcContinueBanner extends StatelessWidget {
  const ElrcContinueBanner({super.key});
  @override
  Widget build(BuildContext context) {
    final services = ServiceProvider.of(context);
    final auth = services.authService;
    final campus = services.thirdPartyAuthService;
    return ListenableBuilder(
      listenable: Listenable.merge([auth, campus]),
      builder: (context, child) {
        final user = auth.session?.userId;
        if (!auth.isLoggedIn || user == null) return const SizedBox.shrink();
        final key = elrcAccount(user, campus.idsAccount?.account);
        return FutureBuilder<ElrcHistory>(
          key: ValueKey(key),
          future: ElrcHistory.open(key),
          builder: (context, snapshot) {
            final history = snapshot.data;
            if (history == null) return const SizedBox.shrink();
            return ListenableBuilder(
              listenable: history,
              builder: (context, child) {
                final w = history.interrupted;
                if (w == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: TpTokens.space3),
                  child: Dismissible(
                    key: ValueKey(w.id),
                    onDismissed: (_) => history.dismiss(),
                    child: TpCard(
                      padding: EdgeInsets.zero,
                      child: TpListRow(
                        title: '继续观看 · ${w.name}',
                        subtitle: '${w.title}  ·  停在 ${elrcTime(w.position)}',
                        icon: Icons.play_circle_outline_rounded,
                        trailing: IconButton(
                          tooltip: '关闭续播提醒',
                          onPressed: history.dismiss,
                          icon: const Icon(Icons.close_rounded, size: 18),
                        ),
                        onTap: () async {
                          await pushAdaptivePage<void>(
                            context,
                            builder: (_) => ElrcRecordingsPage(resume: w, resumeAccount: key),
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

class ElrcHistoryView extends StatelessWidget {
  const ElrcHistoryView({super.key, required this.history, required this.allowed});
  final ElrcHistory history;
  final Set<String> allowed;
  Future<void> _delete(BuildContext context, [ElrcWatch? watch]) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(watch == null ? '清空全部观看历史？' : '删除该观看记录？'),
        content: const Text('本机的进度和已看区间将一并清除，书签和学习资料会保留。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) history.remove(watch?.id);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return ListenableBuilder(
      listenable: history,
      builder: (context, child) {
        final groups = <String, List<ElrcWatch>>{};
        var total = 0;
        for (final w in history.items) {
          (groups[w.course] ??= []).add(w);
          total += w.elapsed;
        }
        final byCourse = groups.values.toList();
        return Scaffold(
          backgroundColor: colors.canvas,
          appBar: AppBar(
            title: const Text('观看历史'),
            actions: [
              IconButton(
                tooltip: '清空观看历史',
                onPressed: groups.isEmpty ? null : () => _delete(context),
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
          body: SafeArea(
            child: groups.isEmpty
                ? const Center(child: Text('还没有观看记录'))
                : Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: TpTokens.singleColumnMaxWidth),
                      child: ListView.separated(
                        padding: const EdgeInsets.all(TpTokens.space4),
                        itemCount: byCourse.length + 1,
                        separatorBuilder: (_, __) => const SizedBox(height: TpTokens.space3),
                        itemBuilder: (context, i) {
                          if (i == 0) {
                            return Text(
                              '${groups.length} 门课程   ·   实际学习 ${elrcTime(total)}',
                              style: TpTypography.itemMeta(colors),
                            );
                          }
                          final rows = byCourse[i - 1];
                          final available = allowed.contains(rows.first.course);
                          final time = rows.fold<int>(0, (t, w) => t + w.elapsed);
                          return TpCard(
                            title: rows.first.name,
                            trailing: Text(elrcTime(time)),
                            child: Column(
                              children: [
                                for (final w in rows)
                                  TpListRow(
                                    title: w.title,
                                    subtitle: _details(w, available),
                                    subtitleMaxLines: 4,
                                    icon:
                                        available ? Icons.play_circle_outline : Icons.lock_outline,
                                    onTap: available ? () => Navigator.pop(context, w) : null,
                                    trailing: IconButton(
                                      tooltip: '删除记录',
                                      onPressed: () => _delete(context, w),
                                      icon: const Icon(Icons.close, size: 18),
                                    ),
                                    showDivider: w != rows.last,
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }

  String _details(ElrcWatch w, bool available) {
    final d = DateTime.fromMillisecondsSinceEpoch(w.at);
    final stamp = '${d.year}/${d.month}/${d.day} ${d.hour}:${d.minute.toString().padLeft(2, '0')}';
    return '$stamp · ${available ? (w.completed ? "已播完" : "停在 ${elrcTime(w.position)}") : "课程已不可用"}\n'
        '学习 ${elrcTime(w.elapsed)} · 已看 ${elrcTime(w.covered)} / ${elrcTime(w.duration)}';
  }
}
