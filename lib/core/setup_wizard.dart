/// 初始配置向导的规则（纯函数）：何时需要向导、包含哪些步骤、站点步骤如何校验。
///
/// 全新安装且未配置站点时，向导先于启动页运行（界面见 `ui/setup_wizard.dart`）。
library;

import 'models.dart';

/// 是否需要先走配置向导：没有任何可用配置，即未配置站点。
bool needsSetupWizard(SiteConfig? site) => site == null;

/// 向导步骤（欢迎页不计入进度）。
enum SetupStep {
  site('连接站点', '填入 OpenList 地址，云序通过它浏览和播放网盘里的音视频。'),
  tunnel('内网穿透', '出门在外也能连回家里的网盘：App 内置 OpenP2P 节点，无需另装 App。'),
  appearance('选择外观', '挑一个顺眼的主题，之后随时能在设置里改。');

  const SetupStep(this.title, this.subtitle);

  final String title;

  /// 一句话说明，步骤页抬头与欢迎页的步骤预览共用。
  final String subtitle;
}

/// 向导的步骤序列：平台没有内嵌 OpenP2P 节点（iOS）时不含内网穿透。
List<SetupStep> setupSteps({required bool tunnelSupported}) => [
      SetupStep.site,
      if (tunnelSupported) SetupStep.tunnel,
      SetupStep.appearance,
    ];

/// 站点步骤的校验提示；null 表示可以继续。
///
/// 只要求地址必填且格式合法，不强制「测试连接」通过：服务器可能要等下一步配好内网穿透
/// 才连得上。
String? setupSiteError(String rawUrl) {
  final raw = rawUrl.trim();
  if (raw.isEmpty) return '请填写 OpenList 地址';
  if (SiteConfig.tryNormalizeUrl(raw) == null) {
    return '地址格式无效，请输入以 http:// 或 https:// 开头的完整地址';
  }
  return null;
}
