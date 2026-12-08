/// 初始配置向导：全新安装、尚未配置站点时先于启动页运行的 step by step 配置
/// （欢迎 → 连接站点 → 内网穿透（仅 Android）→ 选择外观），以及根部闸门 [SetupGate]。
///
/// 向导只碰设置类 provider（settingsProvider / openP2pSupportedProvider /
/// openP2PNodeProvider），不读播放 / 隧道 / 节点 provider——它们的构建会创建 mpv Player，
/// 而 MediaKit 要到随后的启动时序里才就绪。配置在最后一步一次性落盘，完成或跳过后
/// 才挂载 [BootGate] 进入启动时序（节点与隧道在启动页里建立）。
/// 何时需要向导、步骤序列、站点校验等规则是 `core/setup_wizard.dart` 的纯函数。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/error_messages.dart';
import '../core/models.dart';
import '../core/openlist_client.dart';
import '../core/openp2p_settings.dart';
import '../core/setup_wizard.dart';
import '../data/system_permissions.dart';
import '../providers.dart';
import 'app_theme.dart';
import 'boot_splash.dart';
import 'icons.dart';
import 'player/audio_theme.dart';
import 'widgets.dart';

/// 根部初始配置闸门：[requireSetup] 为真（未配置站点）时先盖着初始配置向导，
/// 完成或跳过后才挂载 [BootGate] 并调用 [startBoot] 进入启动时序——配置好了再进启动页。
/// 否则直接进入启动时序，已有配置的冷启动行为不变。
class SetupGate extends ConsumerStatefulWidget {
  const SetupGate({
    super.key,
    required this.requireSetup,
    required this.startBoot,
    required this.child,
  });

  /// 是否需要先走配置向导。
  final bool requireSetup;

  /// 冷启动引导（`bootSequence`）。向导完成后才调用，届时按填好的配置决定是否等隧道。
  final Future<void> Function() startBoot;

  /// 真正的 App（启动页淡出后露出）。
  final Widget child;

  @override
  ConsumerState<SetupGate> createState() => _SetupGateState();
}

class _SetupGateState extends ConsumerState<SetupGate>
    with SingleTickerProviderStateMixin {
  /// 向导退场时长：盖在启动页上淡出，露出正在做品牌动画入场的启动页。
  static const _wizardExit = Duration(milliseconds: 240);

  /// 向导子树的稳定 Key：交接时它从 Stack 的首项挪到启动页之上，靠 Key 保住 Element
  /// （否则向导会被重建，淡出期间闪回欢迎页）。
  static const _wizardKey = ValueKey('setup-wizard');

  /// 启动时序的就绪信号；非空即表示已进入启动页阶段。
  Future<void>? _boot;
  late final AnimationController _wizardFade;
  late final Animation<double> _wizardOpacity;
  bool _wizardGone = false;

  @override
  void initState() {
    super.initState();
    _wizardFade = AnimationController(vsync: this, duration: _wizardExit);
    // 控制器从 0 走到 1，向导透明度从 1（不透明）走到 0
    _wizardOpacity = Tween<double>(begin: 1, end: 0)
        .animate(CurvedAnimation(parent: _wizardFade, curve: Curves.easeInCubic));
    if (!widget.requireSetup) _boot = widget.startBoot();
  }

  @override
  void dispose() {
    _wizardFade.dispose();
    super.dispose();
  }

  /// 向导完成 / 跳过后的交接：启动页挂到向导下面发车，向导同步淡出。
  void _handOff({required bool reducedMotion}) {
    if (_boot != null) return;
    setState(() {
      _boot = widget.startBoot();
      // 禁动效：不淡出，直接切到启动页
      if (reducedMotion) _wizardGone = true;
    });
    if (reducedMotion) return;
    _wizardFade.forward().whenComplete(() {
      if (mounted) setState(() => _wizardGone = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final themePreference = ref.watch(settingsProvider.select((s) => s.themePreference));
    final boot = _boot;
    if (!widget.requireSetup) {
      return BootGate(
        ready: boot!,
        themePreference: themePreference,
        child: widget.child,
      );
    }
    final themeMode = switch (themePreference) {
      AppThemePreference.light => ThemeMode.light,
      AppThemePreference.dark => ThemeMode.dark,
      AppThemePreference.system => ThemeMode.system,
    };
    return Stack(
      textDirection: TextDirection.ltr,
      children: [
        if (boot != null)
          BootGate(
            ready: boot,
            themePreference: themePreference,
            child: widget.child,
          ),
        if (!_wizardGone)
          KeyedSubtree(
            key: _wizardKey,
            child: IgnorePointer(
              // 交接后启动时序已在向导下面发车，向导只负责淡出，不再响应点击
              ignoring: boot != null,
              child: FadeTransition(
                opacity: _wizardOpacity,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: AppTheme.light,
                  darkTheme: AppTheme.dark,
                  themeMode: themeMode,
                  home: SetupWizard(
                    tunnelSupported: ref.watch(openP2pSupportedProvider),
                    onDone: _handOff,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 初始配置向导页：欢迎 → 连接站点 → 内网穿透（仅 Android）→ 选择外观。
class SetupWizard extends ConsumerStatefulWidget {
  const SetupWizard({
    super.key,
    required this.tunnelSupported,
    required this.onDone,
  });

  /// 平台是否带内嵌 OpenP2P 节点（Android）；不支持时没有内网穿透步骤。
  final bool tunnelSupported;

  /// 完成 / 跳过后交给启动时序。`reducedMotion` 由向导内给出：闸门在 MaterialApp
  /// 之上，那一层读不到 MediaQuery。
  final void Function({required bool reducedMotion}) onDone;

  @override
  ConsumerState<SetupWizard> createState() => _SetupWizardState();
}

class _SetupWizardState extends ConsumerState<SetupWizard> {
  /// 底部主按钮统一高度，步骤间切换时操作区不跳。
  static const _ctaStyle = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size.fromHeight(50)),
  );

  late final List<SetupStep> _steps = setupSteps(tunnelSupported: widget.tunnelSupported);

  /// 当前页：0 = 欢迎，1..n 对应 [_steps]。
  int _index = 0;

  late final TextEditingController _nameCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _tokenCtrl;
  late final TextEditingController _nodeNameCtrl;
  late final TextEditingController _peerNodeCtrl;

  late bool _tunnelEnabled;
  bool _obscureToken = true;
  bool _testing = false;
  String? _testResult;
  bool _testOk = false;
  bool _committing = false;
  String? _commitError;

  OpenP2pSettings get _current => ref.read(settingsProvider).openP2p;

  @override
  void initState() {
    super.initState();
    // 沿用已有设置作初值（全新安装时都是默认值）；表单改动在最后一步才落盘
    final openP2p = _current;
    _nameCtrl = TextEditingController();
    _urlCtrl = TextEditingController();
    _tokenCtrl = TextEditingController(text: openP2p.token);
    _nodeNameCtrl = TextEditingController(text: openP2p.nodeName);
    _peerNodeCtrl = TextEditingController(text: openP2p.peerNode);
    _tunnelEnabled = openP2p.enabled;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    _nodeNameCtrl.dispose();
    _peerNodeCtrl.dispose();
    super.dispose();
  }

  bool get _onWelcome => _index == 0;
  bool get _isLast => _index == _steps.length;
  SetupStep get _step => _steps[_index - 1];

  /// 表单对应的 OpenP2P 配置；端口与共享带宽沿用现有值（向导不暴露这些高级项）。
  OpenP2pSettings _draft() {
    final cur = _current;
    return OpenP2pSettings(
      enabled: _tunnelEnabled,
      token: OpenP2pSettings.normalizeToken(_tokenCtrl.text),
      nodeName: _nodeNameCtrl.text.trim(),
      peerNode: _peerNodeCtrl.text.trim(),
      localPort: cur.localPort,
      remotePort: cur.remotePort,
      shareBandwidthMbps: cur.shareBandwidthMbps,
    );
  }

  /// 本机节点名留空合法（提交时自动生成），其余按完整校验。
  List<String> _tunnelErrors() => _draft().validationErrors(allowEmptyNodeName: true);

  /// 当前页能否前进。
  bool get _canAdvance => switch (_step) {
        SetupStep.site => setupSiteError(_urlCtrl.text) == null,
        SetupStep.tunnel => _tunnelErrors().isEmpty,
        SetupStep.appearance => true,
      };

  /// 输入变化后重算「能否前进」与即时校验提示。
  void _refresh(String _) => setState(() {});

  void _go(int index) {
    if (_committing || index < 0 || index > _steps.length) return;
    // 收起键盘：下一页的输入框不自动聚焦，避免小屏上一进来就被键盘盖住
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _index = index);
  }

  void _next() {
    if (!_canAdvance || _committing) return;
    if (_isLast) {
      unawaited(_finish());
      return;
    }
    _go(_index + 1);
  }

  /// 跳过：什么都不落盘直接进入启动时序（App 里仍可经「去设置」配置）。
  void _skip() {
    if (_committing) return;
    widget.onDone(reducedMotion: isReducedMotion(context));
  }

  /// 完成：站点与内网穿透一起落盘，然后交给启动时序。
  Future<void> _finish() async {
    final url = SiteConfig.tryNormalizeUrl(_urlCtrl.text);
    // 「完成配置」只在站点合法时可用，这里只是兜底
    if (url == null || _committing) return;
    final name = _nameCtrl.text.trim();
    setState(() {
      _committing = true;
      _commitError = null;
    });
    try {
      var openP2p = _draft();
      if (openP2p.enabled && openP2p.nodeName.trim().isEmpty) {
        // 本机节点名为空时用「设备型号-4 位随机」生成一个合法默认值
        final nodeName = (await ref.read(openP2PNodeProvider).suggestNodeName()).trim();
        openP2p = openP2p.copyWith(nodeName: nodeName);
      }
      if (openP2p.enabled) await SystemPermissions.requestNotifications();
      await ref
          .read(settingsProvider.notifier)
          .applySetup(site: SiteConfig(baseUrl: url, name: name), openP2p: openP2p);
      if (!mounted) return;
      widget.onDone(reducedMotion: isReducedMotion(context));
    } catch (e) {
      // 落盘失败不能把用户锁死在向导里：留在当前页提示，可重试或跳过
      if (!mounted) return;
      setState(() {
        _committing = false;
        _commitError = '配置没能保存（$e），请重试';
      });
    }
  }

  Future<void> _testConnection() async {
    final normalized = SiteConfig.tryNormalizeUrl(_urlCtrl.text);
    if (normalized == null || _testing) return;
    final site = SiteConfig(baseUrl: normalized);
    setState(() {
      _testing = true;
      _testResult = null;
      _testOk = false;
    });
    // 临时客户端：向导阶段不读 apiProvider（它属于启动后的 App）
    final client = OpenListClient(site: site);
    try {
      final n = await client.testConnection();
      if (!mounted) return;
      setState(() {
        _testResult = '连接成功，根目录 $n 个条目';
        _testOk = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testResult = '连接失败：${formatNetworkError(e, site: site)}';
        _testOk = false;
      });
    } finally {
      client.close();
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = isReducedMotion(context);
    return PopScope(
      // 第 1 步再往回没有内容了，交给系统（根路由的默认行为）
      canPop: _index <= 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _go(_index - 1);
      },
      child: Scaffold(
        backgroundColor: AppPalette.bgOf(context),
        body: SafeArea(
          child: Column(
            children: [
              if (!_onWelcome) _StepHeader(index: _index, total: _steps.length),
              Expanded(
                child: AnimatedSwitcher(
                  duration: reduced ? Duration.zero : const Duration(milliseconds: 200),
                  transitionBuilder: _stepTransition,
                  child: KeyedSubtree(key: ValueKey(_index), child: _body()),
                ),
              ),
              _footer(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body() {
    if (_onWelcome) return _welcome();
    return switch (_step) {
      SetupStep.site => _siteStep(),
      SetupStep.tunnel => _tunnelStep(),
      SetupStep.appearance => _appearanceStep(),
    };
  }

  /// 步骤切换：新页自下方轻移淡入（M6 面板入场同款），仅 Transform / Opacity。
  Widget _stepTransition(Widget child, Animation<double> animation) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(begin: const Offset(0, 0.02), end: Offset.zero)
            .animate(curved),
        child: child,
      ),
    );
  }

  Widget _welcome() {
    final context = this.context;
    final ink = AppPalette.inkOf(context);
    final muted = AppPalette.mutedOf(context);
    final sandDeep = AppPalette.sandDeepOf(context);
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: ConstrainedBox(
          // 至少撑满可用高度（矮屏上整体可滚动）
          constraints: BoxConstraints(minHeight: constraints.maxHeight - 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: math.min(56.0, constraints.maxHeight * 0.09)),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 品牌字标组与启动页同款：原生闪屏 → 欢迎页首帧视觉连续
                  const YunxuLogoMark(size: 96),
                  const SizedBox(height: 18),
                  YunxuWordmark(size: 26, color: ink),
                  const SizedBox(height: 12),
                  Text(
                    'OpenList 云端音视频播放器',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: muted),
                  ),
                ],
              ),
              const SizedBox(height: 32),
              Text(
                '只需 ${_steps.length} 步，把家里的网盘接进来',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: ink),
              ),
              const SizedBox(height: 10),
              InsetSectionCard(
                children: [
                  for (var i = 0; i < _steps.length; i++) ...[
                    if (i > 0) Divider(height: 1, indent: 50, color: sandDeep),
                    _StepPreviewRow(number: i + 1, step: _steps[i]),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _siteStep() {
    final context = this.context;
    final error = setupSiteError(_urlCtrl.text);
    // 空着时不催（按钮已置灰，填了再说格式问题）
    final showFormatError = error != null && _urlCtrl.text.trim().isNotEmpty;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
      children: [
        const _StepHeading(step: SetupStep.site, icon: AppIcons.dns),
        const SizedBox(height: 18),
        InsetSectionCard(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _nameCtrl,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: '名称（可选）',
                hintText: '如：家里的网盘',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _urlCtrl,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
              autocorrect: false,
              onChanged: (_) => setState(() {
                // 改了地址：重算能否前进，上一轮的测试结果也作废
                _testResult = null;
              }),
              onSubmitted: (_) => _next(),
              decoration: InputDecoration(
                labelText: 'OpenList 地址',
                hintText: 'http://192.168.2.29:5244',
                isDense: true,
                errorText: showFormatError ? error : null,
                errorMaxLines: 2,
              ),
            ),
            const SizedBox(height: 14),
            // 次级动作不撑满整行，把视觉重量留给底部的「下一步」
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: (_testing || error != null) ? null : _testConnection,
                icon: _testing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(AppIcons.networkCheck, size: 18),
                label: Text(_testing ? '测试中…' : '测试连接'),
              ),
            ),
            if (_testResult != null) ...[
              const SizedBox(height: 10),
              Text(
                _testResult!,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  color: _testOk
                      ? AppPalette.successOf(context)
                      : Theme.of(context).colorScheme.error,
                ),
              ),
              if (!_testOk) ...[
                const SizedBox(height: 4),
                Text(
                  '测试不通过也可以先继续：服务器可能要等下一步配好内网穿透才连得上。',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: AppPalette.mutedOf(context),
                  ),
                ),
              ],
            ],
          ],
        ),
      ],
    );
  }

  Widget _tunnelStep() {
    final context = this.context;
    final reduced = isReducedMotion(context);
    final sandDeep = AppPalette.sandDeepOf(context);
    final errors = _tunnelErrors();
    final errorText = errors.isEmpty ? null : errors.first;
    // 占满整行宽度的零高占位：收起表单时 AnimatedSize 才有宽度可量
    final form = _tunnelEnabled
        ? Padding(
            padding: const EdgeInsets.only(top: 14),
            child: InsetSectionCard(
              padding: const EdgeInsets.all(16),
              children: [
                TextField(
                  controller: _tokenCtrl,
                  keyboardType: TextInputType.number,
                  obscureText: _obscureToken,
                  onChanged: _refresh,
                  decoration: InputDecoration(
                    labelText: 'OpenP2P Token',
                    hintText: '账号级 node token（数字串）',
                    isDense: true,
                    suffixIcon: IconButton(
                      tooltip: _obscureToken ? '显示' : '隐藏',
                      icon: Icon(
                        _obscureToken ? AppIcons.visibility : AppIcons.visibilityOff,
                        size: 18,
                        color: AppPalette.mutedOf(context),
                      ),
                      onPressed: () => setState(() => _obscureToken = !_obscureToken),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _nodeNameCtrl,
                  onChanged: _refresh,
                  decoration: const InputDecoration(
                    labelText: '本机节点名（留空自动生成）',
                    hintText: '8–31 个字符，全网唯一',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _peerNodeCtrl,
                  onChanged: _refresh,
                  decoration: const InputDecoration(
                    labelText: '家里节点名',
                    isDense: true,
                  ),
                ),
                if (errorText != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    // token 还没填时不拿格式报错催人
                    _tokenCtrl.text.trim().isEmpty ? '请填写 OpenP2P Token' : errorText,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          )
        : const SizedBox(width: double.infinity);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
      children: [
        const _StepHeading(step: SetupStep.tunnel, icon: AppIcons.tunnel),
        const SizedBox(height: 18),
        InsetSectionCard(
          children: [
            _ChoiceTile(
              icon: AppIcons.lan,
              title: '局域网直连',
              subtitle: '只在家里的 Wi-Fi 下使用，直接连上一步填的地址',
              selected: !_tunnelEnabled,
              onTap: () => setState(() => _tunnelEnabled = false),
            ),
            Divider(height: 1, indent: 16, color: sandDeep),
            // 标题把拉丁词放在前面：大字号折行时不会剩下孤立的半个括号
            _ChoiceTile(
              icon: AppIcons.cloud,
              title: 'OpenP2P 内网穿透',
              subtitle: '出门在外也能连回家，冷启动建隧道约 10~25 秒',
              selected: _tunnelEnabled,
              onTap: () => setState(() => _tunnelEnabled = true),
            ),
          ],
        ),
        AnimatedSize(
          duration: reduced ? Duration.zero : const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: form,
        ),
      ],
    );
  }

  Widget _appearanceStep() {
    final context = this.context;
    final pref = ref.watch(settingsProvider.select((s) => s.themePreference));
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
      children: [
        const _StepHeading(step: SetupStep.appearance, icon: AppIcons.palette),
        const SizedBox(height: 18),
        // 三张卡等高：大字号下选中的那张标题折行，不会比旁边的高出一截
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final p in const [
                AppThemePreference.light,
                AppThemePreference.dark,
                AppThemePreference.system,
              ]) ...[
                if (p != AppThemePreference.light) const SizedBox(width: 10),
                Expanded(
                  child: _ThemePreviewCard(
                    pref: p,
                    selected: pref == p,
                    // 即时落盘：向导跟着换肤预览，启动页与 App 沿用这一选择
                    onTap: () => ref.read(settingsProvider.notifier).setThemePreference(p),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          '纸感暖陶浅色与夜读暖曜深色；跟随系统则随手机的深浅色自动切换。',
          style: TextStyle(fontSize: 13, height: 1.5, color: AppPalette.mutedOf(context)),
        ),
        if (_commitError != null) ...[
          const SizedBox(height: 14),
          Text(
            _commitError!,
            style: TextStyle(
              fontSize: 13,
              height: 1.45,
              color: Theme.of(context).colorScheme.error,
            ),
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _committing ? null : _skip,
              child: const Text('跳过，直接进入云序'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _footer() {
    final context = this.context;
    if (_onWelcome) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton(
              style: _ctaStyle,
              onPressed: () => _go(1),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('开始配置'),
                  SizedBox(width: 6),
                  Icon(AppIcons.chevronRight, size: 18),
                ],
              ),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: _skip,
              child: Text(
                '稍后在设置中配置',
                style: TextStyle(fontSize: 13, color: AppPalette.mutedOf(context)),
              ),
            ),
          ],
        ),
      );
    }
    // 与欢迎页同一层级：整行主按钮 + 下方的次级文字链，任何字号都不会互相挤压
    final showBack = _index > 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton(
            style: _ctaStyle,
            onPressed: (_canAdvance && !_committing) ? _next : null,
            child: _committing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_isLast ? '完成配置' : '下一步'),
                      if (!_isLast) ...[
                        const SizedBox(width: 6),
                        const Icon(AppIcons.chevronRight, size: 18),
                      ],
                    ],
                  ),
          ),
          if (showBack) ...[
            const SizedBox(height: 4),
            TextButton.icon(
              onPressed: _committing ? null : () => _go(_index - 1),
              icon: const Icon(AppIcons.back, size: 18),
              label: const Text('上一步'),
            ),
          ],
        ],
      ),
    );
  }
}

/// 步骤页抬头：图标 + 标题 + 说明。
class _StepHeading extends StatelessWidget {
  const _StepHeading({required this.step, required this.icon});

  final SetupStep step;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final ink = AppPalette.inkOf(context);
    final muted = AppPalette.mutedOf(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppPalette.accentOf(context).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, size: 22, color: AppPalette.accentTextOf(context)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                step.title,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  height: 1.2,
                  color: ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                step.subtitle,
                style: TextStyle(fontSize: 14, height: 1.5, color: muted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 步骤进度条：「初始配置」+ 步数 + 分段进度（走过=鼠尾草绿，当前=陶土，未到=沙线）。
class _StepHeader extends StatelessWidget {
  const _StepHeader({required this.index, required this.total});

  final int index;
  final int total;

  @override
  Widget build(BuildContext context) {
    final accent = AppPalette.accentOf(context);
    final success = AppPalette.successOf(context);
    final track = AppPalette.sandDeepOf(context);
    final muted = AppPalette.mutedOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '初始配置',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: muted,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              Text(
                '$index / $total',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: muted,
                  fontFeatures: kTabularFigures,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (var i = 1; i <= total; i++) ...[
                if (i > 1) const SizedBox(width: 6),
                Expanded(
                  child: AnimatedContainer(
                    duration: isReducedMotion(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 220),
                    height: 3,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color: i < index ? success : (i == index ? accent : track),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// 欢迎页的步骤预览行：序号角标 + 步骤名 + 一句话说明。
class _StepPreviewRow extends StatelessWidget {
  const _StepPreviewRow({required this.number, required this.step});

  final int number;
  final SetupStep step;

  @override
  Widget build(BuildContext context) {
    final ink = AppPalette.inkOf(context);
    final muted = AppPalette.mutedOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppPalette.sandOf(context),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$number',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: AppPalette.accentTextOf(context),
                fontFeatures: kTabularFigures,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  step.title,
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: ink),
                ),
                const SizedBox(height: 2),
                Text(
                  step.subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, height: 1.4, color: muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 单选行（内网穿透步骤的两种连接方式）。
class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = AppPalette.inkOf(context);
    final muted = AppPalette.mutedOf(context);
    final accent = AppPalette.accentOf(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: [
            Icon(icon, size: 22, color: selected ? accent : muted),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12.5, height: 1.4, color: muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            // 单选指示：选中=陶土环 + 底色内点（与主题 radioTheme 同形）
            AnimatedContainer(
              duration: isReducedMotion(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? accent : AppPalette.taupeOf(context),
                  width: 1.8,
                ),
              ),
              child: selected
                  ? Center(
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Theme.of(context).colorScheme.onPrimary,
                        ),
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// 主题预览卡：用该模式自己的色板画一张迷你界面，选中描边陶土并即时切主题。
class _ThemePreviewCard extends StatelessWidget {
  const _ThemePreviewCard({
    required this.pref,
    required this.selected,
    required this.onTap,
  });

  final AppThemePreference pref;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = AppPalette.inkOf(context);
    final muted = AppPalette.mutedOf(context);
    final accent = AppPalette.accentOf(context);
    final onAccent = Theme.of(context).colorScheme.onPrimary;
    return AnimatedContainer(
      duration: isReducedMotion(context) ? Duration.zero : const Duration(milliseconds: 180),
      decoration: BoxDecoration(
        color: AppPalette.surfaceOf(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: selected ? accent : AppPalette.sandDeepOf(context),
          width: selected ? 1.6 : 1,
        ),
      ),
      // 透明 Material 让水波纹画在卡片自己的底色之上
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Stack(
                    children: [
                      _ThemeThumb(mode: pref),
                      // 选中标记压在缩略图角上，标题行始终只有居中的文字
                      if (selected)
                        Positioned(
                          top: 4,
                          right: 4,
                          child: Container(
                            width: 18,
                            height: 18,
                            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                            child: Icon(AppIcons.check, size: 12, color: onAccent),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  pref.label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? ink : muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 迷你界面缩略图：两行「封面 + 文字线 + 进度」小卡；跟随系统 = 上浅下深各一行。
class _ThemeThumb extends StatelessWidget {
  const _ThemeThumb({required this.mode});

  final AppThemePreference mode;

  /// 每一行用哪套色板（true = 深色）。
  List<bool> get _rows => switch (mode) {
        AppThemePreference.light => const [false, false],
        AppThemePreference.dark => const [true, true],
        AppThemePreference.system => const [false, true],
      };

  @override
  Widget build(BuildContext context) =>
      Column(children: [for (final dark in _rows) _ThemeThumbRow(dark: dark)]);
}

/// 缩略图的一行：直接取该模式的色板（浅色 AudioTone / 深色 AppPalette.dark*），不引入新色值。
class _ThemeThumbRow extends StatelessWidget {
  const _ThemeThumbRow({required this.dark});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    final bg = dark ? AppPalette.darkBg : AudioTone.bg;
    final ink = dark ? AppPalette.darkInk : AudioTone.ink;
    final muted = dark ? AppPalette.darkMuted : AudioTone.muted;
    final accent = dark ? AppPalette.darkAccent : AudioTone.accent;
    final sand = dark ? AppPalette.darkSand : AudioTone.sand;
    return Container(
      color: bg,
      padding: const EdgeInsets.all(7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(color: sand, borderRadius: BorderRadius.circular(6)),
            child: Center(child: Icon(AppIcons.musicNote, size: 14, color: accent)),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  height: 5,
                  decoration: BoxDecoration(
                    color: ink.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(height: 5),
                Container(
                  height: 4,
                  width: 22,
                  decoration: BoxDecoration(color: muted, borderRadius: BorderRadius.circular(2)),
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: 0.62,
                    minHeight: 3,
                    color: accent,
                    backgroundColor: sand,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
