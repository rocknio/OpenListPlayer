/// 应用入口：轻初始化（prefs/db）后先上动画启动页，重初始化与 OpenP2P 隧道建立
/// 在首帧之后按 `bootSequence` 的硬约束时序并行执行，隧道连通（或降级）后由
/// BootGate 淡入 App。全新安装且未配置站点时先走初始配置向导（`ui/setup_wizard.dart`），
/// 配置好再进启动页。时序细节与顺序约束见 `ui/boot_splash.dart` 的 `bootSequence`。
library;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/setup_wizard.dart';
import 'data/app_database.dart';
import 'data/settings_service.dart';
import 'providers.dart';
import 'ui/boot_splash.dart';
import 'ui/setup_wizard.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 全 App 默认锁竖屏；仅视频播放页在全屏时临时切横屏，退出即恢复
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  debugPrint('[OLP] main: start');

  // 轻初始化（毫秒级）：让品牌动画启动页尽快顶上首帧，用户不再对着纯色背景干等
  final prefs = await SharedPreferences.getInstance();
  final settingsSvc = SettingsService(prefs);
  final db = AppDatabase();
  debugPrint('[OLP] main: prefs/db ok');

  final container = ProviderContainer(
    overrides: [
      settingsServiceProvider.overrideWithValue(settingsSvc),
      dbProvider.overrideWithValue(db),
      sharedPreferencesProvider.overrideWithValue(prefs),
    ],
  );

  // 冷启动引导：首帧 → MediaKit →（隧道发车 ∥ 音频服务+会话恢复+≥500ms 品牌动画）→ 等连通。
  // 启动页至少展示 500ms；OpenP2P 激活时在启动页内等隧道连通再进主界面。
  // 全新安装时由配置向导交接后才调用，所以发车相关配置在这里读，不能提前缓存。
  Future<void> startBoot() => bootSequence(
        onFirstFrame: () => WidgetsBinding.instance.endOfFrame,
        // MediaKit 必须先于隧道发车：发车会经 NodeManagerNotifier 构造 PlaybackController
        // （内含 mpv Player），Player 先于 MediaKit 初始化会抛错（beta.2 的降级 bug）
        ensureMediaKit: () {
          MediaKit.ensureInitialized();
          debugPrint('[OLP] main: mediakit ok');
        },
        tunnelGate: BootTunnelGate(),
        container: container,
        openP2pActive: container.read(settingsProvider).openP2p.isActive,
        openP2pSupported: container.read(openP2pSupportedProvider),
        initAudioAndSession: () => _initAudioAndSession(container),
        minSplash: const Duration(milliseconds: 500),
      );

  runApp(UncontrolledProviderScope(
    container: container,
    child: SetupGate(
      // 全新安装、还没配置任何东西：先走 step by step 配置向导，配置好再进启动页
      requireSetup: needsSetupWizard(settingsSvc.load().site),
      startBoot: startBoot,
      child: const App(),
    ),
  ));
}

/// 音频前台服务与上次会话恢复（不开播，首页显示"继续播放"）。
///
/// MediaKit 已由 `bootSequence` 在发车前就绪；AudioService.init 会经
/// audioHandlerProvider 构造 PlaybackController（内含 mpv Player）。
Future<void> _initAudioAndSession(ProviderContainer container) async {
  // audio_service 前台服务（锁屏/通知栏控制）
  debugPrint('[OLP] main: before AudioService.init');
  await AudioService.init(
    builder: () => container.read(audioHandlerProvider),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'playback',
      androidNotificationChannelName: '播放控制',
      androidNotificationChannelDescription: '云序 播放控制与进度',
      androidStopForegroundOnPause: false,
      androidShowNotificationBadge: false,
    ),
  ).timeout(const Duration(seconds: 8), onTimeout: () {
    debugPrint('[OLP] main: AudioService.init 超时（8s），继续启动（音频后台控制可能不可用）');
    return container.read(audioHandlerProvider);
  });
  debugPrint('[OLP] main: audio_service ok');

  await container.read(playbackProvider).restoreSession().timeout(
        const Duration(seconds: 5),
        onTimeout: () => debugPrint('[OLP] main: restoreSession 超时'),
      );
  debugPrint('[OLP] main: session restored');
}
