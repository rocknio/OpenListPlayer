/// Riverpod providers：设置、数据库、OpenList 客户端、播放控制器、内嵌 OpenP2P 节点与隧道链路。
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:openp2p_android/openp2p_android.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/app_info.dart';
import 'core/connection/local_ports.dart';
import 'core/connection/node_manager.dart';
import 'core/connection/openp2p_log_parser.dart';
import 'core/connection/tunnel_link.dart';
import 'core/models.dart';
import 'core/openlist_client.dart';
import 'core/openp2p_settings.dart';
import 'data/app_database.dart';
import 'data/settings_service.dart';
import 'player/audio_handler.dart';
import 'player/playback_controller.dart';

/// 在 main() 中覆盖注入
final settingsServiceProvider = Provider<SettingsService>((ref) => throw UnimplementedError());

/// 在 main() 中覆盖注入
final dbProvider = Provider<AppDatabase>((ref) => throw UnimplementedError());

class AppSettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.read(settingsServiceProvider).load();

  SettingsService get _svc => ref.read(settingsServiceProvider);

  Future<void> setSite(SiteConfig? site) async {
    final prevUrl = state.site?.baseUrl;
    await _svc.saveSite(site);
    final s = _svc.load();
    state = s;
    final nextUrl = s.site?.baseUrl;
    if (prevUrl != nextUrl) {
      await ref.read(playbackProvider).onSiteChanged();
    } else {
      ref.read(playbackProvider).onSettingsChanged();
    }
  }

  /// 初始配置向导专用：站点与内网穿透配置一起落盘，**不通知播放内核**。
  ///
  /// 向导先于启动时序运行，此时 MediaKit 尚未初始化——走 [setSite] 会触发
  /// `playbackProvider.onSiteChanged()`，提前构造 `PlaybackController`（mpv Player）而抛错。
  /// 播放内核在紧随其后的启动时序里才创建，创建时自会读到新配置。
  Future<void> applySetup({
    required SiteConfig site,
    required OpenP2pSettings openP2p,
  }) async {
    await _svc.saveSite(site);
    await _svc.saveOpenP2p(openP2p);
    state = _svc.load();
  }

  Future<void> setSortMode(SortMode mode) async {
    await _svc.saveSortMode(mode);
    state = _svc.load();
  }

  Future<void> setDefaultPlayMode(PlayMode mode) async {
    await _svc.saveDefaultPlayMode(mode);
    state = _svc.load();
    ref.read(playbackProvider).onSettingsChanged();
  }

  Future<void> setVideoBackgroundAudio(bool v) async {
    await _svc.saveVideoBackgroundAudio(v);
    state = _svc.load();
  }

  Future<void> setBufferProfile(BufferProfile p) async {
    await _svc.saveBufferProfile(p);
    state = _svc.load();
    ref.read(playbackProvider).onSettingsChanged();
  }

  Future<void> setGlobalSpeed(double s) async {
    await _svc.saveGlobalSpeed(s);
    state = _svc.load();
    await ref.read(playbackProvider).setSpeed(state.globalSpeed);
  }

  Future<void> setThemePreference(AppThemePreference pref) async {
    await _svc.saveThemePreference(pref);
    state = _svc.load();
  }

  /// 落盘 OpenP2P 配置组。节点与隧道的重启由 nodeManagerProvider / tunnelLinkProvider
  /// 里的 `ref.listen` 驱动，这里只负责持久化与状态更新。
  Future<void> setOpenP2p(OpenP2pSettings value) async {
    await _svc.saveOpenP2p(value);
    state = _svc.load();
  }
}

final settingsProvider = NotifierProvider<AppSettingsNotifier, AppSettings>(AppSettingsNotifier.new);

/// OpenP2P 只在 Android 上可用（插件无 iOS 实现）；测试里 override 为 true 以驱动接线。
final openP2pSupportedProvider = Provider<bool>((ref) => !kIsWeb && Platform.isAndroid);

/// OpenList 客户端（随站点地址或内网穿透启停变化重建）。
///
/// OpenP2P 激活（开关开且字段合法）时走本机隧道端口 `127.0.0.1:<localPort>`，
/// 所有 API 与代理直链天然经隧道；未激活时与直连行为完全一致。
final apiProvider = Provider<OpenListClient>((ref) {
  final site = ref.watch(settingsProvider.select((s) => s.site));
  final openP2p = ref.watch(settingsProvider.select((s) => s.openP2p));
  final SiteConfig effective;
  if (openP2p.isActive) {
    effective = SiteConfig(baseUrl: openP2p.tunnelBase.toString(), name: site?.name);
  } else {
    effective = site ?? const SiteConfig(baseUrl: '');
  }
  final client = OpenListClient(site: effective);
  ref.onDispose(client.close);
  return client;
});

/// 是否已配置站点
final hasSiteProvider = Provider<bool>((ref) => ref.watch(settingsProvider).site != null);

/// 「关于」页展示的版本名：读随包的 pubspec.yaml（在 pubspec 的 assets 里声明），与安装包
/// versionName 同一份来源，发版只改 pubspec。读不到时为 null，页面省略版本前缀。
///
/// `cache: false`：结果由本 provider 持有，不走 rootBundle 的全局字符串缓存——那个缓存会留住
/// 未完成的加载（组件测试的 FakeAsync 里资源加载不会返回），同文件后面的普通 test 再读同一资源
/// 就会一直挂到超时。
final appVersionProvider = FutureProvider<String?>((ref) async {
  try {
    return parsePubspecVersion(await rootBundle.loadString('pubspec.yaml', cache: false));
  } catch (e) {
    debugPrint('[OLP] appVersion: 读取随包 pubspec.yaml 失败: $e');
    return null;
  }
});

final playbackProvider = Provider<PlaybackController>((ref) {
  final c = PlaybackController(
    api: () => ref.read(apiProvider),
    db: ref.read(dbProvider),
    settings: () => ref.read(settingsProvider),
    onPersistSpeed: (s) async {
      await ref.read(settingsServiceProvider).saveGlobalSpeed(s);
      ref.invalidate(settingsProvider);
    },
  );
  ref.onDispose(c.dispose);
  return c;
});

final audioHandlerProvider = Provider<PlayerAudioHandler>((ref) {
  final h = PlayerAudioHandler(
    ref.read(playbackProvider),
    settings: () => ref.read(settingsProvider),
  );
  ref.onDispose(h.dispose);
  return h;
});

/// SharedPreferences 原始实例（settingsServiceProvider 内部也需要）
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError());

/// 内嵌 OpenP2P 节点的平台桥接（测试可 override 为假实现）
final openP2PNodeProvider = Provider<OpenP2PNode>((ref) => MethodChannelOpenP2PNode());

/// 节点日志跟踪器工厂（测试可 override 换成安静轮询）
final logTailerFactoryProvider = Provider<LogTailerFactory>((ref) => NodeManager.defaultTailer);

/// 试连一个本机端口，看有没有人在听。默认真连；测试里换成可控的假实现。
typedef PortProbe = Future<bool> Function(int port);

final localPortProbeProvider = Provider<PortProbe>((ref) => isPortListening);

/// 托管内嵌 OpenP2P 节点的 Notifier：把 [NodeManager] 的状态流接进 Riverpod，
/// 并负责设置联动（配置变化重启节点、禁用时停节点）与播放保活（后台听歌不断隧道）。
///
/// [NodeManager] 惰性创建：只在 `openP2pSupportedProvider` 为真（Android 真机或测试
/// override）且第一次真正要动节点时才构建——避免非 Android 平台 / 未 override 的
/// 组件测试读 playbackProvider、触碰 MethodChannel。
class NodeManagerNotifier extends Notifier<NodeState> {
  NodeManager? _manager;
  StreamSubscription<NodeState>? _stateSub;

  /// 正在做「探测已有隧道 / 启动自己的节点」这一趟，避免并发各起一个。
  Future<bool>? _ensuring;

  /// 播放保活句柄：isPlaying 期间后台不空闲停节点。
  final Object _playbackHold = Object();
  bool _holdingPlayback = false;

  @override
  NodeState build() {
    ref.onDispose(_teardown);
    // 配置变化：变得不可用 → 停节点；配置内容变化 → 按新配置重启
    ref.listen(settingsProvider.select((s) => s.openP2p), (prev, next) {
      final m = _manager;
      if (m == null) return;
      if (openP2pNodeConfigOf(next) == null) {
        if (m.requested) unawaited(m.stop());
        return;
      }
      final prevConfig = openP2pNodeConfigOf(prev ?? const OpenP2pSettings());
      if (prevConfig?.toMap() != openP2pNodeConfigOf(next)?.toMap()) {
        unawaited(ensureTunnel());
      }
    });
    return _manager?.state ?? const NodeState();
  }

  NodeManager? _ensureManager() {
    if (!ref.read(openP2pSupportedProvider)) return null;
    final existing = _manager;
    if (existing != null) return existing;
    final manager = NodeManager(
      node: ref.read(openP2PNodeProvider),
      tailer: ref.read(logTailerFactoryProvider),
    );
    _manager = manager;
    _stateSub = manager.states.listen((s) {
      if (ref.mounted) state = s;
    });
    // 播放状态驱动 keepAlive：正在播放（含后台听歌）就不空闲停节点
    ref.read(playbackProvider).addListener(_onPlaybackChanged);
    return manager;
  }

  void _onPlaybackChanged() {
    final manager = _manager;
    if (manager == null) return;
    final playing = ref.read(playbackProvider).isPlaying;
    if (playing && !_holdingPlayback) {
      _holdingPlayback = true;
      manager.keepAlive(_playbackHold);
    } else if (!playing && _holdingPlayback) {
      _holdingPlayback = false;
      manager.release(_playbackHold);
    }
  }

  /// 按当前设置把隧道准备好：先看本机端口上是不是已经有隧道（可能是另一个 App
  /// 用同一个 token 建的），有就直接用、不起自己的节点；没有才起。
  Future<bool> ensureTunnel() {
    final running = _ensuring;
    if (running != null) return running;
    final future = _ensureTunnel().whenComplete(() => _ensuring = null);
    _ensuring = future;
    return future;
  }

  Future<bool> _ensureTunnel() async {
    final manager = _ensureManager();
    if (manager == null) return false;
    final settings = ref.read(settingsProvider).openP2p;
    if (!settings.isActive) {
      if (manager.requested) await manager.stop();
      return false;
    }
    // 自己的节点已经在跑：不探测、也不停它（我们自己就是提供方）
    if (manager.running) return manager.ensureStarted(settings);
    // 端口在听、OpenList 也答得上：是别人建的隧道，借用
    final listening = await ref.read(localPortProbeProvider)(settings.localPort);
    if (listening) {
      final ok = await ref
          .read(apiProvider)
          .ping(timeout: const Duration(milliseconds: 1500));
      if (ok) {
        await manager.stop();
        return false;
      }
    }
    // 端口被别人占着（比如 EmbyPlayer 的节点在跑）：那条转发这轮就不建
    final busy = <int>{};
    for (final port in [
      settings.localPort,
      settings.embyLocalPort,
      settings.lunaLocalPort,
    ]) {
      if (await ref.read(localPortProbeProvider)(port)) busy.add(port);
    }
    return manager.ensureStarted(settings, skipLocalPorts: busy);
  }

  /// 启动/回到前台：重新拉起节点并开始健康巡检（后台按租约自停后会在这里重启）。
  Future<void> onAppResumed() async {
    final manager = _ensureManager();
    if (manager == null) return;
    await ensureTunnel();
    if (!ref.mounted) return;
    manager.onAppResumed();
    // 先核对节点进程还在不在（只更新状态），调用方随后才恢复隧道探测：App 在后台被冻结时
    // 节点是按租约自己退出的，这里的状态还停在后台之前，不先核对的话重连弹窗的 stepper 会拿旧的
    // 登录 / 隧道进度画错阶段。重启交给健康巡检，不在这里等（启动可能阻塞）。
    await manager.verifyRunning();
    if (!ref.mounted) return;
    unawaited(manager.checkHealth());
  }

  /// 退到后台：开始空闲计时（5 分钟无人使用/无播放时节点自停）。
  void onAppBackgrounded() {
    _manager?.onAppBackgrounded();
  }

  /// 手动停节点（设置里显式关闭等场景）。
  Future<void> stop() async {
    await _manager?.stop();
  }

  /// 节点日志事件流（隧道链路用来提前补探）；不支持的平台返回空流。
  Stream<OpenP2PLogEvent> get events =>
      _ensureManager()?.events ?? const Stream<OpenP2PLogEvent>.empty();

  void _teardown() {
    _stateSub?.cancel();
    _stateSub = null;
    try {
      ref.read(playbackProvider).removeListener(_onPlaybackChanged);
    } catch (_) {}
    _manager?.dispose();
    _manager = null;
  }
}

final nodeManagerProvider =
    NotifierProvider<NodeManagerNotifier, NodeState>(NodeManagerNotifier.new);

/// 借用别人的隧道断了之后，改由自己建。由 App 根组件装配（读一次）。
final tunnelFallbackProvider = Provider<void>((ref) {
  ref.listen(tunnelLinkProvider.select((s) => s.phase), (prev, next) {
    if (next != TunnelPhase.offline) return;
    final nodes = ref.read(nodeManagerProvider);
    if (nodes.running) return;
    unawaited(ref.read(nodeManagerProvider.notifier).ensureTunnel());
  });
});

/// 隧道端到端连通状态：以 `/ping` 探测为准，节点日志事件只作补探提示。
class TunnelLinkNotifier extends Notifier<TunnelLinkState> {
  TunnelLink? _link;
  StreamSubscription<TunnelLinkState>? _stateSub;
  StreamSubscription<OpenP2PLogEvent>? _eventsSub;

  @override
  TunnelLinkState build() {
    ref.onDispose(_teardown);
    final link = _ensureLink();
    ref.listen(settingsProvider.select((s) => s.openP2p), (prev, next) {
      _link?.reconfigure(_configFor(next));
    });
    return link.state;
  }

  TunnelLink _ensureLink() {
    final existing = _link;
    if (existing != null) return existing;
    final link = TunnelLink(
      ping: (timeout) => ref.read(apiProvider).ping(timeout: timeout),
      now: DateTime.now,
      config: _configFor(ref.read(settingsProvider).openP2p),
    );
    _link = link;
    _stateSub = link.changes.listen((s) {
      if (ref.mounted) state = s;
    });
    // 节点日志是网络变化的最早信号：信令断开 → 网络变了；端口监听/隧道建好 → 隧道有进展
    _eventsSub = ref.read(nodeManagerProvider.notifier).events.listen((event) {
      final link = _link;
      if (link == null) return;
      if (event is OpenP2PSignalingLost) {
        link.hintNetworkChanged();
      } else if (event is OpenP2PListening || event is OpenP2PTunnelConnected) {
        link.hintTunnelProgress();
      }
    });
    return link;
  }

  TunnelLinkConfig _configFor(OpenP2pSettings settings) => TunnelLinkConfig(
    tunnelBase: settings.tunnelBase,
    tunnelAvailable: settings.isActive,
  );

  /// 启动探测（App 启动/回前台调用）。
  void start() => _link?.start();

  /// 前后台切换：后台停探测省电，前台恢复。
  void setActive(bool active) => _link?.setActive(active);

  /// 手动触发立刻重探（首页「重新连接」按钮）。
  void refreshNow() => _link?.refreshNow();

  void _teardown() {
    _stateSub?.cancel();
    _stateSub = null;
    _eventsSub?.cancel();
    _eventsSub = null;
    _link?.dispose();
    _link = null;
  }
}

final tunnelLinkProvider =
    NotifierProvider<TunnelLinkNotifier, TunnelLinkState>(TunnelLinkNotifier.new);

/// 冷启动时隧道闸门「等超时才放行」的那一轮断开（`TunnelLinkState.reconnectRound`；0 = 没有）。
///
/// 启动页已经替用户等满了 40 秒，重连弹窗接手这一轮时直接以失败态打开、给出「重试 / 取消」，
/// 不再让人从头等第二遍。只对那一轮生效，用一次就清。
class BootTunnelTimeoutRound extends Notifier<int> {
  @override
  int build() => 0;

  void set(int round) => state = round;

  void clear() => state = 0;
}

final bootTunnelTimeoutRoundProvider =
    NotifierProvider<BootTunnelTimeoutRound, int>(BootTunnelTimeoutRound.new);

/// 用户重复点击当前 tab 时 +1：各 tab 页面据此滚回顶部（列表类页面的常规行为）。
class ScrollToTopTick extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final scrollToTopTickProvider = NotifierProvider<ScrollToTopTick, int>(ScrollToTopTick.new);
