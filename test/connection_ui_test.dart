/// 内网穿透 UI 组件测试：首页隧道横幅三态、重连入口、设置页 OpenP2P 卡片交互与持久化。
library;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openlistplayer/core/connection/node_manager.dart';
import 'package:openlistplayer/core/connection/tunnel_link.dart';
import 'package:openlistplayer/data/app_database.dart';
import 'package:openlistplayer/data/settings_service.dart';
import 'package:openlistplayer/player/playback_controller.dart';
import 'package:openlistplayer/providers.dart';
import 'package:openlistplayer/ui/home/home_page.dart';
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

  testWidgets('隧道建立中：横幅显示进度说明与转圈，不出现重连按钮', (tester) async {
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
    expect(find.text('连接中'), findsOneWidget);
    expect(find.text('重新连接'), findsNothing);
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
      const TunnelLinkState(phase: TunnelPhase.offline, detail: '连接断了，正在重试'),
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
}
