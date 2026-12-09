/// 首页（收听中枢 Listening Hub）：品牌抬头 + 常驻续播/正在播放英雄卡 + 最近播放 + 我的播单精选。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/connection/node_manager.dart';
import '../../core/connection/tunnel_link.dart';
import '../../core/connection/tunnel_stage.dart';
import '../../core/models.dart';
import '../../data/app_database.dart';
import '../../player/playback_controller.dart';
import '../../providers.dart';
import '../app_theme.dart';
import '../icons.dart';
import '../player/audio_page.dart';
import '../player/player_screen.dart';
import '../playlist/current_queue_page.dart';
import '../playlist/playlist_detail_page.dart';
import '../tab_index.dart';
import '../widgets.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  AppDatabase? _cachedDb;
  Stream<List<PlaylistSummary>>? _playlistsStream;
  Stream<List<PlayHistory>>? _historyStream;
  bool _openingHistory = false;

  /// 首页列表的滚动控制器：重复点击「首页」tab 时滚回顶部。
  final _scrollCtrl = ScrollController();

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  /// 重复点击「首页」tab：滚回顶部。
  void _scrollToTop() {
    if (!_scrollCtrl.hasClients) return;
    _scrollCtrl.animateTo(
      0,
      duration: isReducedMotion(context) ? Duration.zero : const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  /// 区块标题右侧的文字按钮（清空 / 全部）：默认尺寸、点击区 48（紧凑密度只有 40）。
  Widget _sectionAction(String label, VoidCallback onTap) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
      child: Text(label, style: TextStyle(fontSize: 13, color: AppPalette.mutedOf(context))),
    );
  }

  void _ensureStreams(AppDatabase db) {
    if (!identical(_cachedDb, db) || _playlistsStream == null || _historyStream == null) {
      _cachedDb = db;
      _playlistsStream = db.playlistSummariesStream();
      _historyStream = db.historyStream(limit: 10);
    }
  }

  Future<void> _openHistoryItem(PlayHistory h) async {
    if (_openingHistory) return;
    _openingHistory = true;
    try {
      final playback = ref.read(playbackProvider);
      final item = QueueItem(path: h.path, name: h.name, isVideo: h.isVideo);
      await playback.replaceQueue([item], 0);
      if (!mounted) return;
      final active = playback.current ?? item;
      await Navigator.of(context).push(buildPlayerSheetRoute<void>(
        active.isVideo ? const PlayerScreen() : const AudioPage(),
      ));
    } finally {
      _openingHistory = false;
    }
  }

  Future<void> _clearHistory(AppDatabase db) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空最近播放'),
        // 「已播」徽章读的也是这批历史：得说清楚它会一起消失
        content: const Text('会清空最近播放列表和文件页的「已播」标记，不影响各文件的播放进度和播单。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('清空')),
        ],
      ),
    );
    if (ok == true) {
      await db.clearHistory();
    }
  }

  @override
  Widget build(BuildContext context) {
    final site = ref.watch(settingsProvider.select((s) => s.site));
    if (site == null) {
      return Scaffold(
        appBar: AppBar(
          title: const Row(
            children: [
              YunxuLogoMark(size: 26),
              SizedBox(width: 10),
              Text('云序', style: TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
        ),
        body: NoSiteHint(
          onGoSettings: () => ref.read(tabIndexProvider.notifier).set(3),
        ),
      );
    }

    final db = ref.watch(dbProvider);
    _ensureStreams(db);
    final openP2pActive = ref.watch(settingsProvider.select((s) => s.openP2p.isActive));
    final tunnel = ref.watch(tunnelLinkProvider);
    final node = ref.watch(nodeManagerProvider);

    // 重复点击「首页」tab：滚回顶部
    ref.listen<int>(scrollToTopTickProvider, (_, _) => _scrollToTop());
    // 播单网格卡片高度跟着字号走，大字号下卡片里的文字不被截断
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14.0;
    final gridCardHeight = (108.0 * textScale.clamp(1.0, 1.65)).roundToDouble();

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const YunxuLogoMark(size: 26),
            const SizedBox(width: 10),
            const Text('云序', style: TextStyle(fontWeight: FontWeight.w600)),
            const Spacer(),
            _SiteStatusPill(
              label: site.display,
              status: _pillStatusOf(
                openP2pActive,
                tunnel.phase,
                establishing: _establishingOf(tunnel, node),
              ),
              latencyMs: openP2pActive ? tunnel.latencyMs : null,
              onTap: () => ref.read(tabIndexProvider.notifier).set(3),
            ),
          ],
        ),
      ),
      // 续播英雄卡与「当前播放」条目各自订阅播放状态：首页不必跟着播放进度整页重建
      body: ListView(
        controller: _scrollCtrl,
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
        children: [
          const _HeroResumeCard(),
          // 最近播放（盘活 DB 既有 historyStream）
          StreamBuilder<List<PlayHistory>>(
            stream: _historyStream,
            builder: (context, snap) {
              final list = snap.data ?? const [];
              if (list.isEmpty) return const SizedBox.shrink();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SectionHeader(
                    title: '最近播放',
                    trailing: _sectionAction('清空', () => _clearHistory(db)),
                  ),
                  const SizedBox(height: 6),
                  InsetSectionCard(
                    children: [
                      for (var i = 0; i < list.length && i < 6; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            indent: 56,
                            color: AppPalette.sandDeepOf(context),
                          ),
                        _HistoryRow(
                          history: list[i],
                          onTap: () => _openHistoryItem(list[i]),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 20),
                ],
              );
            },
          ),
          // 我的播单精选区
          _SectionHeader(
            title: '我的播单',
            trailing: _sectionAction('全部', () => ref.read(tabIndexProvider.notifier).set(2)),
          ),
          const SizedBox(height: 6),
          InsetSectionCard(
            children: const [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                child: CurrentPlaylistTile(),
              ),
            ],
          ),
          const SizedBox(height: 12),
          StreamBuilder<List<PlaylistSummary>>(
            stream: _playlistsStream,
            builder: (context, snap) {
              final list = snap.data ?? const [];
              if (list.isEmpty) {
                return _EmptyPlaylistsCard(
                  onTap: () => ref.read(tabIndexProvider.notifier).set(2),
                );
              }
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  mainAxisExtent: gridCardHeight,
                ),
                itemCount: list.length,
                itemBuilder: (context, i) => _PlaylistGridCard(
                  summary: list[i],
                  index: i,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => PlaylistDetailPage(
                      playlistId: list[i].playlist.id,
                      playlistName: list[i].playlist.name,
                    ),
                  )),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// AppBar 站点状态胶囊的四态：直连 / 连接中 / 在线 / 断开。
enum _PillStatus { direct, connecting, online, offline }

/// 按隧道模式与链路相位推导胶囊状态；直连模式没有探测，诚实显示中性态。
/// offline 处于建立期（从未连通过且节点没报错）时按连接中展示。
_PillStatus _pillStatusOf(
  bool openP2pActive,
  TunnelPhase phase, {
  required bool establishing,
}) {
  if (!openP2pActive) return _PillStatus.direct;
  return switch (phase) {
    TunnelPhase.online => _PillStatus.online,
    TunnelPhase.connecting || TunnelPhase.idle => _PillStatus.connecting,
    TunnelPhase.offline => establishing ? _PillStatus.connecting : _PillStatus.offline,
  };
}

/// offline 相位是否处于建立期（从未连通过、节点没报错、对端没下线）。
bool _establishingOf(TunnelLinkState tunnel, NodeState node) =>
    isTunnelEstablishing(
      everOnline: tunnel.everOnline,
      nodeFailed: node.lastError != null,
      peerOffline: node.status.peerOffline,
    );

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class _SiteStatusPill extends StatelessWidget {
  const _SiteStatusPill({
    required this.label,
    required this.status,
    required this.onTap,
    this.latencyMs,
  });

  final String label;
  final _PillStatus status;
  final VoidCallback onTap;

  /// 最近一次探测的往返耗时，仅在线态拼进站点名显示。
  final int? latencyMs;

  /// 用文字说出的状态：四态原本只靠图形和颜色区分，读屏软件听不出来。
  String get _stateLabel => switch (status) {
        _PillStatus.online =>
          latencyMs == null ? '内网穿透已连通' : '内网穿透已连通，延迟 ${formatLatency(latencyMs)}',
        _PillStatus.connecting => '正在建立内网穿透',
        _PillStatus.offline => '内网穿透已断开',
        _PillStatus.direct => '直连模式',
      };

  @override
  Widget build(BuildContext context) {
    final sand = AppPalette.sandOf(context);
    final ink = AppPalette.inkOf(context);
    final latency = status == _PillStatus.online ? formatLatency(latencyMs) : null;
    final text = latency == null ? label : '$label · $latency';
    return Semantics(
      button: true,
      label: '$label，$_stateLabel，点击进入设置',
      excludeSemantics: true,
      child: Tooltip(
        message: '$label · $_stateLabel\n点击进入设置',
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          // 点击区撑到 44 高、胶囊外观不变（原来只有 27 左右，也没有任何「可以点」的暗示）
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Center(
              widthFactor: 1,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 160),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: sand,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    switch (status) {
                      // 在线：静态三柱微声波（比小圆点醒目，又与「播放中」的动态声波区分）
                      _PillStatus.online => PlayingWaveBars(
                        playing: false,
                        color: AppPalette.successOf(context),
                        size: 13,
                      ),
                      // 连接中：陶土旋转弧（不再是误绿的静态点）
                      _PillStatus.connecting => SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppPalette.accentOf(context),
                        ),
                      ),
                      _PillStatus.offline =>
                        _StatusDot(color: Theme.of(context).colorScheme.error),
                      // 直连：没有探测就不假装在线
                      _PillStatus.direct => _StatusDot(color: AppPalette.taupeOf(context)),
                    },
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: ink,
                          fontFeatures: latency == null ? null : kTabularFigures,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppPalette.mutedOf(context),
            letterSpacing: 0.4,
          ),
        ),
        const Spacer(),
        ?trailing,
      ],
    );
  }
}

/// 冷启动续播英雄卡（2A 去重方案）：
/// 仅在恢复态（idle）展示「继续播放」大按钮行动卡；一旦开播/暂停/出错即自动收起，
/// 由底部常驻 MiniPlayerBar 统一承载播放状态与快捷控制，释放首页首屏空间并避免状态重复。
class _HeroResumeCard extends ConsumerStatefulWidget {
  const _HeroResumeCard();

  @override
  ConsumerState<_HeroResumeCard> createState() => _HeroResumeCardState();
}

class _HeroResumeCardState extends ConsumerState<_HeroResumeCard> {
  bool _opening = false;

  Future<void> _onPrimaryTap(PlaybackController playback, QueueItem item) async {
    if (_opening) return;
    _opening = true;
    try {
      if (playback.status == PlaybackStatus.idle) {
        await playback.resumeSession();
      }
      if (!mounted) return;
      final cur = playback.current ?? item;
      await Navigator.of(context).push(buildPlayerSheetRoute<void>(
        cur.isVideo ? const PlayerScreen() : const AudioPage(),
      ));
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final playback = ref.watch(playbackProvider);
    return ListenableBuilder(
      listenable: playback,
      builder: (context, _) {
        final item = playback.current;
        if (item == null || playback.status != PlaybackStatus.idle) {
          return const SizedBox.shrink();
        }

        final accent = AppPalette.accentOf(context);
        final accentText = AppPalette.accentTextOf(context);
        final ink = AppPalette.inkOf(context);
        final muted = AppPalette.mutedOf(context);
        final sand = AppPalette.sandOf(context);
        final sandDeep = AppPalette.sandDeepOf(context);
        final fmt = mediaFormatBadge(item.name);
        final typeLabel = fmt.isEmpty
            ? (item.isVideo ? '视频' : '音频')
            : '${item.isVideo ? '视频' : '音频'} · $fmt';

        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: InsetSectionCard(
            padding: const EdgeInsets.all(16),
            children: [
              StreamBuilder<Duration>(
                stream: playback.positionStream,
                builder: (context, snap) {
                  final pos = snap.data ?? playback.currentPosition;
                  final dur = playback.currentDuration;
                  final hasDur = dur.inMilliseconds > 0;
                  final ratio = hasDur
                      ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
                      : 0.0;
                  final pct = (ratio * 100).round();

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(AppIcons.clock, size: 16, color: accentText),
                          const SizedBox(width: 6),
                          Text(
                            '继续播放',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: accentText,
                              letterSpacing: 0.4,
                            ),
                          ),
                          const Spacer(),
                          ToneBadge(label: typeLabel, accent: true),
                          if (hasDur) ...[
                            const SizedBox(width: 6),
                            ToneBadge(label: '$pct%'),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Container(
                            width: 50,
                            height: 50,
                            decoration: BoxDecoration(
                              color: sand,
                              borderRadius: BorderRadius.circular(13),
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              item.isVideo ? AppIcons.movie : AppIcons.musicNote,
                              color: accent,
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    height: 1.3,
                                    color: ink,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '${item.isVideo ? '视频' : '音频'} · ${item.parent}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, color: muted),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (hasDur) ...[
                        const SizedBox(height: 12),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: ratio,
                            minHeight: 4,
                            backgroundColor: sandDeep,
                            valueColor: AlwaysStoppedAnimation(accent),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              formatDuration(pos),
                              style: TextStyle(
                                fontSize: 12,
                                color: accentText,
                                fontFeatures: kTabularFigures,
                              ),
                            ),
                            Text(
                              formatDuration(dur),
                              style: TextStyle(
                                fontSize: 12,
                                color: muted,
                                fontFeatures: kTabularFigures,
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              icon: const Icon(AppIcons.play, size: 20),
                              label: const Text('继续播放'),
                              onPressed: () => _onPrimaryTap(playback, item),
                            ),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton(
                            onPressed: () => ref.read(tabIndexProvider.notifier).set(1),
                            child: const Text('浏览文件'),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.history, required this.onTap});
  final PlayHistory history;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final sand = AppPalette.sandOf(context);
    final muted = AppPalette.mutedOf(context);
    final ink = AppPalette.inkOf(context);
    final parent = _parentName(history.path);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: sand,
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: Icon(
                history.isVideo ? AppIcons.movie : AppIcons.musicNote,
                size: 17,
                color: muted,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    history.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: ink),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    parent,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _relativeTime(history.playedAt),
              style: TextStyle(fontSize: 12, color: muted, fontFeatures: kTabularFigures),
            ),
          ],
        ),
      ),
    );
  }

  String _parentName(String path) {
    final i = path.lastIndexOf('/');
    if (i <= 0) return '网盘根目录';
    final dir = path.substring(0, i);
    return dir.split('/').last;
  }

  String _relativeTime(DateTime t) {
    final diff = DateTime.now().difference(t);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
    if (diff.inHours < 24) return '${diff.inHours} 小时前';
    if (diff.inDays == 1) return '昨天';
    if (diff.inDays < 7) return '${diff.inDays} 天前';
    return '${t.month}/${t.day}';
  }
}

class _PlaylistGridCard extends StatelessWidget {
  const _PlaylistGridCard({
    required this.summary,
    required this.index,
    required this.onTap,
  });

  final PlaylistSummary summary;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final surface = AppPalette.surfaceOf(context);
    final sand = AppPalette.sandOf(context);
    final sandDeep = AppPalette.sandDeepOf(context);
    final accent = AppPalette.accentOf(context);
    final success = AppPalette.successOf(context);
    final ink = AppPalette.inkOf(context);
    final muted = AppPalette.mutedOf(context);
    final playlist = summary.playlist;

    final swatches = index.isEven
        ? [accent, sand, ink]
        : [success, sandDeep, accent];

    final meta = summary.itemCount == 0
        ? '暂无文件'
        : (summary.lastPlayedName != null
            ? '共 ${summary.itemCount} 集 · 续播中'
            : '共 ${summary.itemCount} 集');

    return Material(
      color: surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: sandDeep, width: 0.8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  for (var i = 0; i < swatches.length; i++) ...[
                    if (i > 0) const SizedBox(width: 4),
                    Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: swatches[i],
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ],
                  const Spacer(),
                  Icon(AppIcons.chevronRight, size: 16, color: muted),
                ],
              ),
              const Spacer(),
              Text(
                playlist.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: ink),
              ),
              const SizedBox(height: 3),
              Text(
                meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: muted, fontFeatures: kTabularFigures),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyPlaylistsCard extends StatelessWidget {
  const _EmptyPlaylistsCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final taupe = AppPalette.taupeOf(context);
    final muted = AppPalette.mutedOf(context);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: taupe.withValues(alpha: 0.7)),
        ),
        child: Center(
          child: Text(
            '还没有播单，去"播单"tab 新建一个吧',
            style: TextStyle(fontSize: 13, color: muted),
          ),
        ),
      ),
    );
  }
}
