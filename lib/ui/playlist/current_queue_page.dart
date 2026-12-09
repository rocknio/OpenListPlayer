/// "当前播放"：把正在播放队列作为默认播单，入口条目 + 详情列表。
/// 数据来自 PlaybackController.queue（内存会话），不属于数据库播单。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../player/playback_controller.dart';
import '../../providers.dart';
import '../app_theme.dart';
import '../icons.dart';
import '../player/audio_page.dart';
import '../player/player_screen.dart';
import '../widgets.dart';

/// 播单列表顶部的默认条目："当前播放"
class CurrentPlaylistTile extends ConsumerWidget {
  const CurrentPlaylistTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(playbackProvider);
    return ListenableBuilder(
      listenable: playback,
      builder: (context, _) {
        final count = playback.queue.length;
        final current = playback.current;
        final accent = AppPalette.accentOf(context);
        final accentText = AppPalette.accentTextOf(context);
        final muted = AppPalette.mutedOf(context);
        return ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(AppIcons.playCircle, color: accent, size: 28),
          title: Text('当前播放', style: TextStyle(color: accentText, fontWeight: FontWeight.w600)),
          subtitle: Text(
            count == 0
                ? '暂无播放内容'
                : current == null
                    ? '共 $count 集'
                    : '共 $count 集 · ${current.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: muted, fontFeatures: kTabularFigures),
          ),
          trailing: Icon(AppIcons.chevronRight, size: 18, color: muted),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => const CurrentQueuePage(),
          )),
        );
      },
    );
  }
}

/// "当前播放"详情：列出正在播放队列，当前项高亮，点击跳转播放。
class CurrentQueuePage extends ConsumerStatefulWidget {
  const CurrentQueuePage({super.key});

  @override
  ConsumerState<CurrentQueuePage> createState() => _CurrentQueuePageState();
}

class _CurrentQueuePageState extends ConsumerState<CurrentQueuePage> {
  bool _opening = false;

  Future<void> _open(QueueItem item) async {
    if (!mounted) return;
    await Navigator.of(context).push(buildPlayerSheetRoute<void>(
      item.isVideo ? const PlayerScreen() : const AudioPage(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final playback = ref.watch(playbackProvider);
    final accent = AppPalette.accentOf(context);
    final accentText = AppPalette.accentTextOf(context);
    final ink = AppPalette.inkOf(context);
    final muted = AppPalette.mutedOf(context);
    final sand = AppPalette.sandOf(context);
    final sandDeep = AppPalette.sandDeepOf(context);

    return Scaffold(
      appBar: AppBar(title: const Text('当前播放', style: TextStyle(fontWeight: FontWeight.w600))),
      body: ListenableBuilder(
        listenable: playback,
        builder: (context, _) {
          final queue = playback.queue;
          if (queue.isEmpty) {
            return Center(
              child: Text('暂无正在播放的内容', style: TextStyle(color: muted)),
            );
          }
          final isPlaying = playback.status == PlaybackStatus.playing;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Text(
                      '正在播放队列',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: muted),
                    ),
                    const SizedBox(width: 8),
                    ToneBadge(label: '共 ${queue.length} 集'),
                  ],
                ),
              ),
              InsetSectionCard(
                children: [
                  for (var i = 0; i < queue.length; i++) ...[
                    if (i > 0) Divider(height: 1, indent: 64, color: sandDeep),
                    _queueRow(
                      context,
                      playback: playback,
                      item: queue[i],
                      index: i,
                      isCurrent: i == playback.index,
                      isPlaying: isPlaying,
                      accent: accent,
                      accentText: accentText,
                      ink: ink,
                      muted: muted,
                      sand: sand,
                    ),
                  ],
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _queueRow(
    BuildContext context, {
    required PlaybackController playback,
    required QueueItem item,
    required int index,
    required bool isCurrent,
    required bool isPlaying,
    required Color accent,
    required Color accentText,
    required Color ink,
    required Color muted,
    required Color sand,
  }) {
    return InkWell(
      onTap: () async {
        if (_opening) return;
        _opening = true;
        try {
          if (!isCurrent) {
            await playback.jumpTo(index);
          } else if (playback.status == PlaybackStatus.idle) {
            await playback.resumeSession();
          }
          final active = playback.current ?? item;
          await _open(active);
        } finally {
          _opening = false;
        }
      },
      child: Container(
        color: isCurrent ? accent.withValues(alpha: 0.08) : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: isCurrent ? accent.withValues(alpha: 0.14) : sand,
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: isCurrent
                  ? PlayingWaveBars(playing: isPlaying, color: accent, size: 16)
                  : Icon(
                      item.isVideo ? AppIcons.movie : AppIcons.musicNote,
                      size: 18,
                      color: muted,
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w500,
                      color: isCurrent ? accentText : ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _sourceOf(item),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                ],
              ),
            ),
            // 队列可编辑：每一项都能直接移出（只动播放队列，不动播单本身）
            IconButton(
              tooltip: '从队列移除',
              iconSize: 18,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              icon: Icon(AppIcons.close, color: muted),
              onPressed: () => playback.removeFromQueue(index),
            ),
          ],
        ),
      ),
    );
  }

  String _sourceOf(QueueItem item) =>
      item.parent == '/' ? '网盘根目录' : item.parent.split('/').last;
}
