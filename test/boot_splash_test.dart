/// 启动引导测试：BootGate 闸门时序（就绪/失败降级/快机器）、BootSplash 三态视觉
/// （初始化声波 / 连接 stepper / 绿色确认）与 BootTunnelGate 等待闸门
/// （连通 / 节点报错 / 超时 / 未启用不发车）。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openlistplayer/core/connection/node_manager.dart';
import 'package:openlistplayer/core/connection/tunnel_link.dart';
import 'package:openlistplayer/core/models.dart';
import 'package:openlistplayer/providers.dart';
import 'package:openlistplayer/ui/boot_splash.dart';
import 'package:openlistplayer/ui/icons.dart';
import 'package:openlistplayer/ui/tunnel_stage_bar.dart';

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

Future<void> _pumpSplash(WidgetTester tester, _FakeTunnelNotifier tunnel) => tester.pumpWidget(
      MaterialApp(home: _splashScope(tunnel: tunnel, node: _FakeNodeManagerNotifier(_idleNode))),
    );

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

  test('BootTunnelGate：迟迟不通则按超时放行', () async {
    final tunnel = _FakeTunnelNotifier(
      const TunnelLinkState(phase: TunnelPhase.connecting, detail: '正在建立内网穿透…'),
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
