/// 内网穿透 UI 组件测试：AppBar 状态胶囊四态（首页不再有隧道横幅，断开重连统一由
/// 盖在整个 App 上的重连弹窗负责，见 tunnel_reconnect_dialog_test）、回前台重连时的
/// 胶囊状态（真实 TunnelLink 时序）、设置页 OpenP2P 卡片交互与持久化、关于页版本号。
library;

import 'dart:io';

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
import 'package:openlistplayer/ui/settings/settings_page.dart';
import 'package:openp2p_android/openp2p_android.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'playback_controller_test.dart' show FakePlayerBackend;

/// 可记录调用的假节点：设置页保存表单时用它生成默认节点名。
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

/// 只替换 ping 的 API 客户端：让真实的 TunnelLink 走完「退后台 → 回前台」的时序。
class _FakeApi extends OpenListClient {
  _FakeApi(this._reach) : super(site: const SiteConfig(baseUrl: 'http://127.0.0.1:15244'));

  final bool Function() _reach;

  @override
  Future<bool> ping({Duration timeout = const Duration(milliseconds: 2500)}) async => _reach();
}

/// 固定状态的隧道链路假 Notifier。
class _FakeTunnelLinkNotifier extends TunnelLinkNotifier {
  _FakeTunnelLinkNotifier(this.initial);

  final TunnelLinkState initial;

  @override
  TunnelLinkState build() => initial;
}

/// 固定状态的节点假 Notifier。
class _FakeNodeManagerNotifier extends NodeManagerNotifier {
  _FakeNodeManagerNotifier(this.initial);

  final NodeState initial;

  @override
  NodeState build() => initial;
}

/// 可推进状态的假隧道（驱动「连通确认」过渡用例）。
class _MutableTunnelLinkNotifier extends _FakeTunnelLinkNotifier {
  _MutableTunnelLinkNotifier(super.initial);

  void emit(TunnelLinkState s) => state = s;
}

Future<SharedPreferences> _prefs({
  bool enabled = true,
  String token = '1234567890123456789',
  String nodeName = 'Model-ABCD',
}) async {
  SharedPreferences.setMockInitialValues({
    'site.url': 'http://localhost:5244',
    'site.name': '测试站',
    'openp2p.enabled': enabled,
    'openp2p.token': token,
    'openp2p.node_name': nodeName,
    'openp2p.peer_node': 'Home.Mini',
  });
  return SharedPreferences.getInstance();
}

/// 挂起首页：注入固定（或可推进）状态的隧道 / 节点假 Notifier，等首帧稳定。
Future<void> _pumpHome(
  WidgetTester tester, {
  required TunnelLinkNotifier tunnel,
  required NodeManagerNotifier node,
  bool enabled = true,
}) async {
  final prefs = await _prefs(enabled: enabled);
  final db = AppDatabase(NativeDatabase.memory());
  final playback = PlaybackController(
    api: () => throw UnimplementedError(),
    db: db,
    settings: () => SettingsService(prefs).load(),
    backend: FakePlayerBackend(),
  );
  addTearDown(() async {
    playback.dispose();
    await db.close();
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        settingsServiceProvider.overrideWithValue(SettingsService(prefs)),
        dbProvider.overrideWithValue(db),
        playbackProvider.overrideWithValue(playback),
        openP2pSupportedProvider.overrideWithValue(true),
        openP2PNodeProvider.overrideWithValue(_FakeNode()),
        tunnelLinkProvider.overrideWith(() => tunnel),
        nodeManagerProvider.overrideWith(() => node),
      ],
      child: const MaterialApp(home: HomePage()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// 卸载页面并排空 drift 在流订阅取消时排队的零时长 Timer（参见 AGENTS.md）
Future<void> _closePage(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(milliseconds: 1));
}

/// ListView 懒构建：视口外的控件不在树里，先拖拽到被构建，再 ensureVisible。
Future<void> _scrollUntilBuilt(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 12; i++) {
    if (finder.evaluate().isNotEmpty) {
      await tester.ensureVisible(finder.first);
      await tester.pump();
      return;
    }
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await tester.pump();
  }
  fail('未能滚动到目标控件');
}

/// 设置页是长列表：把「启用内网穿透」卡片滚进视口。
Future<void> _scrollToOpenP2pCard(WidgetTester tester) =>
    _scrollUntilBuilt(tester, find.text('启用内网穿透'));

void main() {
  // 设置页保存流程会请求通知权限（MainActivity 的 olp/system 通道），测试宿主没有实现
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('olp/system'), (call) async => true);
  });

  testWidgets('隧道建立中：首页不出连接横幅，AppBar 胶囊显示旋转弧', (tester) async {
    final tunnel = _FakeTunnelLinkNotifier(
      const TunnelLinkState(
        phase: TunnelPhase.connecting,
        detail: '正在建立内网穿透…（冷启动打洞约 10~25 秒）',
      ),
    );
    final node = _FakeNodeManagerNotifier(const NodeState(running: true));
    await _pumpHome(tester, tunnel: tunnel, node: node);

    // 首页不再有隧道横幅：断开重连统一交给重连弹窗，首页只留 AppBar 胶囊
    expect(find.text('正在建立内网穿透…'), findsNothing);
    expect(find.text('启动节点'), findsNothing);
    expect(find.text('内网穿透未连通'), findsNothing);
    // 胶囊连接中态：陶土旋转弧
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('测试站'), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('隧道真断开：首页不出连接横幅，胶囊显示断开态', (tester) async {
    final tunnel = _FakeTunnelLinkNotifier(
      const TunnelLinkState(
        phase: TunnelPhase.offline,
        detail: '连接断了，正在重试',
        everOnline: true,
      ),
    );
    final node = _FakeNodeManagerNotifier(
      const NodeState(running: false, lastError: 'App 不在前台，节点没能启动；回到前台后会再试'),
    );
    await _pumpHome(tester, tunnel: tunnel, node: node);

    // 断开原因与「重试 / 取消」都在重连弹窗里，首页不出横幅
    expect(find.text('内网穿透未连通'), findsNothing);
    expect(find.textContaining('App 不在前台'), findsNothing);
    expect(find.text('重新连接'), findsNothing);
    // 胶囊断开态：既不是连接中的旋转弧，也不是在线的微声波
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(PlayingWaveBars), findsNothing);
    expect(find.text('测试站'), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('未启用内网穿透：首页不出连接提示，胶囊退化为中性站点名', (tester) async {
    final tunnel = _FakeTunnelLinkNotifier(const TunnelLinkState(phase: TunnelPhase.offline));
    final node = _FakeNodeManagerNotifier(const NodeState());
    await _pumpHome(tester, tunnel: tunnel, node: node, enabled: false);

    // 未启用：链路即使是 offline 也不出任何连接提示
    expect(find.text('内网穿透未连通'), findsNothing);
    // 直连模式：胶囊退化为中性点——无微声波、无旋转弧、无延迟数字
    expect(find.byType(PlayingWaveBars), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('测试站'), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('隧道连通：胶囊转在线态显示延迟，首页不出现确认横幅', (tester) async {
    final tunnel = _MutableTunnelLinkNotifier(
      const TunnelLinkState(
        phase: TunnelPhase.connecting,
        detail: '正在建立内网穿透…（冷启动打洞约 10~25 秒）',
      ),
    );
    final node = _FakeNodeManagerNotifier(
      const NodeState(
        running: true,
        status: OpenP2PNodeStatus(signedIn: true, listening: true),
      ),
    );
    await _pumpHome(tester, tunnel: tunnel, node: node);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    // 连通：胶囊在线态——微声波 + 延迟拼进站点名
    tunnel.emit(const TunnelLinkState(phase: TunnelPhase.online, latencyMs: 12));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(PlayingWaveBars), findsOneWidget);
    expect(find.text('测试站 · 12ms'), findsOneWidget);
    // 首页不再有绿色确认横幅：在线状态只由胶囊指示
    expect(find.text('内网穿透已连通'), findsNothing);
    expect(find.text('隧道已就绪 · 延迟 12ms'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('内网穿透已连通'), findsNothing);
    await _closePage(tester);
  });

  testWidgets('挂载时隧道已在线：胶囊直接显示在线态，首页不出连接横幅', (tester) async {
    final tunnel = _FakeTunnelLinkNotifier(
      const TunnelLinkState(phase: TunnelPhase.online, latencyMs: 12),
    );
    final node = _FakeNodeManagerNotifier(const NodeState());
    await _pumpHome(tester, tunnel: tunnel, node: node);

    // 在线时唯一的连接指示是 AppBar 胶囊
    expect(find.text('内网穿透已连通'), findsNothing);
    expect(find.text('正在建立内网穿透…'), findsNothing);
    expect(find.text('内网穿透未连通'), findsNothing);
    expect(find.byType(PlayingWaveBars), findsOneWidget);
    expect(find.text('测试站 · 12ms'), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('冷建立期（offline、从未连通过）：胶囊按连接中显示旋转弧，首页不出横幅', (tester) async {
    // 节点端口未就绪，首轮 ping 毫秒级被拒 → offline 但从未连通过（建立期）
    final tunnel = _FakeTunnelLinkNotifier(
      const TunnelLinkState(
        phase: TunnelPhase.offline,
        detail: '内网穿透隧道还没通，正在自动重试',
      ),
    );
    final node = _FakeNodeManagerNotifier(const NodeState(running: true));
    await _pumpHome(tester, tunnel: tunnel, node: node);

    expect(find.text('内网穿透未连通'), findsNothing);
    expect(find.text('启动节点'), findsNothing);
    // 胶囊按连接中展示（陶土旋转弧，而非红点）
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('回前台重连：节点后台自停后回到前台，胶囊按连接中显示而不是断开态', (tester) async {
    final prefs = await _prefs();
    final db = AppDatabase(NativeDatabase.memory());
    final playback = PlaybackController(
      api: () => throw UnimplementedError(),
      db: db,
      settings: () => SettingsService(prefs).load(),
      backend: FakePlayerBackend(),
    );
    addTearDown(() async {
      playback.dispose();
      await db.close();
    });
    var reach = true;
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        settingsServiceProvider.overrideWithValue(SettingsService(prefs)),
        dbProvider.overrideWithValue(db),
        playbackProvider.overrideWithValue(playback),
        openP2pSupportedProvider.overrideWithValue(true),
        openP2PNodeProvider.overrideWithValue(_FakeNode()),
        logTailerFactoryProvider.overrideWithValue(
          (path) => throw UnimplementedError(),
        ),
        apiProvider.overrideWithValue(_FakeApi(() => reach)),
        // 真实的 TunnelLinkNotifier（时序由它自己走）；节点已自停，等健康巡检重启
        nodeManagerProvider.overrideWith(
          () => _FakeNodeManagerNotifier(const NodeState()),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: HomePage()),
      ),
    );
    final link = container.read(tunnelLinkProvider.notifier);

    // 冷启动连通：首页只有 AppBar 胶囊指示在线，没有任何连接横幅
    link.start();
    await tester.pump();
    await tester.pump();
    expect(container.read(tunnelLinkProvider).isOnline, isTrue);
    expect(find.byType(PlayingWaveBars), findsOneWidget);
    expect(find.text('内网穿透已连通'), findsNothing);

    // 短暂退后台（节点还在）：回前台首轮探测就通，胶囊保持在线
    link.setActive(false);
    link.setActive(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(container.read(tunnelLinkProvider).isOnline, isTrue);
    expect(find.byType(PlayingWaveBars), findsOneWidget);

    // 退后台久了，节点空闲自停；回前台首轮探测失败（节点还没重启好）：
    // 建立期，胶囊画的是连接中弧而不是断开态
    link.setActive(false);
    reach = false;
    link.setActive(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final state = container.read(tunnelLinkProvider);
    expect(state.phase, TunnelPhase.offline);
    expect(state.everOnline, isFalse);
    expect(state.reconnectRound, greaterThan(0));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('内网穿透未连通'), findsNothing);

    // 节点起来后连通：胶囊回到在线
    reach = true;
    link.refreshNow();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(container.read(tunnelLinkProvider).isOnline, isTrue);
    expect(find.byType(PlayingWaveBars), findsOneWidget);
    expect(find.text('内网穿透已连通'), findsNothing);

    link.setActive(false); // 停掉探测节拍，别给测试留挂起的定时器
    await _closePage(tester);
  });

  testWidgets('设置页：OpenP2P 卡片展开表单，开关即时落盘并提示', (tester) async {
    final prefs = await _prefs(enabled: false);
    final db = AppDatabase(NativeDatabase.memory());
    final playback = PlaybackController(
      api: () => throw UnimplementedError(),
      db: db,
      settings: () => SettingsService(prefs).load(),
      backend: FakePlayerBackend(),
    );
    addTearDown(() async {
      playback.dispose();
      await db.close();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsServiceProvider.overrideWithValue(SettingsService(prefs)),
          dbProvider.overrideWithValue(db),
          playbackProvider.overrideWithValue(playback),
          openP2pSupportedProvider.overrideWithValue(true),
          openP2PNodeProvider.overrideWithValue(_FakeNode()),
          logTailerFactoryProvider.overrideWithValue(
            (path) => throw UnimplementedError(),
          ),
          tunnelLinkProvider.overrideWith(
            () => _FakeTunnelLinkNotifier(const TunnelLinkState()),
          ),
          nodeManagerProvider.overrideWith(
            () => _FakeNodeManagerNotifier(const NodeState()),
          ),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await _scrollToOpenP2pCard(tester);
    expect(find.text('启用内网穿透'), findsOneWidget);
    // 关闭态：表单隐藏
    expect(find.text('OpenP2P Token'), findsNothing);

    await tester.tap(find.text('启用内网穿透'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 开关即时落盘
    expect(prefs.getBool('openp2p.enabled'), isTrue);

    // 表单出现（懒构建，滚动到出现为止）
    await _scrollUntilBuilt(tester, find.text('OpenP2P Token'));
    expect(find.text('OpenP2P Token'), findsOneWidget);
    expect(find.text('本机节点名（留空自动生成）'), findsOneWidget);
    expect(find.text('家里节点名'), findsOneWidget);
    expect(find.textContaining('已开启'), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('设置页：token 非法时开启被拒绝并给出错误提示，不落盘', (tester) async {
    final prefs = await _prefs(enabled: false, token: 'abc');
    final db = AppDatabase(NativeDatabase.memory());
    final playback = PlaybackController(
      api: () => throw UnimplementedError(),
      db: db,
      settings: () => SettingsService(prefs).load(),
      backend: FakePlayerBackend(),
    );
    addTearDown(() async {
      playback.dispose();
      await db.close();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsServiceProvider.overrideWithValue(SettingsService(prefs)),
          dbProvider.overrideWithValue(db),
          playbackProvider.overrideWithValue(playback),
          openP2pSupportedProvider.overrideWithValue(true),
          openP2PNodeProvider.overrideWithValue(_FakeNode()),
          tunnelLinkProvider.overrideWith(
            () => _FakeTunnelLinkNotifier(const TunnelLinkState()),
          ),
          nodeManagerProvider.overrideWith(
            () => _FakeNodeManagerNotifier(const NodeState()),
          ),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pump();

    await _scrollToOpenP2pCard(tester);
    await tester.tap(find.text('启用内网穿透'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 表单未展开成启用态（开关被校验拒绝），错误提示滚动可见
    await _scrollUntilBuilt(tester, find.text('token 必须是不超过 uint64 的十进制数字串'));
    expect(find.text('token 必须是不超过 uint64 的十进制数字串'), findsOneWidget);
    expect(prefs.getBool('openp2p.enabled'), isFalse);
    await _closePage(tester);
  });

  test('appVersionProvider 读随包 pubspec.yaml，版本号与磁盘上的发版版本一致', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // 期望值独立从磁盘上的 pubspec 取，不经过被测代码
    final disk = File('pubspec.yaml').readAsStringSync();
    final expected =
        RegExp(r'^version:\s*(\S+)', multiLine: true).firstMatch(disk)!.group(1)!.split('+').first;

    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(await container.read(appVersionProvider.future), expected);
  });

  testWidgets('设置页：关于行的版本号来自随包 pubspec，不再写死', (tester) async {
    final prefs = await _prefs();
    final db = AppDatabase(NativeDatabase.memory());
    final playback = PlaybackController(
      api: () => throw UnimplementedError(),
      db: db,
      settings: () => SettingsService(prefs).load(),
      backend: FakePlayerBackend(),
    );
    addTearDown(() async {
      playback.dispose();
      await db.close();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsServiceProvider.overrideWithValue(SettingsService(prefs)),
          dbProvider.overrideWithValue(db),
          playbackProvider.overrideWithValue(playback),
          openP2pSupportedProvider.overrideWithValue(true),
          openP2PNodeProvider.overrideWithValue(_FakeNode()),
          logTailerFactoryProvider.overrideWithValue(
            (path) => throw UnimplementedError(),
          ),
          tunnelLinkProvider.overrideWith(
            () => _FakeTunnelLinkNotifier(const TunnelLinkState()),
          ),
          nodeManagerProvider.overrideWith(
            () => _FakeNodeManagerNotifier(const NodeState()),
          ),
          // 用固定版本号验证页面接线；真实数据源（随包资源）由上一条用例覆盖
          appVersionProvider.overrideWithValue(const AsyncValue.data('9.9.9')),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await _scrollUntilBuilt(tester, find.text('手势与使用技巧'));
    await tester.pump();
    expect(find.text('v9.9.9 · OpenList 云端音视频播放器'), findsOneWidget);
    await _closePage(tester);
  });
}
