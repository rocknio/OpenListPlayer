/// 重连弹窗组件测试：真实 TunnelLink 时序驱动——断开时盖在当前页面之上并挡住操作（冷启动
/// 没连上、前台内真断开、回到前台后的重连都走这一套）、连通后自动关闭、确定失败 / 等待超时
/// 给出「重试 / 取消」、取消后同一次断开不再弹、弹窗开着时又断了一轮的处理、退后台不误报
/// 超时、返回键、阶段停滞安抚、大字号窄屏不溢出。
library;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openlistplayer/core/connection/node_manager.dart';
import 'package:openlistplayer/core/connection/openp2p_log_parser.dart'
    show OpenP2PNodeStatus;
import 'package:openlistplayer/core/connection/tunnel_link.dart';
import 'package:openlistplayer/core/models.dart';
import 'package:openlistplayer/core/openlist_client.dart';
import 'package:openlistplayer/data/app_database.dart';
import 'package:openlistplayer/data/settings_service.dart';
import 'package:openlistplayer/player/playback_controller.dart';
import 'package:openlistplayer/providers.dart';
import 'package:openlistplayer/ui/home/home_page.dart';
import 'package:openlistplayer/ui/icons.dart' show PlayingWaveBars;
import 'package:openlistplayer/ui/tunnel_reconnect_dialog.dart';
import 'package:openp2p_android/openp2p_android.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'playback_controller_test.dart' show FakePlayerBackend;

class _FakeNode implements OpenP2PNode {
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

/// 只替换 ping 的 API 客户端：让真实的 TunnelLink 走完「断开 → 重连」的时序。
class _FakeApi extends OpenListClient {
  _FakeApi(this._reach) : super(site: const SiteConfig(baseUrl: 'http://127.0.0.1:15244'));

  final bool Function() _reach;

  @override
  Future<bool> ping({Duration timeout = const Duration(milliseconds: 2500)}) async => _reach();
}

/// 状态可推进的节点假 Notifier（记录「重试」入口的调用）。
class _MutableNodeNotifier extends NodeManagerNotifier {
  _MutableNodeNotifier(this.initial);

  final NodeState initial;
  int resumedCalls = 0;

  @override
  NodeState build() => initial;

  @override
  Future<void> onAppResumed() async => resumedCalls++;

  void emit(NodeState s) => state = s;
}

Future<SharedPreferences> _prefs() async {
  SharedPreferences.setMockInitialValues({
    'site.url': 'http://localhost:5244',
    'site.name': '测试站',
    'openp2p.enabled': true,
    'openp2p.token': '1234567890123456789',
    'openp2p.node_name': 'Model-ABCD',
    'openp2p.peer_node': 'Home.Mini',
  });
  return SharedPreferences.getInstance();
}

/// 一套接好线的测试环境：真实 TunnelLinkNotifier + 可控的 ping 结果与节点状态。
///
/// 接线方式与 App 一致——弹窗宿主挂在 MaterialApp.builder 上、拿根导航器的钥匙推路由。
/// 注意链路的重试退避走的是真实时钟：推假时间不会触发自动重探，要改链路状态就调 refreshNow()。
class _Rig {
  _Rig._(this._db, this._playback, this.node, SharedPreferences prefs, SettingsService settings) {
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        settingsServiceProvider.overrideWithValue(settings),
        dbProvider.overrideWithValue(_db),
        playbackProvider.overrideWithValue(_playback),
        openP2pSupportedProvider.overrideWithValue(true),
        openP2PNodeProvider.overrideWithValue(_FakeNode()),
        logTailerFactoryProvider.overrideWithValue(
          (path) => throw UnimplementedError(),
        ),
        apiProvider.overrideWithValue(_FakeApi(() => reach)),
        nodeManagerProvider.overrideWith(() => node),
      ],
    );
  }

  static Future<_Rig> create() async {
    final prefs = await _prefs();
    final db = AppDatabase(NativeDatabase.memory());
    final playback = PlaybackController(
      api: () => throw UnimplementedError(),
      db: db,
      settings: () => SettingsService(prefs).load(),
      backend: FakePlayerBackend(),
    );
    return _Rig._(
      db,
      playback,
      _MutableNodeNotifier(const NodeState()),
      prefs,
      SettingsService(prefs),
    );
  }

  final AppDatabase _db;
  final PlaybackController _playback;
  final _MutableNodeNotifier node;
  final navigatorKey = GlobalKey<NavigatorState>();
  late final ProviderContainer container;

  /// 现在探不探得通。
  bool reach = true;

  TunnelLinkNotifier get link => container.read(tunnelLinkProvider.notifier);
  TunnelLinkState get tunnel => container.read(tunnelLinkProvider);

  Widget app({required Widget home}) => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      navigatorKey: navigatorKey,
      builder: (context, child) => TunnelReconnectHost(
        navigatorKey: navigatorKey,
        child: child ?? const SizedBox.shrink(),
      ),
      home: home,
    ),
  );

  /// 冷启动连通。
  Future<void> bootOnline(WidgetTester tester) async {
    link.start();
    await tester.pump();
    await tester.pump();
    expect(tunnel.isOnline, isTrue);
  }

  /// 退后台久了、节点已空闲自停，回到前台首轮探测失败：另起一轮断开。
  void resumeOffline() {
    link.setActive(false);
    reach = false;
    link.setActive(true);
  }

  /// 从连通状态走到「重连弹窗已弹出」。
  Future<void> openDialog(WidgetTester tester) async {
    resumeOffline();
    await _pumpUntilShown(tester);
    await tester.pump(const Duration(milliseconds: 300)); // 入场淡入播完
  }

  /// 节点日志报出「目标节点离线」。
  void peerOffline() => node.emit(
    const NodeState(
      running: true,
      status: OpenP2PNodeStatus(signedIn: true, peer: 'Home.Mini', peerOffline: true),
    ),
  );

  void dispose() {
    link.setActive(false); // 停掉探测节拍，别给测试留挂起的定时器
    container.dispose();
    _playback.dispose();
    _db.close();
  }
}

final Finder _dialog = find.byType(TunnelReconnectDialog);

/// 等弹窗弹出：断开那一刻若恰有探测在途，新一轮断开要到下一个节拍才开始。
Future<void> _pumpUntilShown(WidgetTester tester) async {
  for (var i = 0; i < 20 && _dialog.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
  expect(_dialog, findsOneWidget);
}

/// 等弹窗路由退场：淡出动画的 tick 与导航器移除路由各占若干帧，推到它离开树为止。
Future<void> _pumpUntilClosed(WidgetTester tester) async {
  for (var i = 0; i < 12 && _dialog.evaluate().isNotEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(_dialog, findsNothing);
}

/// 等链路重新连通（refreshNow 可能排在一次在途探测之后）。
Future<void> _pumpUntilOnline(_Rig rig, WidgetTester tester) async {
  for (var i = 0; i < 20 && !rig.tunnel.isOnline; i++) {
    await tester.pump(const Duration(milliseconds: 500));
  }
  expect(rig.tunnel.isOnline, isTrue);
}

/// 卸载页面并排空 drift 在流订阅取消时排队的零时长 Timer（参见 AGENTS.md）
Future<void> _closePage(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(milliseconds: 1));
}

/// 模拟系统返回键（走 flutter/navigation 通道）。
Future<void> _pressBack(WidgetTester tester) =>
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.navigation.name,
      const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
      (ByteData? _) {},
    );

/// 模拟系统生命周期消息（App 退后台 / 回前台）：该通道是 StringCodec，消息就是状态名本身。
Future<void> _sendLifecycle(WidgetTester tester, AppLifecycleState state) =>
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.lifecycle.name,
      const StringCodec().encodeMessage(state.toString()),
      (ByteData? _) {},
    );

void main() {
  testWidgets('断开重连：弹窗盖在当前页面之上并挡住操作，连通后自动关闭、恢复可操作', (tester) async {
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    var taps = 0;
    await tester.pumpWidget(
      rig.app(
        // 停在别的页面（不在首页）：同样看得到重连提示
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: TextButton(onPressed: () => taps++, child: const Text('点我')),
          ),
        ),
      ),
    );
    await rig.bootOnline(tester);
    expect(_dialog, findsNothing);

    // 退后台久了节点自停，回到前台首轮探测失败
    await rig.openDialog(tester);
    expect(rig.tunnel.reconnectRound, greaterThan(0));
    expect(find.text('正在建立内网穿透…'), findsOneWidget);
    expect(find.text('启动节点'), findsOneWidget); // 四步 stepper 在弹窗里
    expect(find.text('内网穿透未连通'), findsNothing);
    expect(find.text('重试'), findsNothing);

    // 模态遮罩挡住下面的页面
    expect(find.byType(ModalBarrier), findsWidgets);
    await tester.tapAt(tester.getCenter(find.text('点我')));
    await tester.pump();
    expect(taps, 0);

    // 连通：弹窗自动关闭，页面恢复可操作
    rig.reach = true;
    rig.link.refreshNow();
    await _pumpUntilClosed(tester);
    expect(rig.tunnel.isOnline, isTrue);
    await tester.tapAt(tester.getCenter(find.text('点我')));
    await tester.pump();
    expect(taps, 1);
    await _closePage(tester);
  });

  testWidgets('在首页上：不再有隧道横幅，弹窗是唯一的连接提示；连通后自动关闭、不出确认条', (tester) async {
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    await tester.pumpWidget(rig.app(home: const HomePage()));
    await rig.bootOnline(tester);
    expect(find.text('内网穿透已连通'), findsNothing);

    await rig.openDialog(tester);
    // stepper 只在弹窗里；遮罩下面的首页没有横幅
    expect(find.text('正在建立内网穿透…'), findsOneWidget);
    expect(find.text('启动节点'), findsOneWidget);
    expect(find.text('内网穿透未连通'), findsNothing);

    rig.reach = true;
    rig.link.refreshNow();
    await _pumpUntilClosed(tester);
    expect(rig.tunnel.isOnline, isTrue);
    // 首页不再有绿色确认横幅：在线只由 AppBar 胶囊指示
    expect(find.text('内网穿透已连通'), findsNothing);
    expect(find.byType(PlayingWaveBars), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('冷启动没连上与前台内的真断开同样弹窗：断开处理只有这一套逻辑', (tester) async {
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    // 冷启动起就探不通（节点还没起来）：隧道一进入 offline 弹窗就接管（启动页超时放行后就是这个局面）
    rig.reach = false;
    await tester.pumpWidget(rig.app(home: const Scaffold(body: SizedBox.shrink())));
    rig.link.start();
    await tester.pump();
    await _pumpUntilShown(tester);
    expect(rig.tunnel.phase, TunnelPhase.offline);
    expect(rig.tunnel.reconnectRound, 1);
    expect(find.text('正在建立内网穿透…'), findsOneWidget);
    expect(find.text('重试'), findsNothing);

    // 连通：自动关闭
    rig.reach = true;
    rig.link.refreshNow();
    await _pumpUntilClosed(tester);
    expect(rig.tunnel.isOnline, isTrue);
    expect(rig.tunnel.reconnectRound, 0);

    // 使用中真断开（保活探测失败）：同一套逻辑，再弹
    rig.reach = false;
    rig.link.refreshNow();
    await tester.pump();
    await _pumpUntilShown(tester);
    expect(rig.tunnel.everOnline, isTrue);
    expect(rig.tunnel.reconnectRound, 2);
    expect(find.text('正在建立内网穿透…'), findsOneWidget);

    // 取消之后同一次断开不再弹；恢复后再次断开是新的一轮，照常再弹
    await tester.pump(const Duration(seconds: 41));
    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await _pumpUntilClosed(tester);
    rig.reach = true;
    rig.link.refreshNow();
    await _pumpUntilOnline(rig, tester);
    expect(_dialog, findsNothing);

    rig.reach = false;
    rig.link.refreshNow();
    await tester.pump();
    await _pumpUntilShown(tester);
    expect(rig.tunnel.reconnectRound, 3);
    await _closePage(tester);
  });

  testWidgets('对端下线：转失败态显示原因与「重试 / 取消」；取消后同一次断开不再弹', (tester) async {
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    await tester.pumpWidget(rig.app(home: const Scaffold(body: SizedBox.shrink())));
    await rig.bootOnline(tester);
    await rig.openDialog(tester);

    rig.peerOffline();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('内网穿透未连通'), findsOneWidget);
    expect(find.text('已登录，Home.Mini 离线'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);

    // 取消：弹窗关闭；这次断开还没结束，不会再把它弹出来
    await tester.tap(find.text('取消'));
    await _pumpUntilClosed(tester);
    await tester.pump(const Duration(seconds: 5));
    expect(rig.tunnel.phase, TunnelPhase.offline);
    expect(_dialog, findsNothing);

    // 再断一轮（退后台回来）：照常再弹
    rig.resumeOffline();
    await _pumpUntilShown(tester);
    await _closePage(tester);
  });

  testWidgets('节点报错：立即转失败态并显示原因', (tester) async {
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    await tester.pumpWidget(rig.app(home: const Scaffold(body: SizedBox.shrink())));
    await rig.bootOnline(tester);
    await rig.openDialog(tester);

    rig.node.emit(const NodeState(lastError: '节点启动失败：前台服务没起来'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('内网穿透未连通'), findsOneWidget);
    expect(find.text('节点启动失败：前台服务没起来'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('等待 40 秒仍未连通：转失败态；点「重试」回到连接态并重新计时', (tester) async {
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    await tester.pumpWidget(rig.app(home: const Scaffold(body: SizedBox.shrink())));
    await rig.bootOnline(tester);
    await rig.openDialog(tester);

    await tester.pump(const Duration(seconds: 39));
    expect(find.text('重试'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('重试'), findsOneWidget);
    expect(find.textContaining('等待 40 秒仍未连通'), findsOneWidget);

    // 重试：确保节点在跑（上次没启动成会重新拉起）+ 立刻重探
    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(rig.node.resumedCalls, 1);
    expect(find.text('正在建立内网穿透…'), findsOneWidget);
    expect(find.text('重试'), findsNothing);

    // 重新计时：39 秒时还在连接中，41 秒再次超时
    await tester.pump(const Duration(seconds: 39));
    expect(find.text('重试'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('重试'), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('重试不会把上一次的报错立刻当成新的失败', (tester) async {
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    await tester.pumpWidget(rig.app(home: const Scaffold(body: SizedBox.shrink())));
    await rig.bootOnline(tester);
    await rig.openDialog(tester);

    rig.node.emit(const NodeState(lastError: '节点启动失败：前台服务没起来'));
    await tester.pump();
    expect(find.text('重试'), findsOneWidget);

    // 点重试时错误还挂在状态上（重启要几百毫秒）：得给重启留时间，不能马上又判失败
    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('正在建立内网穿透…'), findsOneWidget);
    expect(find.text('重试'), findsNothing);

    // 重启成功把错误清掉、节点在跑了：仍在连接中；之后再次报错才算新的失败
    rig.node.emit(const NodeState(running: true));
    await tester.pump();
    expect(find.text('重试'), findsNothing);
    rig.node.emit(const NodeState(lastError: '节点启动失败：前台服务没起来'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('重试'), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('弹窗开着时又断了一轮（退后台再回来）：回到连接态并重新计时', (tester) async {
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    await tester.pumpWidget(rig.app(home: const Scaffold(body: SizedBox.shrink())));
    await rig.bootOnline(tester);
    await rig.openDialog(tester);

    await tester.pump(const Duration(seconds: 41));
    expect(find.text('重试'), findsOneWidget);
    final first = rig.tunnel.reconnectRound;

    // 退后台再回来：App 的生命周期钩子会停掉再恢复探测，链路另起一轮
    rig.resumeOffline();
    for (var i = 0; i < 20 && rig.tunnel.reconnectRound == first; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(rig.tunnel.reconnectRound, first + 1);
    expect(_dialog, findsOneWidget); // 同一个弹窗，没有重开
    expect(find.text('正在建立内网穿透…'), findsOneWidget);
    expect(find.text('重试'), findsNothing);

    await tester.pump(const Duration(seconds: 39));
    expect(find.text('重试'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('重试'), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('当前阶段停滞超过 30 秒：弹窗里显示安抚提示，转失败态后撤下', (tester) async {
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    await tester.pumpWidget(rig.app(home: const Scaffold(body: SizedBox.shrink())));
    await rig.bootOnline(tester);
    await rig.openDialog(tester);
    expect(find.textContaining('这一步比平时久'), findsNothing);

    await tester.pump(const Duration(seconds: 31));
    expect(find.textContaining('这一步比平时久'), findsOneWidget);

    // 40 秒到点转失败态：连接内容（连同安抚提示）淡出
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('重试'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('这一步比平时久'), findsNothing);
    await _closePage(tester);
  });

  testWidgets('退后台时撤掉等待计时、回前台重新计时：不会一回到前台就误报超时', (tester) async {
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    await tester.pumpWidget(rig.app(home: const Scaffold(body: SizedBox.shrink())));
    await rig.bootOnline(tester);
    await rig.openDialog(tester);

    await tester.pump(const Duration(seconds: 10));
    await _sendLifecycle(tester, AppLifecycleState.paused);
    // App 在后台被冻结 60 秒：挂着的 40 秒计时要是没撤，解冻那一刻就会到点
    await tester.pump(const Duration(seconds: 60));
    await _sendLifecycle(tester, AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('重试'), findsNothing);

    // 从回前台那一刻重新计 40 秒
    await tester.pump(const Duration(seconds: 39));
    expect(find.text('重试'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('重试'), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('连接中按返回键关不掉；失败态按返回键等同「取消」', (tester) async {
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    await tester.pumpWidget(rig.app(home: const Scaffold(body: SizedBox.shrink())));
    await rig.bootOnline(tester);
    await rig.openDialog(tester);

    await _pressBack(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(_dialog, findsOneWidget);

    await tester.pump(const Duration(seconds: 41));
    expect(find.text('重试'), findsOneWidget);
    await _pressBack(tester);
    await _pumpUntilClosed(tester);
    // 等同取消：这次断开不再弹
    await tester.pump(const Duration(seconds: 5));
    expect(_dialog, findsNothing);
    await _closePage(tester);
  });

  testWidgets('重试后节点再次启动失败、报出一模一样的错：立刻转失败态，不用等满 40 秒', (tester) async {
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    await tester.pumpWidget(rig.app(home: const Scaffold(body: SizedBox.shrink())));
    await rig.bootOnline(tester);
    await rig.openDialog(tester);

    const sameError = '节点启动失败：前台服务没起来';
    rig.node.emit(const NodeState(lastError: sameError));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('正在建立内网穿透…'), findsOneWidget);

    // 上一次的错误原样挂在状态上（序号没变）：不算新的失败
    rig.node.emit(const NodeState(lastError: sameError));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('正在建立内网穿透…'), findsOneWidget);

    // 节点又没启动成：文本一模一样，但失败序号变了——是一次新的失败
    rig.node.emit(const NodeState(lastError: sameError, errorSeq: 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('内网穿透未连通'), findsOneWidget);
    expect(find.text(sameError), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('冷启动是等超时才放行的：弹窗直接以失败态打开，不再让用户从头等第二遍 40 秒', (tester) async {
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    // 冷启动起就探不通：隧道进入第 1 轮 offline。启动页等满 40 秒超时放行时记下的就是这一轮
    rig.reach = false;
    rig.container.read(bootTunnelTimeoutRoundProvider.notifier).set(1);
    await tester.pumpWidget(rig.app(home: const Scaffold(body: SizedBox.shrink())));
    rig.link.start();
    await tester.pump();
    await _pumpUntilShown(tester);
    expect(rig.tunnel.reconnectRound, 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('内网穿透未连通'), findsOneWidget);
    expect(find.textContaining('等待 40 秒仍未连通'), findsOneWidget);
    expect(find.text('正在建立内网穿透…'), findsNothing);
    // 标记用一次就清
    expect(rig.container.read(bootTunnelTimeoutRoundProvider), 0);

    // 这一轮里点「重试」照常回到连接态、重新计时
    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('正在建立内网穿透…'), findsOneWidget);
    expect(find.text('重试'), findsNothing);

    // 之后新的一轮断开没有标记，照常从连接态开始
    rig.reach = true;
    rig.link.refreshNow();
    await _pumpUntilOnline(rig, tester);
    await _pumpUntilClosed(tester);
    rig.reach = false;
    rig.link.refreshNow();
    await tester.pump();
    await _pumpUntilShown(tester);
    expect(rig.tunnel.reconnectRound, 2);
    expect(find.text('正在建立内网穿透…'), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('弹窗按内容自适应：是一张紧凑卡片，不撑满屏幕、下方没有大片空白', (tester) async {
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    await tester.pumpWidget(rig.app(home: const Scaffold(body: SizedBox.shrink())));
    await rig.bootOnline(tester);
    await rig.openDialog(tester);

    // Dialog 自身铺满整层，卡片是它下面第一个 Material
    Finder card() =>
        find.descendant(of: find.byType(Dialog), matching: find.byType(Material)).first;
    // 800×600 的测试画布：撑满的话卡片会有 736×552
    var rect = tester.getRect(card());
    expect(rect.width, inInclusiveRange(280, 320));
    expect(rect.height, lessThan(240));
    // 卡片在屏幕正中；最后一行 stepper 标签紧贴卡片底部内边距（16），下面不留空白
    expect(rect.center.dx, closeTo(400, 1));
    expect(rect.center.dy, closeTo(300, 1));
    expect(rect.bottom - tester.getRect(find.text('验证连通')).bottom, closeTo(16, 6));

    // 失败态同样按内容收缩，按钮行紧贴底部内边距
    rig.peerOffline();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // 淡切播完后旧内容要到下一帧才被移除，高度动画随之收尾：再推两帧才是最终尺寸
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    rect = tester.getRect(card());
    expect(rect.width, inInclusiveRange(280, 320));
    expect(rect.height, lessThan(240));
    expect(rect.center.dy, closeTo(300, 1));
    // 量到按钮盒子的下沿（默认密度：盒子 48 高，可见下沿之外还有 4px 点击区）：
    // 可见留白 16 = 盒子留白 12 + 4，与连接中内容的 16 一致
    expect(
      rect.bottom - tester.getRect(find.widgetWithText(FilledButton, '重试')).bottom,
      closeTo(12, 2),
    );
    // 失败态的两个出口点击区都是 48 高
    expect(tester.getSize(find.widgetWithText(FilledButton, '重试')).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(find.widgetWithText(TextButton, '取消')).height, greaterThanOrEqualTo(48));
    await _closePage(tester);
  });

  testWidgets('大字号（2x）窄屏：连接中与失败态都不溢出、不报错', (tester) async {
    tester.view.physicalSize = const Size(900, 2004); // 300×668 逻辑像素
    tester.view.devicePixelRatio = 3.0;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final rig = await _Rig.create();
    addTearDown(rig.dispose);
    await tester.pumpWidget(rig.app(home: const Scaffold(body: SizedBox.shrink())));
    await rig.bootOnline(tester);
    await rig.openDialog(tester);
    expect(find.text('启动节点'), findsOneWidget);
    expect(tester.takeException(), isNull);

    rig.peerOffline();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('重试'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _closePage(tester);
  });
}
