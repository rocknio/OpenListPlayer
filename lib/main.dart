/// 应用入口：轻初始化（prefs/db）后先上动画启动页，重初始化（MediaKit /
/// audio_service / 会话恢复）在首帧之后并行执行，完成后由 BootGate 淡入 App。
library;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'data/app_database.dart';
import 'data/settings_service.dart';
import 'providers.dart';
import 'ui/boot_splash.dart';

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

  // 重初始化与启动页动画并行；OpenP2P 激活时节点冷启动（最耗时，约 16s）同时发车，
  // 启动页在品牌动画后转入连接 stepper，连通（或失败/超时降级）后 320ms 淡入真正的 App。
  // 至少展示 500ms 品牌动画，避免快机器上一闪而过。
  final settings = settingsSvc.load();
  final tunnelGate = BootTunnelGate();
  final boot = () async {
    await WidgetsBinding.instance.endOfFrame; // 等启动页首帧画完再占主线程
    tunnelGate.start(
      container,
      active: settings.openP2p.isActive,
      supported: container.read(openP2pSupportedProvider),
    );
    await Future.wait<void>([
      _initHeavy(container),
      Future<void>.delayed(const Duration(milliseconds: 500)),
    ]);
    await tunnelGate.waitReady();
  }();

  runApp(UncontrolledProviderScope(
    container: container,
    child: BootGate(
      ready: boot,
      themePreference: settings.themePreference,
      child: const App(),
    ),
  ));
}

/// 重初始化：MediaKit → audio_service 前台服务 → 恢复上次会话（不开播）。
///
/// 必须在首帧后执行且保持此顺序：AudioService.init 会经 audioHandlerProvider 构造
/// PlaybackController（内含 mpv Player），MediaKit 须先就绪。
Future<void> _initHeavy(ProviderContainer container) async {
  MediaKit.ensureInitialized();
  debugPrint('[OLP] main: mediakit ok');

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

  // 恢复上次会话（不开播，首页显示"继续播放"）
  await container.read(playbackProvider).restoreSession().timeout(
        const Duration(seconds: 5),
        onTimeout: () => debugPrint('[OLP] main: restoreSession 超时'),
      );
  debugPrint('[OLP] main: session restored');
}
