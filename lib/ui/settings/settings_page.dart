/// 设置页（Inset Grouped 分组圆角白卡）：服务器连接、OpenP2P 内网穿透、外观主题（浅色/深色/跟随系统）、浏览与播放、关于云序。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_info.dart';
import '../../core/connection/tunnel_link.dart';
import '../../core/error_messages.dart';
import '../../core/connection/tunnel_stage.dart';
import '../../core/models.dart';
import '../../core/openlist_client.dart';
import '../../core/openp2p_settings.dart';
import '../../data/system_permissions.dart';
import '../../providers.dart';
import '../app_theme.dart';
import '../icons.dart';
import '../widgets.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _urlCtrl;
  String? _testResult;
  bool _testing = false;
  bool _saving = false;

  /// 设置页列表的滚动控制器：重复点击「设置」tab 时滚回顶部。
  final _scrollCtrl = ScrollController();

  /// 站点表单相对已保存的站点有没有改动（有改动才可保存，并在按钮旁标「未保存」）。
  bool get _siteDirty {
    final site = ref.read(settingsProvider).site;
    return _urlCtrl.text != (site?.baseUrl ?? '') || _nameCtrl.text != (site?.name ?? '');
  }

  /// 地址字段的即时校验：空着不报（清空后点「保存」= 清掉站点），填了就得是合法地址。
  static String? _urlError(String raw) {
    final v = raw.trim();
    if (v.isEmpty || SiteConfig.tryNormalizeUrl(v) != null) return null;
    return '地址格式无效，请输入以 http:// 或 https:// 开头的完整地址';
  }

  /// 重复点击「设置」tab：滚回顶部。
  void _scrollToTop() {
    if (!_scrollCtrl.hasClients) return;
    _scrollCtrl.animateTo(
      0,
      duration: isReducedMotion(context) ? Duration.zero : const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void initState() {
    super.initState();
    final site = ref.read(settingsProvider).site;
    _nameCtrl = TextEditingController(text: site?.name ?? '');
    _urlCtrl = TextEditingController(text: site?.baseUrl ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _testConnection() async {
    final raw = _urlCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() => _testResult = '请输入地址');
      return;
    }
    final normalized = SiteConfig.tryNormalizeUrl(raw);
    if (normalized == null) {
      setState(() => _testResult = '地址格式无效，请输入以 http:// 或 https:// 开头的完整地址');
      return;
    }
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final client = OpenListClient(site: SiteConfig(baseUrl: normalized));
    try {
      final n = await client.testConnection();
      if (!mounted) return;
      setState(() => _testResult = '连接成功，根目录 $n 个条目');
    } catch (e) {
      if (!mounted) return;
      setState(() => _testResult = '连接失败：${formatNetworkError(e, site: SiteConfig(baseUrl: normalized))}');
    } finally {
      client.close();
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _saveSite() async {
    if (_saving) return;
    _saving = true;
    try {
      final raw = _urlCtrl.text.trim();
      final name = _nameCtrl.text.trim();
      if (raw.isEmpty) {
        await ref.read(settingsProvider.notifier).setSite(null);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已清空服务器地址')));
        }
        return;
      }
      final normalized = SiteConfig.tryNormalizeUrl(raw);
      if (normalized == null) return; // 地址字段下面已经标着原因
      _urlCtrl.text = normalized;
      await ref.read(settingsProvider.notifier).setSite(
            SiteConfig(baseUrl: normalized, name: name),
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已保存服务器地址')));
      }
    } finally {
      _saving = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<SiteConfig?>(settingsProvider.select((s) => s.site), (prev, next) {
      if (prev == next) return;
      final nextUrl = next?.baseUrl ?? '';
      final nextName = next?.name ?? '';
      if (_urlCtrl.text != nextUrl) _urlCtrl.text = nextUrl;
      if (_nameCtrl.text != nextName) _nameCtrl.text = nextName;
    });

    final settings = ref.watch(settingsProvider);
    final dividerColor = AppPalette.sandDeepOf(context);
    final successColor = AppPalette.successOf(context);
    ref.listen<int>(scrollToTopTickProvider, (_, _) => _scrollToTop());

    return Scaffold(
      appBar: AppBar(title: const Text('设置', style: TextStyle(fontWeight: FontWeight.w600))),
      body: ListView(
        controller: _scrollCtrl,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: [
          _section(context, '服务器'),
          InsetSectionCard(
            padding: const EdgeInsets.all(16),
            children: [
              if (settings.site != null) ...[
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: successColor, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        settings.site!.display,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppPalette.inkOf(context),
                        ),
                      ),
                    ),
                    const ToneBadge(label: '已配置', success: true),
                  ],
                ),
                const SizedBox(height: 14),
              ],
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: '名称（可选）',
                  hintText: '如：家里的网盘',
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _urlCtrl,
                keyboardType: TextInputType.url,
                // 地址不是自然语言：关掉自动更正与联想，免得被改成别的词
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'OpenList 地址',
                  hintText: 'http://192.168.2.29:5244',
                  isDense: true,
                  // 边输边校验：格式不对当场说，不用等到点「保存」
                  errorText: _urlError(_urlCtrl.text),
                  errorMaxLines: 2,
                ),
                onChanged: (_) => setState(() {
                  // 地址一改，上一次的「测试连接」结果就不再对应这个地址
                  _testResult = null;
                }),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  OutlinedButton(
                    onPressed: _testing ? null : _testConnection,
                    child: _testing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('测试连接'),
                  ),
                  const SizedBox(width: 12),
                  // 没有改动时「保存」没有可保存的东西；有改动时在旁边标出来，
                  // 免得改完就走、没保存自己也不知道
                  FilledButton(
                    onPressed: (_siteDirty && !_saving) ? _saveSite : null,
                    child: const Text('保存'),
                  ),
                  if (_siteDirty) ...[
                    const SizedBox(width: 10),
                    const ToneBadge(label: '未保存'),
                  ],
                ],
              ),
              if (_testResult != null) ...[
                const SizedBox(height: 10),
                Text(
                  _testResult!,
                  style: TextStyle(
                    fontSize: 13,
                    color: _testResult!.startsWith('连接成功')
                        ? AppPalette.successTextOf(context)
                        : Theme.of(context).colorScheme.error,
                  ),
                ),
              ],
            ],
          ),

          if (ref.watch(openP2pSupportedProvider)) ...[
            _section(context, '内网穿透（OpenP2P）'),
            const _OpenP2pCard(),
          ],

          _section(context, '外观与显示'),
          InsetSectionCard(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '主题模式',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: AppPalette.inkOf(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '纸感暖陶浅色与夜读暖曜深色',
                          style: TextStyle(fontSize: 12, color: AppPalette.mutedOf(context)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _ThemeSegmentedPicker(
                value: settings.themePreference,
                onChanged: (pref) =>
                    ref.read(settingsProvider.notifier).setThemePreference(pref),
              ),
            ],
          ),

          _section(context, '浏览与播放'),
          InsetSectionCard(
            children: [
              ListTile(
                title: const Text('排序方式'),
                subtitle: const Text('文件列表与自动生成播放队列的顺序'),
                trailing: _trailingDropdown<SortMode>(
                  value: settings.sortMode,
                  onChanged: (v) {
                    if (v != null) ref.read(settingsProvider.notifier).setSortMode(v);
                  },
                  items: const [
                    DropdownMenuItem(value: SortMode.natural, child: Text('自然排序 (2<10<100)')),
                    DropdownMenuItem(value: SortMode.name, child: Text('名称字典序')),
                    DropdownMenuItem(value: SortMode.modified, child: Text('修改时间')),
                  ],
                ),
              ),
              Divider(height: 1, indent: 16, color: dividerColor),
              ListTile(
                title: const Text('默认播放模式'),
                trailing: _trailingDropdown<PlayMode>(
                  value: settings.defaultPlayMode,
                  onChanged: (v) {
                    if (v != null) ref.read(settingsProvider.notifier).setDefaultPlayMode(v);
                  },
                  items: const [
                    DropdownMenuItem(value: PlayMode.sequentialLoop, child: Text('列表循环')),
                    DropdownMenuItem(value: PlayMode.repeatOne, child: Text('单曲循环')),
                    DropdownMenuItem(value: PlayMode.shuffle, child: Text('随机')),
                  ],
                ),
              ),
              Divider(height: 1, indent: 16, color: dividerColor),
              SwitchListTile(
                title: const Text('视频退后台继续播放声音'),
                subtitle: const Text('关闭后视频切到后台即暂停；音频不受影响'),
                value: settings.videoBackgroundAudio,
                onChanged: (v) =>
                    ref.read(settingsProvider.notifier).setVideoBackgroundAudio(v),
              ),
              Divider(height: 1, indent: 16, color: dividerColor),
              ListTile(
                title: const Text('缓冲策略（弱网容错）'),
                subtitle: const Text('缓冲中会一直等待，不会自动跳过或从头播放'),
                trailing: _trailingDropdown<BufferProfile>(
                  value: settings.bufferProfile,
                  onChanged: (v) {
                    if (v != null) ref.read(settingsProvider.notifier).setBufferProfile(v);
                  },
                  items: [
                    for (final p in BufferProfile.values)
                      DropdownMenuItem(value: p, child: Text(p.label)),
                  ],
                ),
              ),
            ],
          ),

          _section(context, '关于'),
          InsetSectionCard(
            children: [
              ListTile(
                leading: const YunxuLogoMark(size: 38),
                title: const Text('云序', style: TextStyle(fontWeight: FontWeight.w600)),
                // 版本号读随包的 pubspec.yaml，与安装包 versionName 同源（发版只改 pubspec）
                subtitle: Text(aboutSubtitle(ref.watch(appVersionProvider).value)),
              ),
              Divider(height: 1, indent: 16, color: dividerColor),
              ListTile(
                leading: Icon(AppIcons.help, color: AppPalette.mutedOf(context)),
                title: const Text('手势与使用技巧'),
                subtitle: const Text('多选、整理播单、快捷倍速与后台播放说明'),
                trailing: Icon(AppIcons.chevronRight, size: 18, color: AppPalette.mutedOf(context)),
                onTap: () => _showTipsSheet(context),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showTipsSheet(BuildContext context) {
    final ink = AppPalette.inkOf(context);
    final muted = AppPalette.mutedOf(context);
    final sandDeep = AppPalette.sandDeepOf(context);
    const tips = [
      ('文件多选', '长按文件，或点右上角「多选」按钮进入多选；选好后经底部操作条加入播单'),
      ('整理播单', '进入播单后，长按条目或按住行尾的手柄拖动排序；左滑条目，或点行尾「更多」→「移出播单」'),
      ('播放队列可以编辑', '音频页队列抽屉、视频页选集列表和「当前播放」里，每一项行尾都能直接移出（只动播放队列，不影响播单）'),
      ('迷你播放条', '在标题区域左右轻滑切上一曲 / 下一曲，也可以直接点条上的按键；点标题区域进入播放页'),
      ('音频页唱盘长按', '按住唱片区域临时 2x 快进，松手即恢复原倍速；同目录有 .lrc 时轻点唱盘切换滚动歌词'),
      ('进度条时间切换', '音频页点击进度条右侧时间，可在「剩余时长」与「总时长」之间切换'),
      ('视频页手势控制', '左侧上下调亮度、右侧上下调音量（拖动时显示读数，到静音或上下限时会轻震一下）、横向滑快进快退、双击暂停/播放、长按临时 3x 倍速'),
      ('内网穿透自动连接', '启动云序会自动建立到家里服务器的 OpenP2P 隧道（冷启动打洞约 10~25 秒）；退到后台约 5 分钟无播放会自动断开，回到前台自动恢复，退出 App 即断开'),
    ];
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.72),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetDragHandle(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '手势与使用技巧',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: ink),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    icon: Icon(AppIcons.close, size: 20, color: muted),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < tips.length; i++) ...[
                        if (i > 0) Divider(height: 20, color: sandDeep),
                        Text(
                          tips[i].$1,
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: ink),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          tips[i].$2,
                          style: TextStyle(fontSize: 13, height: 1.45, color: muted),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(BuildContext context, String title) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: AppPalette.mutedOf(context),
            letterSpacing: 0.4,
          ),
        ),
      );
}

class _ThemeSegmentedPicker extends StatelessWidget {
  const _ThemeSegmentedPicker({required this.value, required this.onChanged});

  final AppThemePreference value;
  final ValueChanged<AppThemePreference> onChanged;

  @override
  Widget build(BuildContext context) {
    final sand = AppPalette.sandOf(context);
    final surface = AppPalette.surfaceOf(context);
    final muted = AppPalette.mutedOf(context);
    final accentText = AppPalette.accentTextOf(context);

    return SegmentedButton<AppThemePreference>(
      showSelectedIcon: false,
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? surface : sand,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? accentText : muted,
        ),
        side: WidgetStatePropertyAll(BorderSide(color: AppPalette.sandDeepOf(context))),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
      segments: const [
        ButtonSegment(value: AppThemePreference.light, label: Text('浅色')),
        ButtonSegment(value: AppThemePreference.dark, label: Text('深色')),
        ButtonSegment(value: AppThemePreference.system, label: Text('跟随系统')),
      ],
      selected: {value},
      onSelectionChanged: (s) {
        if (s.isNotEmpty) onChanged(s.first);
      },
    );
  }
}

/// ListTile.trailing 用的下拉：限宽 + 选中值省略，避免大字号下撑满整行
Widget _trailingDropdown<T>({
  required T value,
  required ValueChanged<T?> onChanged,
  required List<DropdownMenuItem<T>> items,
}) {
  return ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 150),
    child: DropdownButton<T>(
      value: value,
      onChanged: onChanged,
      isExpanded: true,
      underline: const SizedBox.shrink(),
      items: [
        for (final it in items)
          DropdownMenuItem<T>(
            value: it.value,
            child: Text(
              (it.child as Text).data ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
    ),
  );
}

/// OpenP2P 内网穿透卡片（仅 Android）：开关即时生效，表单经「保存」落盘并自动重启节点。
class _OpenP2pCard extends ConsumerStatefulWidget {
  const _OpenP2pCard();

  @override
  ConsumerState<_OpenP2pCard> createState() => _OpenP2pCardState();
}

class _OpenP2pCardState extends ConsumerState<_OpenP2pCard> {
  static const _shareOptions = [0, 2, 5, 10, 20, 50];

  late final TextEditingController _tokenCtrl;
  late final TextEditingController _nodeNameCtrl;
  late final TextEditingController _peerNodeCtrl;
  late final TextEditingController _localPortCtrl;
  late final TextEditingController _remotePortCtrl;
  int _shareMbps = OpenP2pSettings.defaultShareBandwidthMbps;
  bool _obscureToken = true;
  bool _saving = false;

  /// 开关被打开、或点了「保存」，但表单还没填好：把表单展开并逐字段标出错误
  /// （平时未启用时表单是收起的）。
  bool _showErrors = false;

  OpenP2pSettings get _current => ref.read(settingsProvider).openP2p;

  @override
  void initState() {
    super.initState();
    final s = ref.read(settingsProvider).openP2p;
    _tokenCtrl = TextEditingController(text: s.token);
    _nodeNameCtrl = TextEditingController(text: s.nodeName);
    _peerNodeCtrl = TextEditingController(text: s.peerNode);
    _localPortCtrl = TextEditingController(text: '${s.localPort}');
    _remotePortCtrl = TextEditingController(text: '${s.remotePort}');
    _shareMbps = s.shareBandwidthMbps;
  }

  @override
  void dispose() {
    _tokenCtrl.dispose();
    _nodeNameCtrl.dispose();
    _peerNodeCtrl.dispose();
    _localPortCtrl.dispose();
    _remotePortCtrl.dispose();
    super.dispose();
  }

  // ---- 逐字段校验：文案取自 core 的单字段校验，不在这里另写一套 ----

  String? get _tokenError => OpenP2pSettings.tokenError(_tokenCtrl.text);

  /// 本机节点名留空合法：保存 / 开启时自动生成（标签上写的就是「留空自动生成」）。
  String? get _nodeNameError =>
      OpenP2pSettings.nodeNameError(_nodeNameCtrl.text, allowEmpty: true);

  /// 端口填得不对就报错，不再悄悄换成默认端口（原来填错了会被静默改掉）。
  static String? _portError(String raw) {
    final n = int.tryParse(raw.trim());
    return (n == null || n < 1 || n > 65535) ? '请输入 1–65535 之间的端口号' : null;
  }

  bool get _formValid =>
      _tokenError == null &&
      _nodeNameError == null &&
      _portError(_localPortCtrl.text) == null &&
      _portError(_remotePortCtrl.text) == null;

  /// 表单相对已保存的配置有没有改动。
  bool get _dirty =>
      _tokenCtrl.text != _current.token ||
      _nodeNameCtrl.text != _current.nodeName ||
      _peerNodeCtrl.text != _current.peerNode ||
      _localPortCtrl.text != '${_current.localPort}' ||
      _remotePortCtrl.text != '${_current.remotePort}' ||
      _shareMbps != _current.shareBandwidthMbps;

  /// 开关开启 / 点「保存」共用的落盘：表单不合法就把表单展开、逐字段标错；合法则补齐本机节点名
  /// （留空自动生成）、请求通知权限、写设置。返回是否已落盘。
  Future<bool> _commit(OpenP2pSettings draft) async {
    if (!_formValid) {
      setState(() => _showErrors = true);
      return false;
    }
    var nodeName = draft.nodeName.trim();
    if (nodeName.isEmpty) {
      // 本机节点名为空时用「设备型号-4 位随机」生成一个合法默认值
      nodeName = await ref.read(openP2PNodeProvider).suggestNodeName();
    }
    await SystemPermissions.requestNotifications();
    await ref.read(settingsProvider.notifier).setOpenP2p(draft.copyWith(nodeName: nodeName));
    if (mounted) _nodeNameCtrl.text = nodeName;
    return true;
  }

  Future<void> _toggleEnabled(bool v) async {
    // 开关即时生效。开启必须带着一份完整可用的配置：用当前表单值落盘（表单里有没保存的修改时
    // 会一并保存，提示里说清楚）；关闭只落这一位，不动没保存的修改。
    if (v) {
      final hadUnsaved = _dirty;
      final ok = await _commit(_draft().copyWith(enabled: true));
      if (!ok || !mounted) return;
      setState(() => _showErrors = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(hadUnsaved
              ? '已开启内网穿透，并保存了表单里的修改；正在启动节点…'
              : '内网穿透已开启，正在启动节点…'),
        ),
      );
    } else {
      await ref.read(settingsProvider.notifier).setOpenP2p(_current.copyWith(enabled: false));
      if (!mounted) return;
      setState(() => _showErrors = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('内网穿透已关闭')),
      );
    }
  }

  OpenP2pSettings _draft() {
    final token = OpenP2pSettings.normalizeToken(_tokenCtrl.text);
    // 端口不合法时 `_commit` 会先拦下，这里的默认值只是保证对象构造得出来
    final localPort = int.tryParse(_localPortCtrl.text.trim());
    final remotePort = int.tryParse(_remotePortCtrl.text.trim());
    final peer = _peerNodeCtrl.text.trim();
    return OpenP2pSettings(
      enabled: _current.enabled,
      token: token,
      nodeName: _nodeNameCtrl.text.trim(),
      peerNode: peer.isEmpty ? OpenP2pSettings.defaultPeerNode : peer,
      localPort: localPort ?? OpenP2pSettings.defaultLocalPort,
      remotePort: remotePort ?? OpenP2pSettings.defaultRemotePort,
      shareBandwidthMbps: _shareMbps,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    _saving = true;
    try {
      final ok = await _commit(_draft());
      if (!ok || !mounted) return;
      setState(() => _showErrors = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已保存，节点将按新配置重启')),
      );
    } finally {
      _saving = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // 外部（如向导 / 其它入口）改了设置时同步表单
    ref.listen<OpenP2pSettings>(settingsProvider.select((s) => s.openP2p), (prev, next) {
      if (prev == next) return;
      if (_tokenCtrl.text != next.token) _tokenCtrl.text = next.token;
      if (_nodeNameCtrl.text != next.nodeName) _nodeNameCtrl.text = next.nodeName;
      if (_peerNodeCtrl.text != next.peerNode) _peerNodeCtrl.text = next.peerNode;
      if (_localPortCtrl.text != '${next.localPort}') _localPortCtrl.text = '${next.localPort}';
      if (_remotePortCtrl.text != '${next.remotePort}') _remotePortCtrl.text = '${next.remotePort}';
      if (_shareMbps != next.shareBandwidthMbps) _shareMbps = next.shareBandwidthMbps;
    });

    final settings = ref.watch(settingsProvider.select((s) => s.openP2p));
    final tunnel = ref.watch(tunnelLinkProvider);
    final node = ref.watch(nodeManagerProvider);
    final dividerColor = AppPalette.sandDeepOf(context);
    final muted = AppPalette.mutedOf(context);

    final statusText = switch (tunnel.phase) {
      TunnelPhase.online => '隧道已连通${node.status.summary.isEmpty ? '' : ' · ${node.status.summary}'}',
      TunnelPhase.connecting => '正在建立隧道…',
      TunnelPhase.offline => node.lastError ?? tunnel.detail,
      TunnelPhase.idle => settings.enabled ? '等待启动节点…' : '未启用',
    };

    // 与首页胶囊同一套语义：在线 = 绿，建立中 = 主色，断开 / 节点报错才是红，未启用 = 中性
    // （原来只要没连通就画红点，正常建立的过程看起来像出了错）
    final establishing = isTunnelEstablishing(
      everOnline: tunnel.everOnline,
      nodeFailed: node.lastError != null,
      peerOffline: node.status.peerOffline,
    );
    final statusColor = tunnel.isOnline
        ? AppPalette.successOf(context)
        : !settings.enabled
            ? muted
            : (tunnel.phase == TunnelPhase.offline && !establishing
                ? Theme.of(context).colorScheme.error
                : AppPalette.accentOf(context));

    // 校验文案的显示时机：动过的字段边输边提示；点过「保存」或开关被拦下之后，所有字段一起提示
    final auto = _showErrors ? AutovalidateMode.always : AutovalidateMode.onUserInteraction;
    final dirty = _dirty;

    return InsetSectionCard(
      padding: const EdgeInsets.all(16),
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('启用内网穿透'),
          subtitle: const Text(
            '自动经本机隧道端口连家里节点，无需安装 OpenP2P App。'
            '同一个 token 下会连 Emby 的转发一起建好：EmbyPlayer 也在用的话，'
            '谁先起来谁建，另一个直接用',
          ),
          value: settings.enabled,
          onChanged: _saving ? null : _toggleEnabled,
        ),
        // 未启用、但开关被打开后校验没过时也展开表单：错误要看得见
        if (settings.enabled || _showErrors) ...[
          // 这张卡的修改不像「浏览与播放」那样即时生效：说清楚要点保存，有改动时标出来
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '修改后需点「保存」才生效，节点会按新配置重启',
                    style: TextStyle(fontSize: 12.5, color: muted),
                  ),
                ),
                if (dirty) ...[
                  const SizedBox(width: 8),
                  const ToneBadge(label: '未保存'),
                ],
              ],
            ),
          ),
          TextFormField(
            controller: _tokenCtrl,
            keyboardType: TextInputType.number,
            obscureText: _obscureToken,
            autovalidateMode: auto,
            validator: (_) => _tokenError,
            decoration: InputDecoration(
              labelText: 'OpenP2P Token',
              hintText: '账号级 node token（数字串）',
              isDense: true,
              suffixIcon: IconButton(
                tooltip: _obscureToken ? '显示' : '隐藏',
                icon: Icon(_obscureToken ? AppIcons.visibility : AppIcons.visibilityOff,
                    size: 18, color: muted),
                onPressed: () => setState(() => _obscureToken = !_obscureToken),
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: _nodeNameCtrl,
            autovalidateMode: auto,
            validator: (_) => _nodeNameError,
            decoration: const InputDecoration(
              labelText: '本机节点名（留空自动生成）',
              hintText: '8–31 个字符，全网唯一',
              isDense: true,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _peerNodeCtrl,
            decoration: const InputDecoration(
              labelText: '家里节点名',
              isDense: true,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextFormField(
                  controller: _localPortCtrl,
                  keyboardType: TextInputType.number,
                  autovalidateMode: auto,
                  validator: (_) => _portError(_localPortCtrl.text),
                  decoration: const InputDecoration(
                    labelText: '本机隧道端口',
                    isDense: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _remotePortCtrl,
                  keyboardType: TextInputType.number,
                  autovalidateMode: auto,
                  validator: (_) => _portError(_remotePortCtrl.text),
                  decoration: const InputDecoration(
                    labelText: 'OpenList 端口',
                    isDense: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text('共享带宽', style: TextStyle(fontSize: 13, color: muted)),
              ),
              _trailingDropdown<int>(
                value: _shareMbps,
                onChanged: (v) => setState(() => _shareMbps = v ?? _shareMbps),
                items: [
                  for (final mbps in _shareOptions)
                    DropdownMenuItem(
                      value: mbps,
                      child: Text(mbps == 0 ? '不共享' : '$mbps Mbps'),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              FilledButton(
                // 没有改动时没有可保存的东西
                onPressed: (_saving || !dirty) ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('保存'),
              ),
              const SizedBox(width: 12),
              TextButton(
                onPressed: () {
                  ref.read(nodeManagerProvider.notifier).stop();
                  ref.read(tunnelLinkProvider.notifier).refreshNow();
                  unawaited(ref.read(nodeManagerProvider.notifier).onAppResumed());
                },
                child: const Text('重新连接'),
              ),
            ],
          ),
        ],
        const SizedBox(height: 4),
        Divider(height: 1, color: dividerColor),
        const SizedBox(height: 10),
        Row(
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                statusText,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: muted),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
