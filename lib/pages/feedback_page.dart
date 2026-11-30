import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../services/feedback_service.dart';
import '../services/service_provider.dart';
import '../services/usage_telemetry.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_alert_dialog.dart';
import '../widgets/adaptive_button.dart';
import '../widgets/adaptive_checkbox.dart';
import '../widgets/adaptive_feedback.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_progress_indicator.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/design_system/design_system.dart';
import '../widgets/ios/ios_native_navigation_bar.dart';
import '../widgets/uni_auth_login.dart';
import 'debug_log_page.dart';

class FeedbackPage extends StatefulWidget {
  const FeedbackPage({super.key, required this.service, this.telemetry});
  final UsageTelemetry? telemetry;
  final FeedbackService service;

  @override
  State<FeedbackPage> createState() => _FeedbackPageState();
}

class _FeedbackPageState extends State<FeedbackPage> {
  static const _groupNumber = '1130168501';
  final _message = TextEditingController();
  final _contact = TextEditingController();
  final _images = <FeedbackImage>[];
  UsageVisit? _visit;

  @override
  void initState() {
    super.initState();
    widget.telemetry?.featureOpened('feedback');
    _visit = widget.telemetry?.beginFeedback();
  }

  bool _picking = false;
  bool _includeUsername = false;
  bool _includeEmail = false;
  bool _includeDiagnostics = false;
  bool _busy = false;
  bool _sent = false;
  String? _error;

  Future<void> _copyGroupNumber() async {
    try {
      await Clipboard.setData(const ClipboardData(text: _groupNumber));
      if (!mounted) return;
      showAdaptiveFeedback(
        context: context,
        message: '群号已复制（$_groupNumber）',
        style: AdaptiveFeedbackStyle.success,
      );
    } on PlatformException {
      if (!mounted) return;
      showAdaptiveFeedback(
        context: context,
        message: '复制失败，请手动输入 $_groupNumber',
        style: AdaptiveFeedbackStyle.error,
      );
    }
  }

  @override
  void dispose() {
    _message.dispose();
    _contact.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _picking || _sent) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    _visit?.feedbackAttempt();
    String? errorMessage;
    var timedOut = false;
    final sp = context.dependOnInheritedWidgetOfExactType<ServiceProvider>();
    final diagnosticsTail = _includeDiagnostics && sp != null
        ? sp.debugLogger.formatTailForFeedback()
        : '';
    try {
      await widget.service.submit(
        _message.text,
        includeUsername: _includeUsername,
        includeEmail: _includeEmail,
        contact: _contact.text,
        diagnostics: diagnosticsTail,
        images: _images,
        onImageChanged: _refreshImages,
      );
    } catch (error) {
      timedOut = error is TimeoutException;
      errorMessage = timedOut
          ? '未能确认送达，内容已保留，请稍后再试'
          : error is Exception && error.toString().startsWith('Exception: ')
              ? error.toString().substring(11)
              : '反馈未发送成功，内容已保留';
    }
    if (!timedOut) _visit?.feedbackResult(errorMessage == null);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = errorMessage;
      _sent = errorMessage == null;
    });
    if (ModalRoute.of(context)?.isCurrent != true) return;

    final invitation = _sent
        ? '欢迎加入 TechPie 用户群，了解最新进展、继续反馈问题或提出功能建议。'
        : '反馈内容已保留。你可以返回重试，也可以加入 TechPie 用户群直接反馈。';
    final copy = await showAdaptiveAlertDialog<bool>(
      context: context,
      title: _sent
          ? '反馈已提交'
          : timedOut
              ? '未能确认送达'
              : '提交失败',
      message: '$invitation\n\nQQ群号：$_groupNumber',
      actions: const [
        AdaptiveAlertAction(label: '关闭'),
        AdaptiveAlertAction(label: '复制群号', value: true, isDefault: true),
      ],
    );
    if (copy != true) return;
    try {
      await Clipboard.setData(const ClipboardData(text: _groupNumber));
      showAdaptiveFeedback(message: '群号已复制', style: AdaptiveFeedbackStyle.success);
    } on PlatformException {
      showAdaptiveFeedback(
        message: '复制失败，请手动输入 $_groupNumber',
        style: AdaptiveFeedbackStyle.error,
      );
    }
  }

  Future<void> _pickImages() async {
    if (_picking || _busy || _images.length >= 9) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final files = await ImagePicker().pickMultiImage(
        maxWidth: 1920,
        maxHeight: 1920,
        imageQuality: 85,
        requestFullMetadata: false,
      );
      if (files.length > 9 - _images.length) throw Exception('最多添加 9 张图片');
      final selected = <FeedbackImage>[];
      for (final file in files) {
        if (await file.length() > FeedbackService.imageLimit) {
          throw Exception('每张图片请勿超过 4 MB');
        }
        final bytes = await file.readAsBytes();
        try {
          final decoded = await decodeImageFromList(bytes);
          decoded.dispose();
        } catch (_) {
          throw Exception('图片无法读取，请换一张图片');
        }
        selected.add(FeedbackImage(bytes));
      }
      if (mounted) setState(() => _images.addAll(selected));
    } catch (error) {
      if (mounted) {
        setState(
          () => _error =
              error is Exception && error.toString().startsWith('Exception: ')
                  ? error.toString().substring(11)
                  : '未能添加图片，请重试',
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _refreshImages() {
    if (mounted) setState(() {});
  }

  Future<void> _retryImage(FeedbackImage image) async {
    if (_busy || _picking) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.uploadImage(image, onChanged: _refreshImages);
    } catch (_) {
      if (mounted) setState(() => _error = '图片上传失败，可重试或移除');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final sp = context.dependOnInheritedWidgetOfExactType<ServiceProvider>();
    final loggedIn = sp?.authService.isLoggedIn ?? true;
    final logCount = sp?.debugLogger.entries.length ?? 0;
    final topInset = AdaptiveNavigationScaffold.contentTopInsetOf(
      context,
      extra: TpTokens.space4,
    );

    return Scaffold(
      backgroundColor: colors.canvas,
      extendBodyBehindAppBar:
          AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: AdaptiveNavigationScaffold.adaptiveBar(
        ios: () => IosNativeNavigationBar(
          title: '问题反馈 / 功能建议',
          leadingItems: const [
            IosNativeNavigationBarItem(
              id: 'back',
              title: '我的',
              sfSymbol: 'chevron.left',
              accessibilityLabel: '返回我的',
              placementGroup: 'leading-main',
            ),
          ],
          onItemPressed: (_) => unawaited(maybePopAdaptivePage<void>(context)),
        ),
        material: () => const BlurredAppBar(title: Text('问题反馈 / 功能建议')),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          TpTokens.pageHorizontalPadding,
          topInset,
          TpTokens.pageHorizontalPadding,
          AppShellMetrics.bottomContentPaddingOf(context) + TpTokens.space4,
        ),
        children: [
          TpPageBody(
            child: _sent
                ? TpCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: TpTokens.space5,
                      vertical: TpTokens.space6,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          TpIcons.checkCircle,
                          size: 56,
                          color: colors.successGreen,
                        ),
                        const SizedBox(height: TpTokens.space4),
                        Text(
                          '反馈已发送',
                          style: TpTypography.cardTitle(colors)
                              .copyWith(fontSize: 17),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: TpTokens.space2),
                        Text(
                          '感谢你的反馈，我们会尽快查看并跟进。',
                          style: TpTypography.itemMeta(colors),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: TpTokens.space5),
                        AdaptiveButton(
                          label: '返回',
                          icon: TpIcons.chevronLeft,
                          sfSymbol: 'chevron.left',
                          role: AdaptiveButtonRole.standard,
                          width: 160,
                          height: 44,
                          onPressed: () =>
                              unawaited(maybePopAdaptivePage<void>(context)),
                        ),
                      ],
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!loggedIn) ...[
                        TpCard(
                          leadingIcon: TpIcons.info,
                          title: '未登录状态反馈指引',
                          padding: const EdgeInsets.fromLTRB(
                            TpTokens.cardPaddingHorizontal,
                            TpTokens.space1,
                            TpTokens.cardPaddingHorizontal,
                            TpTokens.space4,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                '在线提交表单需先登录 TechPie。如遇无法登录或网络异常，可直接复制交流群号反馈，或导出脱敏诊断日志协助排查。',
                                style: TpTypography.itemMeta(colors),
                              ),
                              const SizedBox(height: TpTokens.space3),
                              AdaptiveButton(
                                label: '登录 TechPie 后在线提交',
                                icon: TpIcons.login,
                                sfSymbol: 'person.crop.circle.badge.plus',
                                role: AdaptiveButtonRole.prominent,
                                height: 42,
                                onPressed: () => unawaited(() async {
                                  await startUniAuthLogin(context);
                                  if (mounted) setState(() {});
                                }()),
                              ),
                              const SizedBox(height: TpTokens.space2),
                              AdaptiveButton(
                                key: const ValueKey('feedback.copy-qq-group'),
                                label: '复制交流群号（$_groupNumber）',
                                icon: TpIcons.copy,
                                sfSymbol: 'doc.on.doc',
                                height: 42,
                                onPressed: () => unawaited(_copyGroupNumber()),
                              ),
                              if (sp != null) ...[
                                const SizedBox(height: TpTokens.space2),
                                AdaptiveButton(
                                  key: const ValueKey('feedback.open-diagnostics'),
                                  label: '查看 / 导出诊断日志',
                                  icon: TpIcons.document,
                                  sfSymbol: 'doc.text',
                                  role: AdaptiveButtonRole.plain,
                                  height: 40,
                                  onPressed: () => unawaited(
                                    pushAdaptivePage<void>(
                                      context,
                                      builder: (_) => const DebugLogPage(),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: TpTokens.sectionGap),
                      ],
                      TpCard(
                        leadingIcon: TpIcons.feedback,
                        title: '反馈内容',
                        padding: const EdgeInsets.fromLTRB(
                          TpTokens.cardPaddingHorizontal,
                          TpTokens.space1,
                          TpTokens.cardPaddingHorizontal,
                          TpTokens.space4,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              controller: _message,
                              enabled: !_busy,
                              minLines: 6,
                              maxLines: 12,
                              maxLength: 2000,
                              decoration: const InputDecoration(
                                hintText: '描述问题或建议',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: TpTokens.space3),
                            if (_images.isNotEmpty) ...[
                              Wrap(
                                spacing: TpTokens.space2,
                                runSpacing: TpTokens.space2,
                                children: [
                                  for (var i = 0; i < _images.length; i++)
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(
                                        TpTokens.radiusS,
                                      ),
                                      child: Stack(
                                        children: [
                                          Image.memory(
                                            _images[i].bytes,
                                            width: 88,
                                            height: 88,
                                            fit: BoxFit.cover,
                                          ),
                                          if (_images[i].uploading)
                                            const Positioned.fill(
                                              child: Center(
                                                child:
                                                    AdaptiveActivityIndicator(),
                                              ),
                                            ),
                                          if (_images[i].failed)
                                            Positioned(
                                              bottom: 0,
                                              left: 0,
                                              right: 0,
                                              child: Material(
                                                color: colors.dangerRed
                                                    .withValues(alpha: 0.90),
                                                child: InkWell(
                                                  onTap: _busy
                                                      ? null
                                                      : () => unawaited(
                                                            _retryImage(
                                                              _images[i],
                                                            ),
                                                          ),
                                                  child: const Padding(
                                                    padding:
                                                        EdgeInsets.symmetric(
                                                      vertical: 4,
                                                    ),
                                                    child: Text(
                                                      '重试',
                                                      textAlign:
                                                          TextAlign.center,
                                                      style: TextStyle(
                                                        color: Colors.white,
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            )
                                          else if (_images[i].uploaded)
                                            Positioned(
                                              bottom: 4,
                                              left: 4,
                                              child: Icon(
                                                TpIcons.checkCircle,
                                                color: colors.successGreen,
                                              ),
                                            ),
                                          Positioned(
                                            top: 4,
                                            right: 4,
                                            child: Material(
                                              color: Colors.black
                                                  .withValues(alpha: 0.58),
                                              shape: const CircleBorder(),
                                              clipBehavior: Clip.antiAlias,
                                              child: IconButton(
                                                tooltip: '移除第 ${i + 1} 张图片',
                                                constraints:
                                                    const BoxConstraints.tightFor(
                                                  width: 24,
                                                  height: 24,
                                                ),
                                                padding: EdgeInsets.zero,
                                                icon: const Icon(
                                                  TpIcons.close,
                                                  size: TpTokens.iconXs,
                                                  color: Colors.white,
                                                ),
                                                onPressed: _busy || _picking
                                                    ? null
                                                    : () => setState(
                                                          () => _images
                                                              .removeAt(i),
                                                        ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: TpTokens.space3),
                            ],
                            AdaptiveButton(
                              label: '添加图片（${_images.length}/9）',
                              icon: TpIcons.imagePlus,
                              sfSymbol: 'photo.badge.plus',
                              loading: _picking,
                              height: 44,
                              onPressed:
                                  _busy || _picking || _images.length >= 9
                                      ? null
                                      : () => unawaited(_pickImages()),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: TpTokens.sectionGap),
                      TpCard(
                        title: '附带信息',
                        padding: const EdgeInsets.fromLTRB(
                          TpTokens.cardPaddingHorizontal,
                          0,
                          TpTokens.cardPaddingHorizontal,
                          TpTokens.space4,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            AdaptiveCheckboxRow(
                              title: '发送用户名',
                              value: _includeUsername,
                              showDivider: true,
                              onChanged: _busy
                                  ? null
                                  : (value) =>
                                      setState(() => _includeUsername = value!),
                            ),
                            AdaptiveCheckboxRow(
                              title: '发送邮箱',
                              value: _includeEmail,
                              showDivider: sp != null,
                              onChanged: _busy
                                  ? null
                                  : (value) =>
                                      setState(() => _includeEmail = value!),
                            ),
                            if (sp != null)
                              AdaptiveCheckboxRow(
                                key: const ValueKey('feedback.include-diagnostics'),
                                title: logCount > 0
                                    ? '附带最近诊断日志（$logCount 条，不含密码与个人隐私）'
                                    : '附带最近诊断日志（当前无记录）',
                                value: _includeDiagnostics && logCount > 0,
                                onChanged: _busy || logCount == 0
                                    ? null
                                    : (value) => setState(
                                          () => _includeDiagnostics = value!,
                                        ),
                              ),
                            const SizedBox(height: TpTokens.space2),
                            TextField(
                              controller: _contact,
                              enabled: !_busy,
                              maxLength: 200,
                              textInputAction: TextInputAction.done,
                              decoration: const InputDecoration(
                                labelText: '补充联系方式（选填）',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            Text(
                              '自动附带 App 版本和平台。',
                              style: TpTypography.itemMeta(colors),
                            ),
                          ],
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: TpTokens.sectionGap),
                        TpCard(
                          color: colors.opaqueDangerContainer,
                          borderColor: colors.dangerRed.withValues(alpha: 0.30),
                          padding: const EdgeInsets.all(TpTokens.space3),
                          child: Text(
                            _error!,
                            style: TpTypography.itemMeta(colors).copyWith(
                              color: colors.dangerRed,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: TpTokens.space4),
                      AdaptiveButton(
                        label: loggedIn ? '提交反馈' : '请先登录后提交',
                        icon: TpIcons.send,
                        sfSymbol: 'paperplane',
                        role: AdaptiveButtonRole.prominent,
                        loading: _busy,
                        height: 46,
                        onPressed: !loggedIn || _busy || _picking
                            ? null
                            : () => unawaited(_submit()),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
