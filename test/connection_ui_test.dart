/// 内网穿透 UI 组件测试：首页隧道横幅（阶段 stepper / 连通确认 / 停滞安抚）、
/// AppBar 状态胶囊四态、重连入口、设置页 OpenP2P 卡片交互与持久化。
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

/// 固定状态的隧道链路假 Notifier（记录重连入口的调用）。
class _FakeTunnelLinkNotifier extends TunnelLinkNotifier {
  _FakeTunnelLinkNotifier(this.initial);

  final TunnelLinkState initial;
  int refreshCalls = 0;

  @override
  TunnelLinkState build() => initial;

  @override
  void refreshNow() => refreshCalls++;
}

/// 固定状态的节点假 Notifier（记录重连入口的调用）。
class _FakeNodeManagerNotifier extends NodeManagerNotifier {
  _FakeNodeManagerNotifier(this.initial);

  final NodeState initial;
  int resumedCalls = 0;

  @override
  NodeState build() => initial;

  @override
  Future<void> onAppResumed() async => resumedCalls++;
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

  testWidgets('隧道建立中：横幅显示阶段 stepper 与胶囊旋转弧，不出现重连按钮', (tester) async {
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
    final tunnel = _FakeTunnelLinkNotifier(
      const TunnelLinkState(
        phase: TunnelPhase.connecting,
        detail: '正在建立内网穿透…（冷启动打洞约 10~25 秒）',
      ),
    );
    final node = _FakeNodeManagerNotifier(const NodeState(running: true));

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

    expect(find.text('正在建立内网穿透…'), findsOneWidget);
    expect(find.textContaining('10~25 秒'), findsOneWidget);
    // 四步阶段标签（M7 stepper，由节点事件真实驱动）
    expect(find.text('启动节点'), findsOneWidget);
    expect(find.text('节点登录'), findsOneWidget);
    expect(find.text('建立隧道'), findsOneWidget);
    expect(find.text('验证连通'), findsOneWidget);
    expect(find.text('重新连接'), findsNothing);
    // AppBar 胶囊连接中态：陶土旋转弧（不再是误绿的静态点）
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('隧道断开：横幅给出原因并提供重连入口，点击触发节点重启与立刻重探', (tester) async {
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

    expect(find.text('内网穿透未连通'), findsOneWidget);
    // 节点侧错误优先展示
    expect(find.textContaining('App 不在前台'), findsOneWidget);
    expect(find.text('重新连接'), findsOneWidget);

    await tester.tap(find.text('重新连接'));
    await tester.pump();
    expect(node.resumedCalls, 1);
    expect(tunnel.refreshCalls, 1);
    await _closePage(tester);
  });

  testWidgets('未启用内网穿透时不显示横幅；隧道在线时也不显示', (tester) async {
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
          tunnelLinkProvider.overrideWith(
            () => _FakeTunnelLinkNotifier(const TunnelLinkState(phase: TunnelPhase.offline)),
          ),
          nodeManagerProvider.overrideWith(
            () => _FakeNodeManagerNotifier(const NodeState()),
          ),
        ],
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // 未启用：即使隧道 offline 也不出横幅
    expect(find.text('内网穿透未连通'), findsNothing);
    // 直连模式：胶囊退化为中性点——无微声波、无旋转弧、无延迟数字
    expect(find.byType(PlayingWaveBars), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('测试站'), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('隧道连通：横幅转绿色确认态显示延迟，2 秒后自动收起', (tester) async {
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
    expect(find.text('正在建立内网穿透…'), findsOneWidget);

    // 连通：绿色确认态 + 延迟 + 打勾 stepper，连接中横幅退场
    tunnel.emit(const TunnelLinkState(phase: TunnelPhase.online, latencyMs: 12));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('正在建立内网穿透…'), findsNothing);
    expect(find.text('内网穿透已连通'), findsOneWidget);
    expect(find.text('隧道已就绪 · 延迟 12ms'), findsOneWidget);
    // AppBar 胶囊在线态：微声波 + 延迟拼进站点名
    expect(find.byType(PlayingWaveBars), findsOneWidget);
    expect(find.text('测试站 · 12ms'), findsOneWidget);

    // 2 秒停留结束后平滑收起（补帧等淡出与高度动画走完并移除旧子树）
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.text('内网穿透已连通'), findsNothing);
    await _closePage(tester);
  });

  testWidgets('挂载时隧道已在线：不闪确认横幅，胶囊直接显示在线态', (tester) async {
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
          tunnelLinkProvider.overrideWith(
            () => _FakeTunnelLinkNotifier(
              const TunnelLinkState(phase: TunnelPhase.online, latencyMs: 12),
            ),
          ),
          nodeManagerProvider.overrideWith(
            () => _FakeNodeManagerNotifier(const NodeState()),
          ),
        ],
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // 热恢复：横幅三态都不出现（在线时唯一指示是 AppBar 胶囊）
    expect(find.text('内网穿透已连通'), findsNothing);
    expect(find.text('正在建立内网穿透…'), findsNothing);
    expect(find.text('内网穿透未连通'), findsNothing);
    expect(find.text('测试站 · 12ms'), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('冷建立期首轮 ping 被拒：offline 相位仍展示 stepper，不出现红色断开卡', (tester) async {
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
    // 节点端口未就绪，首轮 ping 毫秒级被拒 → offline 但从未连通过（建立期）
    final tunnel = _FakeTunnelLinkNotifier(
      const TunnelLinkState(
        phase: TunnelPhase.offline,
        detail: '内网穿透隧道还没通，正在自动重试',
      ),
    );
    final node = _FakeNodeManagerNotifier(const NodeState(running: true));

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

    // 建立期：stepper 继续走，不切红色断开卡
    expect(find.text('正在建立内网穿透…'), findsOneWidget);
    expect(find.text('启动节点'), findsOneWidget);
    expect(find.text('验证连通'), findsOneWidget);
    expect(find.text('内网穿透未连通'), findsNothing);
    expect(find.text('重新连接'), findsNothing);
    // 胶囊按连接中展示（陶土旋转弧，而非红点）
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await _closePage(tester);
  });

  testWidgets('回前台重连：节点后台自停后回到前台，横幅直接走 stepper 而不是红色断开卡', (tester) async {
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

    // 冷启动连通：转绿色确认，停留 2 秒后收起
    link.start();
    await tester.pump();
    await tester.pump();
    expect(find.text('内网穿透已连通'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300)); // 收起的淡出动画播完
    expect(container.read(tunnelLinkProvider).isOnline, isTrue);
    expect(find.text('正在建立内网穿透…'), findsNothing);
    expect(find.text('内网穿透已连通'), findsNothing);

    // 短暂退后台（节点还在）：回前台首轮探测就通，不闪横幅
    link.setActive(false);
    link.setActive(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(container.read(tunnelLinkProvider).isOnline, isTrue);
    expect(find.text('正在建立内网穿透…'), findsNothing);
    expect(find.text('内网穿透已连通'), findsNothing);

    // 退后台久了，节点空闲自停；回前台首轮探测失败（节点还没重启好）
    link.setActive(false);
    reach = false;
    link.setActive(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(container.read(tunnelLinkProvider).phase, TunnelPhase.offline);
    expect(container.read(tunnelLinkProvider).everOnline, isFalse);
    expect(find.text('正在建立内网穿透…'), findsOneWidget);
    expect(find.text('启动节点'), findsOneWidget);
    expect(find.text('内网穿透未连通'), findsNothing);
    expect(find.text('重新连接'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    // 节点起来后连通：转绿色确认
    reach = true;
    link.refreshNow();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(container.read(tunnelLinkProvider).isOnline, isTrue);
    expect(find.text('内网穿透已连通'), findsOneWidget);

    link.setActive(false); // 停掉探测节拍，别给测试留挂起的定时器
    await _closePage(tester);
  });

  testWidgets('阶段停滞超过 30 秒：横幅显示安抚提示', (tester) async {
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
          tunnelLinkProvider.overrideWith(
            () => _FakeTunnelLinkNotifier(
              const TunnelLinkState(phase: TunnelPhase.connecting, detail: '正在建立内网穿透…'),
            ),
          ),
          // 节点在跑但一直没登录：卡在「节点登录」步
          nodeManagerProvider.overrideWith(
            () => _FakeNodeManagerNotifier(const NodeState(running: true)),
          ),
        ],
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('这一步比平时久'), findsNothing);

    await tester.pump(const Duration(seconds: 31));
    expect(find.textContaining('这一步比平时久'), findsOneWidget);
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
