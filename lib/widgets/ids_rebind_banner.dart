import 'package:flutter/material.dart';

import '../components/tp_banner.dart';
import '../theme/theme.dart';

class IdsRebindBanner extends StatelessWidget {
  const IdsRebindBanner({super.key, required this.onRebind});
  final VoidCallback onRebind;

  @override
  Widget build(BuildContext context) {
    return TpBanner(
      tone: TpBannerTone.brand,
      icon: TpIcons.lock,
      title: '更新校园登录方式',
      message: '绑定 IDS Passkey，继续使用校园服务。',
      actionLabel: '重新绑定',
      onAction: onRebind,
    );
  }
}
