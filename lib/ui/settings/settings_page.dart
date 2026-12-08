/// 设置页（Inset Grouped 分组圆角白卡）：服务器连接、OpenP2P 内网穿透、外观主题（浅色/深色/跟随系统）、浏览与播放、关于云序。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_info.dart';
import '../../core/connection/tunnel_link.dart';
import '../../core/error_messages.dart';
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
      if (normalized == null) {
        setState(() => _testResult = '地址格式无效，请输入以 http:// 或 https:// 开头的完整地址');
        return;
      }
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
    final playback = ref.watch(playbackProvider);
    final dividerColor = AppPalette.sandDeepOf(context);
    final successColor = AppPalette.successOf(context);

    return Scaffold(
      appBar: AppBar(title: const Text('设置', style: TextStyle(fontWeight: FontWeight.w600))),
      body: ListenableBuilder(
        listenable: playback,
        builder: (context, _) {
          final bottomPad = playback.current != null ? kMiniPlayerReservedPadding : 28.0;
          return ListView(
            padding: EdgeInsets.fromLTRB(16, 4, 16, bottomPad),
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
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _urlCtrl,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'OpenList 地址',
                      hintText: 'http://192.168.2.29:5244',
                      isDense: true,
                    ),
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
                      FilledButton(onPressed: _saveSite, child: const Text('保存')),
                    ],
                  ),
                  if (_testResult != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _testResult!,
                      style: TextStyle(
                        fontSize: 13,
                        color: _testResult!.startsWith('连接成功')
                            ? successColor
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
                    subtitle: const Text('快捷倍速、横滑切歌与后台播放说明'),
                    trailing: Icon(AppIcons.chevronRight, size: 18, color: AppPalette.mutedOf(context)),
                    onTap: () => _showTipsSheet(context),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  void _showTipsSheet(BuildContext context) {
    final ink = AppPalette.inkOf(context);
    final muted = AppPalette.mutedOf(context);
    final sandDeep = AppPalette.sandDeepOf(context);
    const tips = [
      ('音频页唱盘长按', '按住唱片区域临时 2x 快进，松手即恢复原倍速；同目录有 .lrc 时轻点唱盘切换滚动歌词'),
      ('迷你播放条横滑', '在底部播放条标题区域左右轻滑，直接切上一曲 / 下一曲'),
      ('进度条时间切换', '音频页点击进度条右侧时间，可在「剩余时长」与「总时长」之间切换'),
      ('视频页手势控制', '左侧上下调亮度、右侧上下调音量、横向滑快进快退、双击暂停/播放、长按临时 3x 倍速'),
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
  String? _formError;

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

  Future<void> _toggleEnabled(bool v) async {
    // 开关即时生效：开启时用当前表单值（按开启后的完整校验，不过则提示），关闭时立即停节点
    if (v) {
      final draft = _draft().copyWith(enabled: true);
      final errors = draft.validationErrors();
      if (errors.isNotEmpty) {
        setState(() => _formError = errors.first);
        return;
      }
      await SystemPermissions.requestNotifications();
      await ref.read(settingsProvider.notifier).setOpenP2p(draft);
    } else {
      await ref
          .read(settingsProvider.notifier)
          .setOpenP2p(_current.copyWith(enabled: false));
    }
    if (mounted) {
      setState(() => _formError = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(v ? '内网穿透已开启，正在启动节点…' : '内网穿透已关闭')),
      );
    }
  }

  OpenP2pSettings _draft() {
    final token = OpenP2pSettings.normalizeToken(_tokenCtrl.text);
    int? parsePort(String raw) => int.tryParse(raw.trim());
    return OpenP2pSettings(
      enabled: _current.enabled,
      token: token,
      nodeName: _nodeNameCtrl.text.trim(),
      peerNode: _peerNodeCtrl.text.trim().isEmpty
          ? OpenP2pSettings.defaultPeerNode
          : _peerNodeCtrl.text.trim(),
      localPort: parsePort(_localPortCtrl.text) ?? OpenP2pSettings.defaultLocalPort,
      remotePort: parsePort(_remotePortCtrl.text) ?? OpenP2pSettings.defaultRemotePort,
      shareBandwidthMbps: _shareMbps,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    final draft = _draft();
    final errors = draft.validationErrors();
    if (errors.isNotEmpty) {
      setState(() => _formError = errors.first);
      return;
    }
    _saving = true;
    try {
      // 本机节点名为空时用「设备型号-4 位随机」生成一个合法默认值
      String nodeName = draft.nodeName;
      if (nodeName.isEmpty) {
        nodeName = await ref.read(openP2PNodeProvider).suggestNodeName();
      }
      await SystemPermissions.requestNotifications();
      await ref
          .read(settingsProvider.notifier)
          .setOpenP2p(draft.copyWith(nodeName: nodeName));
      if (!mounted) return;
      _nodeNameCtrl.text = nodeName;
      setState(() => _formError = null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已保存，节点将按新配置重启')),
      );
    } finally {
      _saving = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // 外部（如测试/其他入口）改了设置时同步表单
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

    return InsetSectionCard(
      padding: const EdgeInsets.all(16),
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('启用内网穿透'),
          subtitle: const Text('自动经本机隧道端口连家里节点，无需安装 OpenP2P App'),
          value: settings.enabled,
          onChanged: _saving ? null : _toggleEnabled,
        ),
        // 未启用但开启校验失败时也展开表单，让错误提示可见
        if (settings.enabled || _formError != null) ...[
          const SizedBox(height: 8),
          TextField(
            controller: _tokenCtrl,
            keyboardType: TextInputType.number,
            obscureText: _obscureToken,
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
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _nodeNameCtrl,
            decoration: const InputDecoration(
              labelText: '本机节点名（留空自动生成）',
              hintText: '8–31 个字符，全网唯一',
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _peerNodeCtrl,
            decoration: const InputDecoration(
              labelText: '家里节点名',
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _localPortCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '本机隧道端口',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _remotePortCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'OpenList 端口',
                    isDense: true,
                  ),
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
          if (_formError != null) ...[
            const SizedBox(height: 8),
            Text(
              _formError!,
              style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              FilledButton(
                onPressed: _saving ? null : _save,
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
              decoration: BoxDecoration(
                color: tunnel.isOnline
                    ? AppPalette.successOf(context)
                    : (settings.enabled ? Theme.of(context).colorScheme.error : muted),
                shape: BoxShape.circle,
              ),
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
