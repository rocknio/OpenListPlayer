/// 播单详情：按本播单的独立进度续播（记住播到哪个文件 + 文件的哪一秒）、拖动排序（长按整行或
/// 行尾手柄）、移出条目（左滑或行尾「更多」菜单——不只靠手势）；加载中 / 出错 / 为空分开呈现。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../core/playlist_resume.dart';
import '../../data/app_database.dart';
import '../../providers.dart';
import '../app_theme.dart';
import '../browser/browser_page.dart';
import '../icons.dart';
import '../player/audio_page.dart';
import '../player/player_screen.dart';
import '../widgets.dart';

class PlaylistDetailPage extends ConsumerStatefulWidget {
  const PlaylistDetailPage({super.key, required this.playlistId, required this.playlistName});
  final int playlistId;
  final String playlistName;

  @override
  ConsumerState<PlaylistDetailPage> createState() => _PlaylistDetailPageState();
}

class _PlaylistDetailPageState extends ConsumerState<PlaylistDetailPage> {
  /// 三个流只建一次：避免外层流每次刷新都让内层重新订阅、重新查库（读取出错后重试时才重建）
  late Stream<PlaylistState?> _stateStream;
  late Stream<List<PlaylistProgress>> _progressStream;
  late Stream<List<PlaylistItem>> _itemsStream;
  bool _openingPlayer = false;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  void _subscribe() {
    final db = ref.read(dbProvider);
    _stateStream = db.playlistStateStream(widget.playlistId);
    _progressStream = db.playlistProgressesStream(widget.playlistId);
    _itemsStream = db.playlistItemsStream(widget.playlistId);
  }

  /// 读取失败后重试：换三条新的流重新订阅。
  void _retryLoad() => setState(_subscribe);

  Future<void> _play(List<PlaylistItem> items, int startIndex) async {
    if (_openingPlayer || items.isEmpty) return;
    _openingPlayer = true;
    try {
      final playback = ref.read(playbackProvider);
      final queue = items
          .map((e) => QueueItem(
                path: e.path,
                name: e.name,
                isVideo: e.isVideo,
                size: e.size,
                thumb: e.thumb,
              ))
          .toList();
      final safeStart = startIndex.clamp(0, queue.length - 1);
      // 播放 = 复制为"正在播放"队列（播单本体不动），带来源 id 以使用本播单独立进度
      await playback.playQueue(queue, safeStart, playlistId: widget.playlistId);
      if (!mounted) return;
      final active = playback.current ?? queue[safeStart];
      await Navigator.of(context).push(buildPlayerSheetRoute<void>(
        active.isVideo ? const PlayerScreen() : const AudioPage(),
      ));
    } finally {
      _openingPlayer = false;
    }
  }

  /// 进入文件浏览器为本播单挑选文件
  Future<void> _addFiles() async {
    final addedCount = await Navigator.of(context).push<int>(MaterialPageRoute<int>(
      builder: (_) => BrowserPage(targetPlaylistId: widget.playlistId),
    ));
    if (addedCount != null && mounted) {
      final msg = addedCount > 0 ? '已添加 $addedCount 个文件到播单' : '所选文件已在播单中';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.playlistName, style: const TextStyle(fontWeight: FontWeight.w600)),
        actions: [
          IconButton(
            icon: const Icon(AppIcons.add),
            tooltip: '添加文件',
            onPressed: _addFiles,
          ),
        ],
      ),
      // 续播指针（播到哪个文件）+ 每个文件的断点（播到哪一秒）+ 条目列表，三者合并后定位续播起点
      body: StreamBuilder<PlaylistState?>(
        stream: _stateStream,
        builder: (context, stateSnap) => StreamBuilder<List<PlaylistProgress>>(
          stream: _progressStream,
          builder: (context, progressSnap) => StreamBuilder<List<PlaylistItem>>(
            stream: _itemsStream,
            builder: (context, snap) => _buildBody(
              // 加载中 / 出错 / 为空是三件事：没拿到数据之前转圈、出错给重试，别都显示成「播单为空」
              loading: snap.connectionState == ConnectionState.waiting && !snap.hasData,
              failed: snap.hasError,
              items: snap.data ?? [],
              progress: {for (final p in progressSnap.data ?? []) p.path: p},
              lastPlayedPath: stateSnap.data?.path,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody({
    required bool loading,
    required bool failed,
    required List<PlaylistItem> items,
    required Map<String, PlaylistProgress> progress,
    required String? lastPlayedPath,
  }) {
    final db = ref.read(dbProvider);
    if (loading) return const ListStatePlaceholder(error: null);
    if (failed) return ListStatePlaceholder(error: '播单读取失败，请重试', onRetry: _retryLoad);
    if (items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('播单为空'),
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(AppIcons.add),
              label: const Text('添加文件'),
              onPressed: _addFiles,
            ),
          ],
        ),
      );
    }
    final resume = locatePlaylistResume(
      paths: [for (final it in items) it.path],
      lastPlayedPath: lastPlayedPath,
      playedPaths: progress.keys.toSet(),
      finishedPaths: {for (final p in progress.values) if (p.finished) p.path},
    );
    final lastPlayedIndex =
        lastPlayedPath == null ? -1 : items.indexWhere((it) => it.path == lastPlayedPath);
    // 续播起点正是上次播到的文件（它还没看完）→ 顶部提示播到了哪一秒
    final lastPlayed = resume.hasProgress && resume.index == lastPlayedIndex
        ? items[lastPlayedIndex]
        : null;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              if (lastPlayed != null) ...[
                _LastPlayedCard(item: lastPlayed, progress: progress[lastPlayed.path]),
                const SizedBox(height: 12),
              ],
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      icon: const Icon(AppIcons.play),
                      label: Text(resume.hasProgress
                          ? '继续播放 (${items.length})'
                          : '播放全部 (${items.length})'),
                      onPressed: () => _play(items, resume.index),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const Icon(AppIcons.add),
                    label: const Text('添加文件'),
                    onPressed: _addFiles,
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
            itemCount: items.length,
            onReorder: (oldIndex, newIndex) async {
              if (newIndex > oldIndex) newIndex--;
              final list = [...items];
              final moved = list.removeAt(oldIndex);
              list.insert(newIndex, moved);
              await db.reorderPlaylistItems(widget.playlistId, list);
            },
            itemBuilder: (context, i) {
              final it = items[i];
              return Padding(
                key: ValueKey('pl-item-${it.id}'),
                padding: const EdgeInsets.only(bottom: 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Dismissible(
                    key: ValueKey('pl-dismiss-${it.id}'),
                    background: Container(
                      color: Theme.of(context).colorScheme.errorContainer,
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 20),
                      child: Icon(AppIcons.delete,
                          color: Theme.of(context).colorScheme.onErrorContainer),
                    ),
                    direction: DismissDirection.endToStart,
                    confirmDismiss: (_) => _confirmRemove(it),
                    onDismissed: (_) => db.removePlaylistItem(it.id),
                    child: InsetSectionCard(
                      children: [
                        _itemTile(
                          it,
                          progress[it.path],
                          isLastPlayed: i == lastPlayedIndex,
                          index: i,
                          onTap: () => _play(items, i),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// 移出播单前确认（左滑与行尾「更多」菜单共用）。
  Future<bool?> _confirmRemove(PlaylistItem it) => showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('移出播单'),
          content: Text('确定将"${it.name}"从本播单移除？（同时清除本播单内的播放进度）'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('移除'),
            ),
          ],
        ),
      );

  Widget _itemTile(
    PlaylistItem it,
    PlaylistProgress? p, {
    required bool isLastPlayed,
    required int index,
    required VoidCallback onTap,
  }) {
    final finished = p?.finished == true;
    final ratio = (p != null && p.durationMs > 0)
        ? (p.positionMs / p.durationMs).clamp(0.0, 1.0)
        : 0.0;
    final percent = (ratio * 100).round();
    // 看完的条目由「已看完」徽章说明，副标题回到文件大小（原来副标题也写一遍，同一行出现两次）；
    // 上次播到的条目行尾挂的是「上次播到」，它看没看完只能写在副标题里
    final sub = finished
        ? (isLastPlayed ? '已看完' : formatFileSize(it.size))
        : (p != null && p.durationMs > 0)
            ? '$percent% · ${formatDuration(Duration(milliseconds: p.positionMs))} / ${formatDuration(Duration(milliseconds: p.durationMs))}'
            : formatFileSize(it.size);
    final cs = Theme.of(context).colorScheme;
    final sand = AppPalette.sandOf(context);
    final accent = AppPalette.accentOf(context);
    final accentText = AppPalette.accentTextOf(context);
    final muted = AppPalette.mutedOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          dense: true,
          leading: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: isLastPlayed ? accent.withValues(alpha: 0.14) : sand,
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child: Icon(
              it.isVideo ? AppIcons.movie : AppIcons.musicNote,
              size: 18,
              color: isLastPlayed ? accent : muted,
            ),
          ),
          // 徽章挪到副标题行：行尾要放拖动手柄和「更多」菜单，标题行只留给文件名
          title: Text(
            it.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: isLastPlayed ? FontWeight.w600 : FontWeight.w500,
              color: isLastPlayed ? accentText : null,
            ),
          ),
          subtitle: Row(
            children: [
              if (isLastPlayed) ...[
                const _LastPlayedTag(),
                const SizedBox(width: 6),
              ] else if (finished) ...[
                const ToneBadge(label: '已看完', success: true, icon: AppIcons.check),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFeatures: kTabularFigures),
                ),
              ),
            ],
          ),
          // 行尾两件事都不只靠手势发现：拖动手柄（排序，长按整行也行）与「更多」菜单（移出播单，
          // 不必非得左滑）
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                label: '拖动排序',
                child: ReorderableDragStartListener(
                  index: index,
                  child: SizedBox(
                    width: 40,
                    height: 44,
                    child: Center(child: Icon(AppIcons.dragHandle, size: 20, color: muted)),
                  ),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: '更多操作',
                iconSize: 20,
                padding: EdgeInsets.zero,
                icon: Icon(AppIcons.more, color: muted),
                onSelected: (_) => _confirmRemove(it),
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'remove',
                    child: Row(
                      children: [
                        Icon(AppIcons.removeFromPlaylist, size: 20),
                        SizedBox(width: 10),
                        Text('移出播单'),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          onTap: onTap,
        ),
        if (!finished && ratio > 0)
          LinearProgressIndicator(
            value: ratio,
            minHeight: 2.5,
            color: cs.primary,
            backgroundColor: Colors.transparent,
          ),
      ],
    );
  }
}

/// 列表行上的小标签：标出上次播到的条目
class _LastPlayedTag extends StatelessWidget {
  const _LastPlayedTag();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppPalette.sandOf(context),
        borderRadius: BorderRadius.circular(999),
      ),
      // 沙胶囊上的主色文字要用文字色：accent 压在浅沙上只有 3.61:1
      child: Text(
        '上次播到',
        style: TextStyle(fontSize: 12, color: AppPalette.accentTextOf(context), fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// 顶部"上次播到"提示：播到哪个文件 + 文件的哪一秒
class _LastPlayedCard extends StatelessWidget {
  const _LastPlayedCard({required this.item, required this.progress});

  final PlaylistItem item;
  final PlaylistProgress? progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = AppPalette.accentOf(context);
    final accentText = AppPalette.accentTextOf(context);
    final p = progress;
    final hasPosition = p != null && p.durationMs > 0;
    final ratio = hasPosition ? (p.positionMs / p.durationMs).clamp(0.0, 1.0) : 0.0;
    return InsetSectionCard(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Icon(AppIcons.bookmark, size: 18, color: accent),
            const SizedBox(width: 6),
            Text('上次播到', style: theme.textTheme.titleMedium?.copyWith(color: accentText)),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          item.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w500),
        ),
        if (hasPosition) ...[
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: ratio,
            minHeight: 4,
            borderRadius: BorderRadius.circular(2),
          ),
          const SizedBox(height: 6),
          Text(
            '${formatDuration(Duration(milliseconds: p.positionMs))} / '
            '${formatDuration(Duration(milliseconds: p.durationMs))} · ${(ratio * 100).round()}%',
            style: theme.textTheme.bodySmall?.copyWith(fontFeatures: kTabularFigures),
          ),
        ],
      ],
    );
  }
}
