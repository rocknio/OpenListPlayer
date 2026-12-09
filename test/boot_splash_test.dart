/// 启动引导测试：BootGate 闸门时序（就绪/失败降级/快机器）、BootSplash 三态视觉
/// （初始化声波 / 连接 stepper / 绿色确认）与 BootTunnelGate 等待闸门
/// （连通 / 节点报错 / 超时 / 未启用不发车），以及首帧时序回归
/// （首帧不订阅隧道 / 节点状态，MediaKit 就绪前不构造 mpv Player）。
library;

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openlistplayer/core/connection/node_manager.dart';
import 'package:openlistplayer/core/connection/tunnel_link.dart';
import 'package:openlistplayer/core/models.dart';
import 'package:openlistplayer/data/app_database.dart';
import 'package:openlistplayer/data/settings_service.dart';
import 'package:openlistplayer/player/playback_controller.dart';
import 'package:openlistplayer/providers.dart';
import 'package:openlistplayer/ui/boot_splash.dart';
import 'package:openlistplayer/ui/icons.dart';
import 'package:openlistplayer/ui/tunnel_stage_bar.dart';
import 'package:openp2p_android/openp2p_android.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'playback_controller_test.dart' show FakePlayerBackend;

/// 固定状态的假隧道（可推进状态驱动「连通」用例）。
class _FakeTunnelNotifier extends TunnelLinkNotifier {
  _FakeTunnelNotifier(this.initial);

  final TunnelLinkState initial;
  int startCalls = 0;

  @override
  TunnelLinkState build() => initial;

  @override
  void start() => startCalls++;

  void emit(TunnelLinkState s) => state = s;
}

/// 固定状态的假节点（记录发车调用，可选回调记入事件流）。
class _FakeNodeManagerNotifier extends NodeManagerNotifier {
  _FakeNodeManagerNotifier(this.initial, {this.onResumed});

  final NodeState initial;
  final void Function()? onResumed;
  int resumedCalls = 0;

  @override
  NodeState build() => initial;

  @override
  Future<void> onAppResumed() async {
    resumedCalls++;
    onResumed?.call();
  }
}

const _idleTunnel = TunnelLinkState();
const _idleNode = NodeState();

Widget _splashScope({required _FakeTunnelNotifier tunnel, required _FakeNodeManagerNotifier node}) =>
    ProviderScope(
      overrides: [
        tunnelLinkProvider.overrideWith(() => tunnel),
        nodeManagerProvider.overrideWith(() => node),
      ],
      child: const BootSplash(),
    );

Widget _fakeApp() => MaterialApp(
      debugShowCheckedModeBanner: false,
      home: const Scaffold(body: Center(child: Text('fake-app'))),
    );

/// 替身首页：挂载后像 HomePage 一样读播放 / 隧道 / 节点 provider（App 自己就是 MaterialApp）。
class _FakeHome extends ConsumerWidget {
  const _FakeHome();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(playbackProvider);
    ref.watch(tunnelLinkProvider);
    ref.watch(nodeManagerProvider);
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(body: Center(child: Text('fake-app'))),
    );
  }
}

/// 安静的假节点：首帧回归只验证接线，不需要也不应该真的启动节点。
class _QuietNode implements OpenP2PNode {
  @override
  Future<OpenP2PNodeHandle> start(OpenP2PNodeConfig config) async =>
      OpenP2PNodeHandle(baseDir: '/x', logFilePath: '/nonexistent/openp2p.log');

  @override
  Future<void> stop() async {}

  @override
  Future<bool> isRunning() async => false;

  @override
  Future<bool> renewLease(Duration? lease) async => false;

  @override
  Future<String> suggestNodeName({String seed = ''}) async => 'Model-ABCD';
}

/// 首帧回归夹具：真实隧道 / 节点 provider 接线，播放内核受「MediaKit 就绪」开关控制。
///
/// 真机上 Player 先于 MediaKit 构造会抛错（这里用同一个异常文本模拟）；
/// `playbackProvider` 落进错误态后不自愈，所以首帧只要碰了它，启动页与随后的 App
/// 都会是 ErrorWidget。
class _FirstFrameHarness {
  _FirstFrameHarness._(this.db, this.playback);

  final AppDatabase db;
  final PlaybackController playback;
  bool mediaKitReady = false;

  /// 在 MediaKit 就绪前被要求构造播放内核的次数（必须为 0）。
  int builtBeforeMediaKit = 0;

  static Future<_FirstFrameHarness> create() async {
    SharedPreferences.setMockInitialValues({'site.url': 'http://localhost:5244'});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    final playback = PlaybackController(
      api: () => throw UnimplementedError(),
      db: db,
      settings: () => SettingsService(prefs).load(),
      backend: FakePlayerBackend(),
    );
    return _FirstFrameHarness._(db, playback);
  }

  Future<void> dispose() async {
    playback.dispose();
    await db.close();
  }
}

Future<void> _pumpGate(WidgetTester tester, Future<void> ready) => tester.pumpWidget(
      ProviderScope(
        overrides: [
          tunnelLinkProvider.overrideWith(() => _FakeTunnelNotifier(_idleTunnel)),
          nodeManagerProvider.overrideWith(() => _FakeNodeManagerNotifier(_idleNode)),
        ],
        child: BootGate(
          ready: ready,
          themePreference: AppThemePreference.light,
          child: _fakeApp(),
        ),
      ),
    );

Future<void> _pumpSplash(WidgetTester tester, _FakeTunnelNotifier tunnel) async {
  await tester.pumpWidget(
    MaterialApp(home: _splashScope(tunnel: tunnel, node: _FakeNodeManagerNotifier(_idleNode))),
  );
  await tester.pump(); // 首帧只画品牌动画，第二帧起才订阅隧道 / 节点状态
  // 初始化声波 → 目标状态的 200ms 淡切走完并移除旧子树
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pump();
}

void main() {
  testWidgets('启动页初始化态：品牌元素 + 三柱声波，不出现连接标签', (tester) async {
    final tunnel = _FakeTunnelNotifier(_idleTunnel);
    await _pumpSplash(tester, tunnel);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(YunxuLogoMark), findsOneWidget);
    expect(find.text('云序'), findsOneWidget);
    expect(find.byType(PlayingWaveBars), findsOneWidget);
    expect(find.byType(TunnelStageBar), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('启动页连接中：展示四步 stepper 与时长说明', (tester) async {
    final tunnel = _FakeTunnelNotifier(
      const TunnelLinkState(phase: TunnelPhase.connecting, detail: '正在建立内网穿透…'),
    );
    await _pumpSplash(tester, tunnel);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(TunnelStageBar), findsOneWidget);
    expect(find.text('启动节点'), findsOneWidget);
    expect(find.text('节点登录'), findsOneWidget);
    expect(find.text('建立隧道'), findsOneWidget);
    expect(find.text('验证连通'), findsOneWidget);
    expect(find.text('冷启动打洞约 10~25 秒'), findsOneWidget);
    expect(find.byType(PlayingWaveBars), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('启动页已连通：stepper 转绿并显示延迟', (tester) async {
    final tunnel = _FakeTunnelNotifier(
      const TunnelLinkState(phase: TunnelPhase.online, latencyMs: 12),
    );
    await _pumpSplash(tester, tunnel);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(TunnelStageBar), findsOneWidget);
    expect(find.text('内网穿透已连通 · 延迟 12ms'), findsOneWidget);
    expect(find.text('冷启动打洞约 10~25 秒'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('BootGate：ready 前只有启动页；完成后淡出露出 App 并移除启动页', (tester) async {
    final ready = Completer<void>();
    await _pumpGate(tester, ready.future);
    await tester.pump();
    expect(find.byType(BootSplash), findsOneWidget);
    expect(find.text('fake-app'), findsNothing);

    ready.complete();
    await tester.pump(); // App 挂载（启动页仍盖在上面）
    expect(find.text('fake-app'), findsOneWidget);
    expect(find.byType(BootSplash), findsOneWidget);
    // postFrame 启动 320ms 淡出
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(); // whenComplete 移除启动页
    expect(find.byType(BootSplash), findsNothing);
    expect(find.text('fake-app'), findsOneWidget);
  });

  testWidgets('BootGate：重初始化失败也降级进入 App，不卡在启动页', (tester) async {
    final ready = Completer<void>();
    await _pumpGate(tester, ready.future);
    await tester.pump();
    expect(find.byType(BootSplash), findsOneWidget);

    ready.completeError(StateError('init boom'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(BootSplash), findsNothing);
    expect(find.text('fake-app'), findsOneWidget);
  });

  testWidgets('BootGate：挂载时已就绪（快机器）也先展示一帧启动页再淡入', (tester) async {
    await _pumpGate(tester, Future<void>.value());
    await tester.pump();
    expect(find.byType(BootSplash), findsOneWidget);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('fake-app'), findsOneWidget);
  });

  testWidgets('BootGate 首帧不订阅隧道 / 节点状态：MediaKit 就绪前不构造 mpv Player（锁 beta.3 冷启动首帧缺陷）',
      (tester) async {
    final h = await _FirstFrameHarness.create();
    addTearDown(h.dispose);
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        settingsServiceProvider.overrideWithValue(SettingsService(prefs)),
        dbProvider.overrideWithValue(h.db),
        openP2pSupportedProvider.overrideWithValue(true),
        openP2PNodeProvider.overrideWithValue(_QuietNode()),
        playbackProvider.overrideWith((_) {
          if (!h.mediaKitReady) {
            h.builtBeforeMediaKit++;
            throw Exception(
              'MediaKit.ensureInitialized must be called before using any API from package:media_kit.',
            );
          }
          return h.playback;
        }),
      ],
    );
    addTearDown(container.dispose);

    // 真实启动时序：首帧 → MediaKit 就绪 → …（OpenP2P 未启用，隧道不发车）
    final boot = bootSequence(
      onFirstFrame: () => WidgetsBinding.instance.endOfFrame,
      ensureMediaKit: () => h.mediaKitReady = true,
      tunnelGate: BootTunnelGate(
        timeout: const Duration(seconds: 1),
        connectedHold: Duration.zero,
      ),
      container: container,
      openP2pActive: false,
      openP2pSupported: true,
      initAudioAndSession: () async {},
      minSplash: const Duration(milliseconds: 10),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: BootGate(
          ready: boot,
          themePreference: AppThemePreference.light,
          child: const _FakeHome(),
        ),
      ),
    );
    // 首帧：只画品牌动画，没碰播放内核，也没有构建错误
    expect(find.byType(BootSplash), findsOneWidget);
    expect(find.byType(YunxuLogoMark), findsOneWidget);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(h.builtBeforeMediaKit, 0);
    expect(tester.takeException(), isNull);

    // 第二帧：MediaKit 已就绪，这时才订阅隧道 / 节点状态
    await tester.pump();
    expect(h.mediaKitReady, isTrue);
    expect(h.builtBeforeMediaKit, 0);
    expect(find.byType(ErrorWidget), findsNothing);

    // 启动走完：App 挂载后读同一批 provider 也是健康的
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('fake-app'), findsOneWidget);
    expect(find.byType(BootSplash), findsNothing);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  test('BootTunnelGate：发车拉起节点与探测；连通后放行并做确认停留', () async {
    final tunnel = _FakeTunnelNotifier(_idleTunnel);
    final node = _FakeNodeManagerNotifier(_idleNode);
    final container = ProviderContainer(
      overrides: [
        tunnelLinkProvider.overrideWith(() => tunnel),
        nodeManagerProvider.overrideWith(() => node),
      ],
    );
    addTearDown(container.dispose);

    final gate = BootTunnelGate(timeout: const Duration(seconds: 2), connectedHold: Duration.zero);
    gate.start(container, active: true, supported: true);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(node.resumedCalls, 1);
    expect(tunnel.startCalls, 1);

    // 模拟探测连通
    tunnel.emit(const TunnelLinkState(phase: TunnelPhase.online, latencyMs: 12));
    await gate.waitReady();
    expect(container.read(tunnelLinkProvider).isOnline, isTrue);
  });

  test('BootTunnelGate：节点报错立即放行，不等到超时', () async {
    final tunnel = _FakeTunnelNotifier(
      const TunnelLinkState(phase: TunnelPhase.offline, detail: '内网穿透隧道还没通，正在自动重试'),
    );
    final node = _FakeNodeManagerNotifier(
      const NodeState(running: false, lastError: 'App 不在前台，节点没能启动'),
    );
    final container = ProviderContainer(
      overrides: [
        tunnelLinkProvider.overrideWith(() => tunnel),
        nodeManagerProvider.overrideWith(() => node),
      ],
    );
    addTearDown(container.dispose);

    final gate = BootTunnelGate(
      timeout: const Duration(seconds: 30),
      connectedHold: Duration.zero,
    );
    gate.start(container, active: true, supported: true);
    final sw = Stopwatch()..start();
    await gate.waitReady();
    expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
    expect(container.read(tunnelLinkProvider).isOnline, isFalse);
  });

  test('BootTunnelGate：迟迟不通则按超时放行，并记下这一轮交给重连弹窗直接失败态', () async {
    final tunnel = _FakeTunnelNotifier(
      const TunnelLinkState(
        phase: TunnelPhase.offline,
        detail: '内网穿透隧道还没通，正在自动重试',
        reconnectRound: 4,
      ),
    );
    final node = _FakeNodeManagerNotifier(const NodeState(running: true));
    final container = ProviderContainer(
      overrides: [
        tunnelLinkProvider.overrideWith(() => tunnel),
        nodeManagerProvider.overrideWith(() => node),
      ],
    );
    addTearDown(container.dispose);

    final gate = BootTunnelGate(timeout: const Duration(milliseconds: 80), connectedHold: Duration.zero);
    gate.start(container, active: true, supported: true);
    await gate.waitReady(); // 80ms 超时后返回
    expect(container.read(tunnelLinkProvider).isOnline, isFalse);
    // 启动页已经替用户等满了：记下这一轮，重连弹窗接手时直接给「重试 / 取消」
    expect(container.read(bootTunnelTimeoutRoundProvider), 4);
  });

  test('BootTunnelGate：未启用 OpenP2P 不发车不等待', () async {
    final tunnel = _FakeTunnelNotifier(_idleTunnel);
    final node = _FakeNodeManagerNotifier(_idleNode);
    final container = ProviderContainer(
      overrides: [
        tunnelLinkProvider.overrideWith(() => tunnel),
        nodeManagerProvider.overrideWith(() => node),
      ],
    );
    addTearDown(container.dispose);

    final gate = BootTunnelGate(timeout: const Duration(seconds: 30), connectedHold: Duration.zero);
    gate.start(container, active: false, supported: true);
    await gate.waitReady();
    expect(node.resumedCalls, 0);
    expect(tunnel.startCalls, 0);

    // 平台不支持（iOS 直连）同样不发车
    gate.start(container, active: true, supported: false);
    await gate.waitReady();
    expect(node.resumedCalls, 0);
  });

  test('bootSequence：MediaKit 严格先于隧道发车（锁 beta.2 顺序回归），随后并行初始化并等连通', () async {
    final events = <String>[];
    final tunnel = _FakeTunnelNotifier(_idleTunnel);
    final node = _FakeNodeManagerNotifier(_idleNode, onResumed: () => events.add('dispatch'));
    final container = ProviderContainer(
      overrides: [
        tunnelLinkProvider.overrideWith(() => tunnel),
        nodeManagerProvider.overrideWith(() => node),
      ],
    );
    addTearDown(container.dispose);

    await bootSequence(
      onFirstFrame: () async => events.add('firstFrame'),
      ensureMediaKit: () => events.add('mediaKit'),
      tunnelGate: BootTunnelGate(
        timeout: const Duration(milliseconds: 80),
        connectedHold: Duration.zero,
      ),
      container: container,
      openP2pActive: true,
      openP2pSupported: true,
      initAudioAndSession: () async {
        events.add('init');
        await Future<void>.delayed(const Duration(milliseconds: 30));
        events.add('init-done');
      },
      minSplash: const Duration(milliseconds: 10),
    );

    // 顺序硬约束：首帧 → MediaKit → 隧道发车（构造 mpv Player 前必须已就绪）→ 重初始化
    expect(events.indexOf('firstFrame'), 0);
    expect(events.indexOf('mediaKit'), 1);
    expect(events.indexOf('dispatch'), 2);
    expect(events.indexOf('init'), 3);
    expect(events.indexOf('init-done'), 4);
    // 未连通走超时放行，整条时序正常返回
    expect(container.read(tunnelLinkProvider).isOnline, isFalse);
  });

  test('bootSequence：OpenP2P 未激活时不发车，MediaKit 与重初始化照常执行', () async {
    final events = <String>[];
    final tunnel = _FakeTunnelNotifier(_idleTunnel);
    final node = _FakeNodeManagerNotifier(_idleNode, onResumed: () => events.add('dispatch'));
    final container = ProviderContainer(
      overrides: [
        tunnelLinkProvider.overrideWith(() => tunnel),
        nodeManagerProvider.overrideWith(() => node),
      ],
    );
    addTearDown(container.dispose);

    await bootSequence(
      onFirstFrame: () async => events.add('firstFrame'),
      ensureMediaKit: () => events.add('mediaKit'),
      tunnelGate: BootTunnelGate(timeout: const Duration(seconds: 30), connectedHold: Duration.zero),
      container: container,
      openP2pActive: false,
      openP2pSupported: true,
      initAudioAndSession: () async => events.add('init'),
      minSplash: const Duration(milliseconds: 10),
    );

    expect(events, ['firstFrame', 'mediaKit', 'init']);
    expect(node.resumedCalls, 0);
    expect(tunnel.startCalls, 0);
  });
}
