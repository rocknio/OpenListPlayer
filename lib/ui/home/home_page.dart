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
        content: const Text('仅清空历史记录列表，不影响各文件的播放进度和播单。'),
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
    final playback = ref.watch(playbackProvider);
    final openP2pActive = ref.watch(settingsProvider.select((s) => s.openP2p.isActive));
    final tunnel = ref.watch(tunnelLinkProvider);
    final node = ref.watch(nodeManagerProvider);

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
      body: ListenableBuilder(
        listenable: playback,
        builder: (context, _) {
          // 首页在 idle 态展示顶部续播英雄卡并隐藏 MiniPlayerBar；开播后由 MiniPlayerBar 接管
          final showMiniHere = playback.current != null && playback.status != PlaybackStatus.idle;
          final bottomPad = showMiniHere ? kMiniPlayerReservedPadding : 24.0;
          final textScale = MediaQuery.textScalerOf(context).scale(14) / 14.0;
          final gridCardHeight = (108.0 * textScale.clamp(1.0, 1.65)).roundToDouble();
          return ListView(
            padding: EdgeInsets.fromLTRB(16, 6, 16, bottomPad),
            children: [
              // 横幅常驻挂载（激活时）：连接中展示阶段推进，连通确认 2 秒后自动收起
              if (openP2pActive)
                _TunnelBanner(
                  state: tunnel,
                  nodeState: node,
                  onReconnect: () {
                    unawaited(ref.read(nodeManagerProvider.notifier).onAppResumed());
                    ref.read(tunnelLinkProvider.notifier).refreshNow();
                  },
                ),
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
                        trailing: TextButton(
                          onPressed: () => _clearHistory(db),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          child: Text(
                            '清空',
                            style: TextStyle(fontSize: 12, color: AppPalette.mutedOf(context)),
                          ),
                        ),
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
                trailing: TextButton(
                  onPressed: () => ref.read(tabIndexProvider.notifier).set(2),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: Text(
                    '全部',
                    style: TextStyle(fontSize: 12, color: AppPalette.mutedOf(context)),
                  ),
                ),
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
          );
        },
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

  @override
  Widget build(BuildContext context) {
    final sand = AppPalette.sandOf(context);
    final ink = AppPalette.inkOf(context);
    final latency = status == _PillStatus.online ? formatLatency(latencyMs) : null;
    final text = latency == null ? label : '$label · $latency';
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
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
    );
  }
}

/// 隧道横幅的模式：隐藏 / 连接中 / 连通确认 / 断开。
enum _BannerMode { hidden, connecting, success, offline }

/// 内网穿透状态横幅：连接中由节点事件驱动四步 stepper（M7），连通先转绿色
/// 确认态停留 2 秒再平滑收起（M8），断开显示原因与「重新连接」。
class _TunnelBanner extends StatefulWidget {
  const _TunnelBanner({
    required this.state,
    required this.nodeState,
    required this.onReconnect,
  });

  final TunnelLinkState state;
  final NodeState nodeState;
  final VoidCallback onReconnect;

  @override
  State<_TunnelBanner> createState() => _TunnelBannerState();
}

class _TunnelBannerState extends State<_TunnelBanner> {
  /// 连通确认态的停留时长：给一次明确的「连上了」反馈，再退到低存在感的胶囊。
  static const Duration confirmHold = Duration(seconds: 2);

  _BannerMode _mode = _BannerMode.hidden;
  TunnelPhase? _lastPhase;
  Timer? _confirmTimer;
  Timer? _stallTimer;
  DateTime? _stallScheduledAt;
  final TunnelStageTracker _tracker = TunnelStageTracker();
  TunnelStageView _stageView = const TunnelStageView(completed: 0, stalled: false);

  /// 停滞安抚是否已触发：由一次性 Timer 置位（Widget 测试的 fake 时钟与
  /// tracker 的真实 DateTime.now 不同步，以 Timer 为准；生产环境两者同源互为兜底）。
  bool _stalled = false;
  int _lastCompleted = -1;

  @override
  void initState() {
    super.initState();
    _syncMode(initial: true);
  }

  @override
  void didUpdateWidget(_TunnelBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncMode();
  }

  @override
  void dispose() {
    _confirmTimer?.cancel();
    _stallTimer?.cancel();
    super.dispose();
  }

  /// 相位驱动的模式机（由 didUpdateWidget / initState 触发，之后紧跟一次 build）。
  void _syncMode({bool initial = false}) {
    final oldMode = _mode;
    final phase = widget.state.phase;
    final wasOnline = _lastPhase == TunnelPhase.online;
    _lastPhase = phase;
    switch (phase) {
      case TunnelPhase.online:
        if (_mode == _BannerMode.success) break; // 确认展示中，等停留计时收尾
        _confirmTimer?.cancel();
        _stallTimer?.cancel();
        _tracker.reset();
        _stalled = false;
        _lastCompleted = -1;
        // 刚从连接中转来才展示确认；挂载时已在线（热恢复）不闪横幅
        final justConnected = !wasOnline && !initial;
        _mode = justConnected ? _BannerMode.success : _BannerMode.hidden;
        if (justConnected) {
          _confirmTimer = Timer(confirmHold, () {
            if (!mounted) return;
            setState(() => _mode = _BannerMode.hidden);
          });
        }
      case TunnelPhase.connecting:
      case TunnelPhase.idle:
        _confirmTimer?.cancel();
        _mode = _BannerMode.connecting;
      case TunnelPhase.offline:
        // 建立期（从未连通过、节点没报错、对端没下线）：冷启动首轮 ping 会在
        // 节点端口就绪前被拒，属正常时序，继续按连接中展示 stepper、不打断阶段跟踪
        if (_establishingOf(widget.state, widget.nodeState)) {
          _confirmTimer?.cancel();
          _mode = _BannerMode.connecting;
          break;
        }
        _confirmTimer?.cancel();
        _stallTimer?.cancel();
        _tracker.reset();
        _stalled = false;
        _lastCompleted = -1;
        _mode = _BannerMode.offline;
    }
    if (_mode != oldMode) {
      debugPrint(
        '[OLP] banner: $oldMode -> $_mode'
        '（phase=${widget.state.phase}, everOnline=${widget.state.everOnline}）',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = isReducedMotion(context);
    final Widget content = switch (_mode) {
      _BannerMode.hidden => const SizedBox.shrink(),
      _BannerMode.connecting => _connectingCard(context),
      _BannerMode.success => _successCard(context),
      _BannerMode.offline => _offlineCard(context),
    };
    // 收起/展开由外层高度动画承担，三态之间淡切；横幅自带底部 12 间距随收起一并归零
    return AnimatedSize(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: reduced ? Duration.zero : const Duration(milliseconds: 200),
        child: KeyedSubtree(key: ValueKey(_mode), child: content),
      ),
    );
  }

  Widget _connectingCard(BuildContext context) {
    final status = widget.nodeState.status;
    _stageView = _tracker.track(
      nodeRunning: widget.nodeState.running,
      signedIn: status.signedIn,
      tunnelEstablished:
          status.listening || status.directConnected || status.relayConnected,
    );
    if (_stageView.completed != _lastCompleted) {
      // 阶段推进：撤下安抚提示并重新安排停滞检查
      _lastCompleted = _stageView.completed;
      _stalled = false;
    }
    final stalled = _stalled || _stageView.stalled;
    _scheduleStallCheck();

    final ink = AppPalette.inkOf(context);
    final muted = AppPalette.mutedOf(context);
    return _BannerCard(
      color: AppPalette.sandOf(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              BreathingIcon(icon: AppIcons.cloud, size: 18, color: ink),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '正在建立内网穿透…',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '冷启动打洞约 10~25 秒，连通后自动收起',
            style: TextStyle(fontSize: 12, color: muted),
          ),
          const SizedBox(height: 12),
          _TunnelStageBar(completed: _stageView.completed),
          if (stalled) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(AppIcons.help, size: 13, color: muted),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    '这一步比平时久，通常与网络环境有关',
                    style: TextStyle(fontSize: 11, color: muted),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _successCard(BuildContext context) {
    final success = AppPalette.successOf(context);
    final ink = AppPalette.inkOf(context);
    final muted = AppPalette.mutedOf(context);
    final latency = formatLatency(widget.state.latencyMs);
    return _BannerCard(
      color: success.withValues(alpha: 0.16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(AppIcons.check, size: 19, color: success),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '内网穿透已连通',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            latency == null ? '隧道已就绪' : '隧道已就绪 · 延迟 $latency',
            style: TextStyle(fontSize: 12, color: muted, fontFeatures: kTabularFigures),
          ),
          const SizedBox(height: 12),
          const _TunnelStageBar(completed: 3, success: true),
        ],
      ),
    );
  }

  Widget _offlineCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final onTone = cs.onErrorContainer;
    final nodeError = widget.nodeState.lastError;
    return _BannerCard(
      color: cs.errorContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(AppIcons.cloud, size: 18, color: onTone),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '内网穿透未连通',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: onTone),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            nodeError ?? widget.state.detail,
            style: TextStyle(fontSize: 12, color: onTone),
          ),
          const SizedBox(height: 10),
          FilledButton.tonal(
            onPressed: widget.onReconnect,
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            ),
            child: const Text('重新连接'),
          ),
        ],
      ),
    );
  }

  /// 安排一次性的停滞检查：到阈值后若还在连接中就刷新出安抚行。
  void _scheduleStallCheck() {
    final enteredAt = _tracker.enteredAt;
    if (enteredAt == null || identical(enteredAt, _stallScheduledAt)) return;
    _stallScheduledAt = enteredAt;
    _stallTimer?.cancel();
    _stallTimer = Timer(
      TunnelStageTracker.stallWarnAfter + const Duration(milliseconds: 200),
      () {
        if (!mounted || _mode != _BannerMode.connecting) return;
        setState(() => _stalled = true); // 显示安抚行
      },
    );
  }
}

/// 横幅卡片统一外壳（自带底部 12 间距，随收起动画一并归零）。
class _BannerCard extends StatelessWidget {
  const _BannerCard({required this.color, required this.child});
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(16)),
        child: child,
      ),
    );
  }
}

/// 连接阶段水平 stepper（M7）：完成=鼠尾草绿实心点、当前=陶土点+外扩脉冲环、
/// 未到=空心；成功态整条转绿、打勾按 40ms 交错弹入。禁动效时全部静态。
class _TunnelStageBar extends StatefulWidget {
  const _TunnelStageBar({required this.completed, this.success = false});

  /// 已完成的阶段数（0~3）；「验证连通」为当前步时传 3。
  final int completed;
  final bool success;

  @override
  State<_TunnelStageBar> createState() => _TunnelStageBarState();
}

class _TunnelStageBarState extends State<_TunnelStageBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _disableAnimations = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _syncAnimation();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disabled = MediaQuery.disableAnimationsOf(context);
    if (disabled == _disableAnimations) return;
    _disableAnimations = disabled;
    _syncAnimation();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _syncAnimation() {
    if (widget.success) {
      if (_disableAnimations) {
        _ctrl
          ..stop()
          ..value = 1;
      } else {
        // 打勾交错弹入一次性播放，之后停在满格
        _ctrl.forward(from: 0);
      }
    } else if (_disableAnimations) {
      if (_ctrl.isAnimating) _ctrl.stop();
    } else if (!_ctrl.isAnimating) {
      // 连接中：当前点外扩脉冲环循环
      _ctrl.repeat();
    }
  }

  @override
  Widget build(BuildContext context) {
    final pulsing = !_disableAnimations && !widget.success && _ctrl.isAnimating;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 28,
          child: AnimatedBuilder(
            animation: _ctrl,
            builder: (_, _) => CustomPaint(
              painter: _StageBarPainter(
                completed: widget.completed,
                success: widget.success,
                t: _ctrl.value,
                ringT: pulsing ? _ctrl.value : null,
                successColor: AppPalette.successOf(context),
                accentColor: AppPalette.accentOf(context),
                pendingColor: AppPalette.sandDeepOf(context),
                onDotColor: AppPalette.bgOf(context),
              ),
            ),
          ),
        ),
        const SizedBox(height: 7),
        Row(
          children: [
            for (var i = 0; i < TunnelStage.values.length; i++)
              Expanded(
                child: Center(
                  child: Text(
                    TunnelStage.values[i].label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: widget.success || i != widget.completed
                          ? FontWeight.w500
                          : FontWeight.w600,
                      color: widget.success
                          ? AppPalette.successOf(context)
                          : (i == widget.completed
                              ? AppPalette.inkOf(context)
                              : AppPalette.mutedOf(context)),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _StageBarPainter extends CustomPainter {
  const _StageBarPainter({
    required this.completed,
    required this.success,
    required this.t,
    required this.ringT,
    required this.successColor,
    required this.accentColor,
    required this.pendingColor,
    required this.onDotColor,
  });

  final int completed;
  final bool success;

  /// 成功态打勾交错进度（0~1）。
  final double t;

  /// 当前点脉冲环相位；null 表示不画（禁动效 / 成功态）。
  final double? ringT;

  final Color successColor;
  final Color accentColor;
  final Color pendingColor;

  /// 打勾线条颜色（浅色用页面底色、深色用深底，绿点上对比清晰）。
  final Color onDotColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final centers = [
      for (var i = 0; i < 4; i++) Offset(size.width * (i + 0.5) / 4, cy),
    ];

    // 连线：已走过的段转绿（success 态整条绿）
    final linePaint = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 3; i++) {
      linePaint.color = (success || i < completed) ? successColor : pendingColor;
      canvas.drawLine(centers[i], centers[i + 1], linePaint);
    }

    for (var i = 0; i < 4; i++) {
      if (success || i < completed) {
        final scale = success ? _easeOutBack(_stagger(t, i)) : 1.0;
        if (scale <= 0) continue;
        final r = 5.5 * scale;
        canvas.drawCircle(centers[i], r, Paint()..color = successColor);
        if (success && scale > 0.6) {
          _drawCheck(canvas, centers[i], r * 0.62);
        }
      } else if (i == completed) {
        // 当前点：陶土实心 + 外扩脉冲环
        canvas.drawCircle(centers[i], 6.5, Paint()..color = accentColor);
        final ring = ringT;
        if (ring != null) {
          canvas.drawCircle(
            centers[i],
            6.5 + 6.5 * ring,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5
              ..color = accentColor.withValues(alpha: 0.5 * (1 - ring)),
          );
        }
      } else {
        canvas.drawCircle(
          centers[i],
          5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = pendingColor,
        );
      }
    }
  }

  void _drawCheck(Canvas canvas, Offset c, double half) {
    final path = Path()
      ..moveTo(c.dx - half, c.dy)
      ..lineTo(c.dx - half * 0.15, c.dy + half * 0.75)
      ..lineTo(c.dx + half, c.dy - half * 0.7);
    canvas.drawPath(
      path,
      Paint()
        ..color = onDotColor
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );
  }

  /// 第 i 个点的打勾交错进度：每点延迟 40ms、自身 220ms。
  static double _stagger(double t, int i) =>
      ((t * 1200 - 40.0 * i) / 220).clamp(0.0, 1.0);

  static double _easeOutBack(double x) {
    const c1 = 1.70158;
    const c3 = c1 + 1;
    final y = x - 1;
    return 1 + c3 * y * y * y + c1 * y * y;
  }

  @override
  bool shouldRepaint(_StageBarPainter old) =>
      old.completed != completed ||
      old.success != success ||
      old.t != t ||
      old.ringT != ringT ||
      old.successColor != successColor ||
      old.accentColor != accentColor ||
      old.pendingColor != pendingColor ||
      old.onDotColor != onDotColor;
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
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: ink),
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
