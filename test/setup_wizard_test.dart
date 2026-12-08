/// 初始配置向导测试：规则纯函数（何时需要 / 步骤序列 / 站点校验）、根部闸门 SetupGate
/// （已有配置直接进启动时序、向导完成或跳过后才发车）与向导交互
/// （站点校验与测试连接、内网穿透开关与校验、外观即时落盘、返回键、大字号布局）。
///
/// 所有组件用例里的 playbackProvider 一被构造就抛错：向导阶段 MediaKit 尚未初始化，
/// 任何提前构造播放内核的路径都必须在这里现形。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openlistplayer/core/connection/node_manager.dart';
import 'package:openlistplayer/core/connection/tunnel_link.dart';
import 'package:openlistplayer/core/models.dart';
import 'package:openlistplayer/core/openp2p_settings.dart';
import 'package:openlistplayer/core/setup_wizard.dart';
import 'package:openlistplayer/data/settings_service.dart';
import 'package:openlistplayer/providers.dart';
import 'package:openlistplayer/ui/boot_splash.dart';
import 'package:openlistplayer/ui/icons.dart';
import 'package:openlistplayer/ui/setup_wizard.dart';
import 'package:openp2p_android/openp2p_android.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _url = 'http://192.168.2.29:5244';
const _token = '1234567890123456789';

final _urlField = find.widgetWithText(TextField, 'OpenList 地址');
final _tokenField = find.widgetWithText(TextField, 'OpenP2P Token');
final _nextButton = find.widgetWithText(FilledButton, '下一步');
final _finishButton = find.widgetWithText(FilledButton, '完成配置');

/// 可记录调用的假节点：向导只用它生成默认节点名。
class _FakeNode implements OpenP2PNode {
  int suggestCalls = 0;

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
  Future<String> suggestNodeName({String seed = ''}) async {
    suggestCalls++;
    return 'Model-ABCD';
  }
}

/// 固定状态的假隧道（启动页会订阅它，这里不跑真实链路）。
class _FakeTunnelLinkNotifier extends TunnelLinkNotifier {
  @override
  TunnelLinkState build() => const TunnelLinkState();
}

/// 固定状态的假节点 Notifier。
class _FakeNodeManagerNotifier extends NodeManagerNotifier {
  @override
  NodeState build() => const NodeState();
}

/// 闸门夹具：真实设置持久化 + 假节点 / 隧道，记录启动时序与通知权限的调用。
class _Harness {
  _Harness(this.prefs, this.node);

  final SharedPreferences prefs;
  final _FakeNode node;
  late final ProviderContainer container;

  int bootCalls = 0;
  int playbackBuilds = 0;
  int permissionRequests = 0;

  /// 发车那一刻读到的配置（验证「按向导填好的配置发车」）。
  String? bootSawSite;
  bool? bootSawTunnelActive;
}

Future<_Harness> _harness({
  bool tunnelSupported = true,
  Map<String, Object> initialPrefs = const {},
}) async {
  SharedPreferences.setMockInitialValues(initialPrefs);
  final h = _Harness(await SharedPreferences.getInstance(), _FakeNode());
  // 开启内网穿透时保存前会请求通知权限（MainActivity 的 olp/system 通道）
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('olp/system'), (call) async {
    h.permissionRequests++;
    return true;
  });
  h.container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(h.prefs),
      settingsServiceProvider.overrideWithValue(SettingsService(h.prefs)),
      openP2pSupportedProvider.overrideWithValue(tunnelSupported),
      openP2PNodeProvider.overrideWithValue(h.node),
      tunnelLinkProvider.overrideWith(_FakeTunnelLinkNotifier.new),
      nodeManagerProvider.overrideWith(_FakeNodeManagerNotifier.new),
      playbackProvider.overrideWith((_) {
        h.playbackBuilds++;
        throw StateError('向导阶段不得构造播放内核（MediaKit 尚未初始化）');
      }),
    ],
  );
  addTearDown(h.container.dispose);
  return h;
}

Future<void> _pumpGate(WidgetTester tester, _Harness h, {required bool requireSetup}) =>
    tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.container,
        child: SetupGate(
          requireSetup: requireSetup,
          startBoot: () async {
            h.bootCalls++;
            final s = h.container.read(settingsProvider);
            h.bootSawSite = s.site?.baseUrl;
            h.bootSawTunnelActive = s.openP2p.isActive;
          },
          child: const MaterialApp(home: Scaffold(body: Text('the-app'))),
        ),
      ),
    );

/// 手机视口（360×800 逻辑像素）。
Future<void> _usePhoneSize(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

/// 走完步骤切换 / 表单展开 / 向导淡出这些过渡动画。
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

bool _enabled(WidgetTester tester, Finder finder) =>
    tester.widget<FilledButton>(finder).onPressed != null;

Future<void> _tapNext(WidgetTester tester) async {
  await tester.tap(_nextButton);
  await _settle(tester);
}

/// 从欢迎页走到指定步；站点地址默认填 [_url]，内网穿透保持「局域网直连」。
Future<void> _walkTo(WidgetTester tester, SetupStep target) async {
  await tester.tap(find.text('开始配置'));
  await _settle(tester);
  if (target == SetupStep.site) return;
  await tester.enterText(_urlField, _url);
  await tester.pump();
  await _tapNext(tester);
  if (target == SetupStep.tunnel) return;
  await _tapNext(tester);
}

/// 「完成配置」→ 等落盘与向导淡出 → 断言已进入启动页。
Future<void> _finishAndExpectSplash(WidgetTester tester) async {
  await tester.tap(_finishButton);
  await _settle(tester);
  expect(find.byType(SetupWizard), findsNothing);
  expect(find.byType(BootSplash), findsOneWidget);
}

void main() {
  group('向导规则（纯函数）', () {
    test('needsSetupWizard：未配置站点才需要向导', () {
      expect(needsSetupWizard(null), isTrue);
      expect(needsSetupWizard(const SiteConfig(baseUrl: _url)), isFalse);
    });

    test('setupSteps：Android 含内网穿透，iOS 跳过；站点在前、外观收尾', () {
      expect(setupSteps(tunnelSupported: true), [
        SetupStep.site,
        SetupStep.tunnel,
        SetupStep.appearance,
      ]);
      expect(setupSteps(tunnelSupported: false), [SetupStep.site, SetupStep.appearance]);
    });

    test('setupSiteError：必填、格式校验、合法地址放行', () {
      expect(setupSiteError(''), '请填写 OpenList 地址');
      expect(setupSiteError('   '), '请填写 OpenList 地址');
      expect(setupSiteError('192.168.2.29:5244'), contains('地址格式无效'));
      expect(setupSiteError('ftp://example.com'), contains('地址格式无效'));
      expect(setupSiteError(_url), isNull);
      // 与站点地址同一套规整：去末尾斜杠与 #fragment、补协议大小写
      expect(setupSiteError('  HTTPS://Example.com/alist/#/login '), isNull);
    });
  });

  group('SetupGate 与初始配置向导', () {
    testWidgets('已有配置：不出现向导，直接进入启动时序', (tester) async {
      await _usePhoneSize(tester);
      final h = await _harness(initialPrefs: {'site.url': _url});
      await _pumpGate(tester, h, requireSetup: false);
      await tester.pump();

      expect(find.byType(SetupWizard), findsNothing);
      expect(find.byType(BootSplash), findsOneWidget);
      expect(h.bootCalls, 1);
      expect(h.playbackBuilds, 0);
      await _unmount(tester);
    });

    testWidgets('全新安装：先出现欢迎页，向导交接前不发车、不碰播放内核', (tester) async {
      await _usePhoneSize(tester);
      final h = await _harness();
      await _pumpGate(tester, h, requireSetup: true);
      await tester.pump();

      expect(find.byType(SetupWizard), findsOneWidget);
      expect(find.byType(YunxuLogoMark), findsOneWidget);
      expect(find.text('云序'), findsOneWidget);
      expect(find.text('开始配置'), findsOneWidget);
      expect(find.text('稍后在设置中配置'), findsOneWidget);
      // 欢迎页按平台预览真实步骤
      expect(find.text('只需 3 步，把家里的网盘接进来'), findsOneWidget);
      expect(find.text('连接站点'), findsOneWidget);
      expect(find.text('内网穿透'), findsOneWidget);
      expect(find.text('选择外观'), findsOneWidget);
      // 配置好之前不进启动页、不发车
      expect(find.byType(BootSplash), findsNothing);
      expect(h.bootCalls, 0);
      expect(h.playbackBuilds, 0);
      await _unmount(tester);
    });

    testWidgets('iOS：没有内网穿透步骤，共 2 步', (tester) async {
      await _usePhoneSize(tester);
      final h = await _harness(tunnelSupported: false);
      await _pumpGate(tester, h, requireSetup: true);
      await tester.pump();
      expect(find.text('只需 2 步，把家里的网盘接进来'), findsOneWidget);
      expect(find.text('内网穿透'), findsNothing);

      await _walkTo(tester, SetupStep.site);
      expect(find.text('1 / 2'), findsOneWidget);
      await tester.enterText(_urlField, _url);
      await tester.pump();
      await _tapNext(tester);
      // 地址之后直接是外观
      expect(find.text('2 / 2'), findsOneWidget);
      expect(find.text('浅色'), findsOneWidget);
      expect(find.text('深色'), findsOneWidget);
      expect(find.text('跟随系统'), findsOneWidget);
      expect(find.text('局域网直连'), findsNothing);
      expect(h.bootCalls, 0);
      await _unmount(tester);
    });

    testWidgets('跳过：什么都不落盘，直接进入启动页', (tester) async {
      await _usePhoneSize(tester);
      final h = await _harness();
      await _pumpGate(tester, h, requireSetup: true);
      await tester.pump();

      await tester.tap(find.text('稍后在设置中配置'));
      await _settle(tester);

      expect(h.bootCalls, 1);
      expect(h.bootSawSite, isNull);
      expect(h.prefs.getString('site.url'), isNull);
      expect(h.permissionRequests, 0);
      expect(find.byType(SetupWizard), findsNothing);
      expect(find.byType(BootSplash), findsOneWidget);
      expect(find.byType(YunxuLogoMark), findsOneWidget);
      expect(h.playbackBuilds, 0);
      await _unmount(tester);
    });

    testWidgets('站点步骤：地址非法不能前进并即时提示，合法后才能下一步', (tester) async {
      await _usePhoneSize(tester);
      final h = await _harness();
      await _pumpGate(tester, h, requireSetup: true);
      await tester.pump();
      await _walkTo(tester, SetupStep.site);

      expect(find.text('1 / 3'), findsOneWidget);
      // 空着：按钮置灰但不弹错误催人
      expect(_enabled(tester, _nextButton), isFalse);
      expect(find.text('请填写 OpenList 地址'), findsNothing);
      // 格式不对：即时提示
      await tester.enterText(_urlField, 'not-a-url');
      await tester.pump();
      expect(_enabled(tester, _nextButton), isFalse);
      expect(find.textContaining('地址格式无效'), findsOneWidget);
      // 合法：提示消失、可前进
      await tester.enterText(_urlField, _url);
      await tester.pump();
      expect(find.textContaining('地址格式无效'), findsNothing);
      expect(_enabled(tester, _nextButton), isTrue);
      await _unmount(tester);
    });

    testWidgets('站点步骤：测试连接失败如实展示，但不阻塞下一步', (tester) async {
      await _usePhoneSize(tester);
      final h = await _harness();
      await _pumpGate(tester, h, requireSetup: true);
      await tester.pump();
      await _walkTo(tester, SetupStep.site);
      await tester.enterText(_urlField, _url);
      await tester.pump();

      // 组件测试里 HTTP 一律返回 400：走真实 Dio 链路的失败分支
      await tester.runAsync(() async {
        await tester.tap(find.text('测试连接'));
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await tester.pump();
      await tester.pump();

      expect(find.textContaining('连接失败：'), findsOneWidget);
      expect(find.textContaining('测试不通过也可以先继续'), findsOneWidget);
      expect(_enabled(tester, _nextButton), isTrue);
      // 改了地址，上一轮的测试结果作废
      await tester.enterText(_urlField, 'http://192.168.2.30:5244');
      await tester.pump();
      expect(find.textContaining('连接失败：'), findsNothing);
      await _unmount(tester);
    });

    testWidgets('内网穿透：默认局域网直连；选穿透后 token 必填且即时校验', (tester) async {
      await _usePhoneSize(tester);
      final h = await _harness();
      await _pumpGate(tester, h, requireSetup: true);
      await tester.pump();
      await _walkTo(tester, SetupStep.tunnel);

      expect(find.text('2 / 3'), findsOneWidget);
      expect(find.text('局域网直连'), findsOneWidget);
      expect(find.text('OpenP2P 内网穿透'), findsOneWidget);
      // 未启用：表单不出现，直接可以下一步
      expect(find.text('OpenP2P Token'), findsNothing);
      expect(_enabled(tester, _nextButton), isTrue);

      await tester.tap(find.text('OpenP2P 内网穿透'));
      await _settle(tester);
      expect(find.text('OpenP2P Token'), findsOneWidget);
      expect(find.text('本机节点名（留空自动生成）'), findsOneWidget);
      expect(find.text('家里节点名'), findsOneWidget);
      // token 没填：给出人话提示，不能前进
      expect(_enabled(tester, _nextButton), isFalse);
      expect(find.text('请填写 OpenP2P Token'), findsOneWidget);
      // token 非法：逐项校验提示
      await tester.enterText(_tokenField, 'abc');
      await tester.pump();
      expect(find.text('token 必须是不超过 uint64 的十进制数字串'), findsOneWidget);
      expect(_enabled(tester, _nextButton), isFalse);
      // token 合法、节点名留空（提交时自动生成）：可以前进
      await tester.enterText(_tokenField, _token);
      await tester.pump();
      expect(find.text('token 必须是不超过 uint64 的十进制数字串'), findsNothing);
      expect(_enabled(tester, _nextButton), isTrue);
      expect(h.node.suggestCalls, 0);
      expect(h.prefs.getBool('openp2p.enabled'), isNull); // 最后一步才落盘
      await _unmount(tester);
    });

    testWidgets('完成（内网穿透）：站点与穿透一起落盘，节点名自动生成，之后才按新配置发车',
        (tester) async {
      await _usePhoneSize(tester);
      final h = await _harness();
      await _pumpGate(tester, h, requireSetup: true);
      await tester.pump();
      await _walkTo(tester, SetupStep.tunnel);
      await tester.tap(find.text('OpenP2P 内网穿透'));
      await _settle(tester);
      await tester.enterText(_tokenField, _token);
      await tester.pump();
      await _tapNext(tester);
      expect(find.text('3 / 3'), findsOneWidget);
      expect(h.bootCalls, 0);

      await _finishAndExpectSplash(tester);

      expect(h.prefs.getString('site.url'), _url);
      expect(h.prefs.getBool('openp2p.enabled'), isTrue);
      expect(h.prefs.getString('openp2p.token'), _token);
      expect(h.prefs.getString('openp2p.node_name'), 'Model-ABCD');
      expect(h.prefs.getString('openp2p.peer_node'), OpenP2pSettings.defaultPeerNode);
      expect(h.node.suggestCalls, 1);
      // 开启穿透：保存前请求过通知权限（Android 13+ 前台服务通知）
      expect(h.permissionRequests, 1);
      // 发车发生在落盘之后，读到的是向导填好的配置
      expect(h.bootCalls, 1);
      expect(h.bootSawSite, _url);
      expect(h.bootSawTunnelActive, isTrue);
      expect(h.playbackBuilds, 0);
      await _unmount(tester);
    });

    testWidgets('完成（局域网直连）：不请求通知权限、不生成节点名，穿透保持关闭', (tester) async {
      await _usePhoneSize(tester);
      final h = await _harness();
      await _pumpGate(tester, h, requireSetup: true);
      await tester.pump();
      await _walkTo(tester, SetupStep.appearance);
      await _finishAndExpectSplash(tester);

      expect(h.prefs.getString('site.url'), _url);
      expect(h.prefs.getBool('openp2p.enabled'), isFalse);
      expect(h.node.suggestCalls, 0);
      expect(h.permissionRequests, 0);
      expect(h.bootSawTunnelActive, isFalse);
      expect(h.bootCalls, 1);
      expect(h.playbackBuilds, 0);
      await _unmount(tester);
    });

    testWidgets('外观：选择即时落盘并给向导换肤，启动页沿用该主题', (tester) async {
      await _usePhoneSize(tester);
      final h = await _harness();
      await _pumpGate(tester, h, requireSetup: true);
      await tester.pump();
      await _walkTo(tester, SetupStep.appearance);

      Brightness wizardBrightness() =>
          Theme.of(tester.element(find.byType(SetupWizard))).brightness;
      expect(wizardBrightness(), Brightness.light);
      expect(h.prefs.getString('ui.theme_mode'), isNull);

      await tester.tap(find.text('深色'));
      // 落盘是即时的；MaterialApp 换肤经 AnimatedTheme 过渡，补完动画再取主题
      await tester.pump();
      expect(h.prefs.getString('ui.theme_mode'), 'dark');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(wizardBrightness(), Brightness.dark);

      await _finishAndExpectSplash(tester);
      // 启动页拿到的是向导里选的主题，交接时两边同底色
      expect(Theme.of(tester.element(find.byType(BootSplash))).brightness, Brightness.dark);
      expect(h.prefs.getString('site.url'), _url);
      await _unmount(tester);
    });

    testWidgets('上一步与返回键逐级回退；第 1 步不再回退，表单内容保留', (tester) async {
      await _usePhoneSize(tester);
      final h = await _harness();
      await _pumpGate(tester, h, requireSetup: true);
      await tester.pump();
      await _walkTo(tester, SetupStep.tunnel);
      expect(find.text('上一步'), findsOneWidget);

      await _tapNext(tester);
      // 系统返回键：回到内网穿透
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.text('2 / 3'), findsOneWidget);

      // 「上一步」按钮：回到站点，之前填的地址还在；第 1 步没有上一步
      await tester.tap(find.text('上一步'));
      await _settle(tester);
      expect(find.text('1 / 3'), findsOneWidget);
      expect(find.text('上一步'), findsNothing);
      expect(tester.widget<TextField>(_urlField).controller?.text, _url);

      // 第 1 步再按返回键：交给系统，向导页不变
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.byType(SetupWizard), findsOneWidget);
      expect(find.text('1 / 3'), findsOneWidget);
      expect(h.bootCalls, 0);
      await _unmount(tester);
    });

    testWidgets('禁动效：完成后不淡出，直接切到启动页', (tester) async {
      await _usePhoneSize(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final h = await _harness();
      await _pumpGate(tester, h, requireSetup: true);
      await tester.pump();
      await _walkTo(tester, SetupStep.appearance);

      await tester.tap(_finishButton);
      await tester.pump(); // 只补一帧：没有淡出过渡

      expect(find.byType(SetupWizard), findsNothing);
      expect(find.byType(BootSplash), findsOneWidget);
      expect(h.bootCalls, 1);
      await _unmount(tester);
    });

    testWidgets('大字号（2x）窄屏：走完全部步骤不溢出、不报错', (tester) async {
      await _usePhoneSize(tester);
      tester.view.physicalSize = const Size(900, 2004); // 300×668 逻辑像素
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = await _harness();
      await _pumpGate(tester, h, requireSetup: true);
      await tester.pump();
      expect(tester.takeException(), isNull);

      await _walkTo(tester, SetupStep.tunnel);
      expect(tester.takeException(), isNull);
      // 2x 字号下选项落到首屏之下：正文可滚动，先滚到可见再点
      await tester.ensureVisible(find.text('OpenP2P 内网穿透'));
      await tester.pump();
      await tester.tap(find.text('OpenP2P 内网穿透'));
      await _settle(tester);
      await tester.enterText(_tokenField, _token);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await _tapNext(tester);
      await tester.pump();
      await tester.ensureVisible(find.text('深色'));
      await tester.pump();
      await tester.tap(find.text('深色'));
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(_finishButton);
      await tester.pump();
      await tester.tap(_finishButton);
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(h.bootCalls, 1);
      expect(h.prefs.getString('ui.theme_mode'), 'dark');
      await _unmount(tester);
    });
  });

  test('AppSettingsNotifier.applySetup：站点与穿透一起落盘，不经 setSite 触碰播放内核', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var playbackTouched = false;
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        settingsServiceProvider.overrideWithValue(SettingsService(prefs)),
        playbackProvider.overrideWith((_) {
          playbackTouched = true;
          throw StateError('applySetup 不得构造播放内核');
        }),
      ],
    );
    addTearDown(container.dispose);

    await container
        .read(settingsProvider.notifier)
        .applySetup(
          site: const SiteConfig(baseUrl: _url, name: '家里的网盘'),
          openP2p: const OpenP2pSettings(
            enabled: true,
            token: _token,
            nodeName: 'Model-ABCD',
          ),
        );

    final s = container.read(settingsProvider);
    expect(playbackTouched, isFalse);
    expect(s.site?.baseUrl, _url);
    expect(s.site?.name, '家里的网盘');
    expect(s.openP2p.isActive, isTrue);
    // 真实落盘：重新读取一致
    final reloaded = SettingsService(prefs).load();
    expect(reloaded.site?.baseUrl, _url);
    expect(reloaded.openP2p.token, _token);
  });
}
