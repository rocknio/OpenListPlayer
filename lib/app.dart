/// App 根组件：主题三态 + 底部 4 tab 壳 + App 生命周期驱动内嵌 OpenP2P 节点与隧道探测；
/// MaterialApp.builder 上挂着「重连」弹窗宿主（`ui/tunnel_reconnect_dialog.dart`）。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/models.dart';
import 'providers.dart';
import 'ui/app_theme.dart';
import 'ui/browser/browser_page.dart';
import 'ui/home/home_page.dart';
import 'ui/icons.dart';
import 'ui/mini_player_bar.dart';
import 'ui/playlist/playlists_page.dart';
import 'ui/settings/settings_page.dart';
import 'ui/tab_index.dart';
import 'ui/tunnel_reconnect_dialog.dart';

class App extends ConsumerStatefulWidget {
  const App({super.key});

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> with WidgetsBindingObserver {
  /// 根导航器的钥匙：重连弹窗要盖在所有页面之上，由 MaterialApp.builder 里的
  /// TunnelReconnectHost 拿它推路由（builder 的 context 在 Navigator 之上，拿不到）。
  static final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final playback = ref.read(playbackProvider);
    final handler = ref.read(audioHandlerProvider);
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        // 视频且设置"后台不放声音"→ 先串行暂停，随后统一落盘进度/会话，避免并发重复写库
        unawaited(() async {
          await handler.onAppBackgrounded();
          await playback.onAppPaused();
        }());
        // 内嵌节点：开始空闲计时（5 分钟无人使用/无播放时自停）；隧道停探测省电
        ref.read(nodeManagerProvider.notifier).onAppBackgrounded();
        ref.read(tunnelLinkProvider.notifier).setActive(false);
        break;
      case AppLifecycleState.resumed:
        // 回前台：节点重启（后台按租约自停过）+ 健康巡检；等 onAppResumed 返回（其间已核对
        // 节点进程在不在）再恢复隧道探测——顺序反了，重连弹窗的 stepper 会按旧进度画错阶段
        unawaited(() async {
          await ref.read(nodeManagerProvider.notifier).onAppResumed();
          ref.read(tunnelLinkProvider.notifier).setActive(true);
        }());
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    // 借来的隧道断了：改由自己建（这条监听由根组件装配一次）
    ref.watch(tunnelFallbackProvider);
    final themePref = ref.watch(settingsProvider.select((s) => s.themePreference));
    final themeMode = switch (themePref) {
      AppThemePreference.light => ThemeMode.light,
      AppThemePreference.dark => ThemeMode.dark,
      AppThemePreference.system => ThemeMode.system,
    };
    return MaterialApp(
      title: '云序',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      navigatorKey: _navigatorKey,
      // 重连弹窗挂在 Navigator 外层，用模态路由盖住所有页面（含底栏与返回键）
      builder: (context, child) => TunnelReconnectHost(
        navigatorKey: _navigatorKey,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const AppShell(),
    );
  }
}

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const _pages = [HomePage(), BrowserPage(), PlaylistsPage(), SettingsPage()];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 启动即按设置拉起内嵌节点（未启用则为无操作），并开始隧道端到端探测
      unawaited(() async {
        await ref.read(nodeManagerProvider.notifier).onAppResumed();
        ref.read(tunnelLinkProvider.notifier).start();
      }());
    });
  }

  @override
  Widget build(BuildContext context) {
    final tabIndex = ref.watch(tabIndexProvider);
    return Scaffold(
      body: IndexedStack(index: tabIndex, children: _pages),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const MiniPlayerBar(),
          NavigationBar(
            selectedIndex: tabIndex,
            onDestinationSelected: (i) => ref.read(tabIndexProvider.notifier).set(i),
            destinations: const [
              NavigationDestination(
                icon: Icon(AppIcons.home),
                selectedIcon: Icon(AppIcons.homeSelected),
                label: '首页',
              ),
              NavigationDestination(
                icon: Icon(AppIcons.folder),
                selectedIcon: Icon(AppIcons.folderSelected),
                label: '文件',
              ),
              NavigationDestination(
                icon: Icon(AppIcons.playlist),
                selectedIcon: Icon(AppIcons.playlistSelected),
                label: '播单',
              ),
              NavigationDestination(
                icon: Icon(AppIcons.settings),
                selectedIcon: Icon(AppIcons.settingsSelected),
                label: '设置',
              ),
            ],
          ),
        ],
      ),
    );
  }
}
