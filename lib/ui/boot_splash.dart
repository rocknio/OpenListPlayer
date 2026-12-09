/// 启动引导：首帧即上屏的品牌动画页（BootSplash）+ 根部启动闸门（BootGate）+
/// 冷启动隧道闸门（BootTunnelGate）。
///
/// 启动页三态：重初始化期间展示品牌动画（微标呼吸 + 三柱声波）；OpenP2P 激活时
/// 节点与端到端探测与重初始化并行发车，启动页转入四步连接 stepper（M7）；
/// 连通后展示绿色确认（含延迟）停留片刻，随后 320ms 淡出露出真正的 App。
/// 重初始化失败、节点报错或等待超时都降级进入 App，由重连弹窗接着处理。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/connection/node_manager.dart';
import '../core/connection/tunnel_link.dart';
import '../core/connection/tunnel_stage.dart';
import '../core/models.dart';
import '../providers.dart';
import 'app_theme.dart';
import 'icons.dart';
import 'tunnel_stage_bar.dart';
import 'widgets.dart' show formatLatency, isReducedMotion, kTabularFigures;

/// 根部启动闸门：[ready] 完成前盖着品牌启动页，完成后淡出露出 [child]（真正的 App）。
class BootGate extends StatefulWidget {
  const BootGate({
    super.key,
    required this.ready,
    required this.themePreference,
    required this.child,
  });

  /// 重初始化完成信号；失败也视为完成（带着降级状态进 App）。
  final Future<void> ready;

  /// 与 App 共用同一主题偏好，保证淡入前后底色一致不闪。
  final AppThemePreference themePreference;

  final Widget child;

  @override
  State<BootGate> createState() => _BootGateState();
}

class _BootGateState extends State<BootGate> with SingleTickerProviderStateMixin {
  bool _appMounted = false;
  bool _splashGone = false;
  late final AnimationController _fade;
  late final Animation<double> _fadeOut;

  @override
  void initState() {
    super.initState();
    _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));
    // 控制器从 0 走到 1，透明度从 1（不透明）走到 0（完全露出 App）
    _fadeOut = Tween<double>(begin: 1, end: 0).animate(_fade);
    widget.ready.then(
      (_) => _reveal(),
      onError: (Object e, StackTrace st) {
        debugPrint('[OLP] boot: 重初始化失败（$e），降级进入 App');
        _reveal();
      },
    );
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  void _reveal() {
    if (!mounted) return;
    setState(() => _appMounted = true);
    // App 挂载发生在本帧，等这一帧画完再开始淡出，随后移除启动页
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (isReducedMotion(context)) {
        setState(() => _splashGone = true);
        return;
      }
      _fade.forward().whenComplete(() {
        if (mounted) setState(() => _splashGone = true);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      textDirection: TextDirection.ltr,
      children: [
        if (_appMounted) widget.child,
        if (!_splashGone)
          FadeTransition(
            opacity: _fadeOut,
            child: _SplashApp(themePreference: widget.themePreference),
          ),
      ],
    );
  }
}

/// 冷启动隧道闸门：在启动页阶段拉起节点与端到端探测并等待连通。
///
/// 连通后由启动页做 [connectedHold] 的绿色确认停留再进主界面；节点报错、
/// 对端下线或等待超时也放行，之后由重连弹窗接着处理（不把用户锁死在启动页）。
class BootTunnelGate {
  BootTunnelGate({
    this.timeout = const Duration(seconds: 40),
    this.connectedHold = const Duration(milliseconds: 1200),
  });

  /// 等待上限：节点冷启动实测约 16~17 秒、弱网打洞可能更久；超时先进主界面。
  final Duration timeout;

  /// 连通后的品牌确认停留时长。
  final Duration connectedHold;

  ProviderContainer? _container;

  /// 发车：拉起节点并开始端到端探测。节点冷启动最耗时，与重初始化并行；
  /// 未启用 OpenP2P 或平台不支持（iOS）时为无操作。
  void start(ProviderContainer container, {required bool active, required bool supported}) {
    if (!active || !supported) return;
    _container = container;
    unawaited(() async {
      await container.read(nodeManagerProvider.notifier).onAppResumed();
      container.read(tunnelLinkProvider.notifier).start();
    }());
  }

  /// 等待连通 / 失败信号 / 超时；仅在 [start] 实际发车后才等待。
  Future<void> waitReady() async {
    final container = _container;
    if (container == null) return;
    final done = Completer<void>();

    void check() {
      if (done.isCompleted) return;
      final t = container.read(tunnelLinkProvider);
      final n = container.read(nodeManagerProvider);
      // 连通，或确定连不上（节点报错 / 对端下线）都放行
      if (t.isOnline || n.lastError != null || n.status.peerOffline) {
        done.complete();
      }
    }

    final tSub = container.listen<TunnelLinkState>(tunnelLinkProvider, (_, _) => check());
    final nSub = container.listen<NodeState>(nodeManagerProvider, (_, _) => check());
    try {
      check(); // 订阅前可能已就绪（节点服务带着租约活过了 App 重启）
      try {
        await done.future.timeout(timeout);
      } on TimeoutException {
        debugPrint('[OLP] boot: 隧道 ${timeout.inSeconds}s 内未连通，先进主界面（交给重连弹窗）');
        // 记下这一轮：启动页已经替用户等满了这段时间，重连弹窗接手时直接给「重试 / 取消」
        container.read(bootTunnelTimeoutRoundProvider.notifier).set(
              container.read(tunnelLinkProvider).reconnectRound,
            );
      }
    } finally {
      tSub.close();
      nSub.close();
    }
    if (container.read(tunnelLinkProvider).isOnline) {
      // 连通确认停留：启动页此时展示绿色 stepper 与延迟
      await Future<void>.delayed(connectedHold);
    }
  }
}

/// 冷启动引导时序（main 的 boot future 就是对它的调用）：
/// 首帧 → MediaKit →（隧道发车 ∥ 音频服务+会话恢复+最低展示时长）→ 等隧道连通。
///
/// **顺序是硬约束**：隧道发车会经 `NodeManagerNotifier` 构造 `PlaybackController`
/// （内含 mpv `Player`），Player 先于 `MediaKit.ensureInitialized()` 创建会在真机上
/// 抛错并污染 provider，导致发车失败、启动页 1 秒就降级进主界面（v1.5.0-beta.2
/// 的教训）。顺序由 `test/boot_splash_test.dart` 的时序用例锁死。
Future<void> bootSequence({
  required Future<void> Function() onFirstFrame,
  required void Function() ensureMediaKit,
  required BootTunnelGate tunnelGate,
  required ProviderContainer container,
  required bool openP2pActive,
  required bool openP2pSupported,
  required Future<void> Function() initAudioAndSession,
  required Duration minSplash,
}) async {
  await onFirstFrame(); // 等启动页首帧画完再占主线程
  ensureMediaKit(); // 必须先于任何 Player 构造（dlopen 很快，不卡入场动画）
  tunnelGate.start(container, active: openP2pActive, supported: openP2pSupported);
  await Future.wait<void>([
    initAudioAndSession(),
    Future<void>.delayed(minSplash),
  ]);
  await tunnelGate.waitReady();
}

/// 启动页自己的最小 MaterialApp（与 App 同一套主题 Token）。
class _SplashApp extends StatelessWidget {
  const _SplashApp({required this.themePreference});

  final AppThemePreference themePreference;

  @override
  Widget build(BuildContext context) {
    final themeMode = switch (themePreference) {
      AppThemePreference.light => ThemeMode.light,
      AppThemePreference.dark => ThemeMode.dark,
      AppThemePreference.system => ThemeMode.system,
    };
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      home: const BootSplash(),
    );
  }
}

/// 品牌启动动画页（M9）：微标 420ms 淡入缩放后 2s 呼吸，字标交错入场。
/// 进度区三态：初始化=三柱声波；连接中=四步 stepper（M7）；已连通=绿色确认+延迟。
/// 禁动效时静态呈现。遵循 M 系规范：仅 Transform / Opacity，无模糊开销。
class BootSplash extends ConsumerStatefulWidget {
  const BootSplash({super.key});

  @override
  ConsumerState<BootSplash> createState() => _BootSplashState();
}

class _BootSplashState extends ConsumerState<BootSplash> with TickerProviderStateMixin {
  late final AnimationController _enter;
  late final AnimationController _breath;
  bool _reduced = false;

  /// 首帧只画品牌动画，第二帧起才订阅隧道 / 节点状态。
  ///
  /// 这两个 provider 的构建会经 `NodeManagerNotifier` 构造 `PlaybackController`（mpv
  /// `Player`），而 MediaKit 要到首帧之后才由 `bootSequence` 就绪。首帧就订阅等于在
  /// MediaKit 就绪前创建 Player：抛错后 `playbackProvider` 落进错误态且不会自愈，启动页
  /// 与随后挂载的 App 都停在错误视图（v1.5.0-beta.3 即有此问题）。首帧时隧道必然还没发车，按
  /// idle 呈现与真实状态一致；置位后的重建落在下一帧，届时首帧后的微任务
  /// `ensureMediaKit()` 已经执行。回归用例见 `test/boot_splash_test.dart`。
  bool _linkWatchable = false;

  @override
  void initState() {
    super.initState();
    _enter = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _breath = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _linkWatchable = true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = isReducedMotion(context);
    // 未开始同步过（enter 尚未起步）或禁动效开关翻转时才重新同步
    final synced = reduced == _reduced && (_enter.isAnimating || _enter.isCompleted);
    if (synced) return;
    _reduced = reduced;
    _syncAnimation();
  }

  void _syncAnimation() {
    if (_reduced) {
      _enter
        ..stop()
        ..value = 1;
      if (_breath.isAnimating) _breath.stop();
    } else {
      if (!_enter.isCompleted) _enter.forward();
      if (!_breath.isAnimating) _breath.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _enter.dispose();
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 首帧不订阅隧道 / 节点状态（见 _linkWatchable）：此时隧道尚未发车，按 idle 呈现
    final tunnel =
        _linkWatchable ? ref.watch(tunnelLinkProvider) : const TunnelLinkState();
    final node = _linkWatchable ? ref.watch(nodeManagerProvider) : const NodeState();
    final online = tunnel.isOnline;
    // idle=链路还没开始探（重初始化/直连），其余非在线相位都按连接中展示
    //（offline 之后怎么提示交给重连弹窗；启动页阶段等不到就超时放行了）
    final connecting = !online && tunnel.phase != TunnelPhase.idle;

    final bg = AppPalette.bgOf(context);
    final ink = AppPalette.inkOf(context);
    final accent = AppPalette.accentOf(context);
    final muted = AppPalette.mutedOf(context);
    final enter = CurvedAnimation(parent: _enter, curve: Curves.easeOutCubic);
    final enterScale = Tween<double>(begin: 0.88, end: 1.0).animate(enter);

    final Widget progressArea;
    if (online) {
      final latency = formatLatency(tunnel.latencyMs);
      progressArea = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const TunnelStageBar(completed: 3, success: true),
          const SizedBox(height: 10),
          Text(
            latency == null ? '内网穿透已连通' : '内网穿透已连通 · 延迟 $latency',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              // 文字用绿色文字色：success 在页面底上只有 4.41:1
              color: AppPalette.successTextOf(context),
              fontFeatures: latency == null ? null : kTabularFigures,
            ),
          ),
        ],
      );
    } else if (connecting) {
      final status = node.status;
      progressArea = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 280,
            child: TunnelStageBar(
              completed: completedStageCount(
                nodeRunning: node.running,
                signedIn: status.signedIn,
                tunnelEstablished:
                    status.listening || status.directConnected || status.relayConnected,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text('冷启动打洞约 10~25 秒', style: TextStyle(fontSize: 12, color: muted)),
        ],
      );
    } else {
      progressArea = PlayingWaveBars(playing: !_reduced, color: accent, size: 18);
    }

    return Scaffold(
      backgroundColor: bg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 微标：入场缩放 + 呼吸（1.0→1.03 正弦往返）
            AnimatedBuilder(
              animation: _breath,
              builder: (_, child) {
                final k = _reduced ? 0.0 : 0.5 - 0.5 * math.cos(2 * math.pi * _breath.value);
                return Transform.scale(scale: 1.0 + 0.03 * k, child: child);
              },
              child: FadeTransition(
                opacity: enter,
                child: ScaleTransition(scale: enterScale, child: const YunxuLogoMark(size: 84)),
              ),
            ),
            const SizedBox(height: 20),
            // 字标：入场后半段跟上（字距回正见 YunxuWordmark）
            FadeTransition(
              opacity: CurveTween(
                curve: const Interval(0.25, 1.0, curve: Curves.easeOutCubic),
              ).animate(_enter),
              child: YunxuWordmark(color: ink),
            ),
            const SizedBox(height: 26),
            // 进度区：初始化声波 → 连接 stepper → 绿色确认，淡切过渡
            FadeTransition(
              opacity: CurveTween(
                curve: const Interval(0.5, 1.0, curve: Curves.easeOutCubic),
              ).animate(_enter),
              child: AnimatedSwitcher(
                duration: _reduced ? Duration.zero : const Duration(milliseconds: 200),
                child: KeyedSubtree(
                  key: ValueKey((online, connecting)),
                  child: progressArea,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
