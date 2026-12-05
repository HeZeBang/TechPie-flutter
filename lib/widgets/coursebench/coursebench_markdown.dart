import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/coursebench_service.dart';
import '../../theme/theme.dart';
import '../adaptive_feedback.dart';

/// Launches an external URL only when using `http` or `https`.
Future<void> launchCourseBenchExternalUrl(
  BuildContext context,
  String rawUrl,
) async {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    if (context.mounted) {
      showAdaptiveFeedback(
        context: context,
        message: '不支持打开此链接协议',
        style: AdaptiveFeedbackStyle.error,
      );
    }
    return;
  }

  try {
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && context.mounted) {
      showAdaptiveFeedback(
        context: context,
        message: '无法在浏览器中打开链接',
        style: AdaptiveFeedbackStyle.error,
      );
    }
  } catch (_) {
    if (context.mounted) {
      showAdaptiveFeedback(
        context: context,
        message: '无法在浏览器中打开链接',
        style: AdaptiveFeedbackStyle.error,
      );
    }
  }
}

Future<void> openCourseBenchWebPage(BuildContext context, String path) {
  final normalized = path.startsWith('/') ? path : '/$path';
  return launchCourseBenchExternalUrl(
    context,
    '${CourseBenchService.webBaseUrl}$normalized',
  );
}

/// Safe Markdown body matching TechPie typography and external link handling.
class CourseBenchMarkdown extends StatelessWidget {
  const CourseBenchMarkdown({
    super.key,
    required this.data,
    this.selectable = false,
  });

  final String data;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final baseTheme = Theme.of(context);
    final bodyStyle = TpTypography.itemTitle(colors).copyWith(
      fontWeight: FontWeight.w400,
      fontSize: 14,
      height: 1.55,
    );

    final styleSheet = MarkdownStyleSheet.fromTheme(baseTheme).copyWith(
      p: bodyStyle,
      listBullet: bodyStyle,
      strong: bodyStyle.copyWith(fontWeight: FontWeight.w700),
      a: bodyStyle.copyWith(
        color: colors.brandInk,
        decoration: TextDecoration.underline,
      ),
      blockquote: bodyStyle.copyWith(color: colors.textSecondary),
      blockquoteDecoration: BoxDecoration(
        color: colors.surfaceSubtle,
        borderRadius: BorderRadius.circular(TpTokens.radiusXs),
        border: Border(
          left: BorderSide(color: colors.brand, width: 3),
        ),
      ),
      code: bodyStyle.copyWith(
        fontFamily: 'monospace',
        fontSize: 13,
        backgroundColor: colors.surfaceSubtle,
      ),
      codeblockDecoration: BoxDecoration(
        color: colors.surfaceSubtle,
        borderRadius: BorderRadius.circular(TpTokens.radiusS),
      ),
    );

    return MarkdownBody(
      data: data,
      selectable: selectable,
      softLineBreak: true,
      styleSheet: styleSheet,
      onTapLink: (text, href, title) {
        if (href == null || href.isEmpty) return;
        unawaited(launchCourseBenchExternalUrl(context, href));
      },
    );
  }
}
