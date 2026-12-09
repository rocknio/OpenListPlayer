/// 播单列表页：暖陶分组卡片、新建、进入详情、重命名、删除；加载中 / 出错 / 为空分开呈现。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/app_database.dart';
import '../../providers.dart';
import '../app_theme.dart';
import '../icons.dart';
import '../widgets.dart';
import 'current_queue_page.dart';
import 'playlist_detail_page.dart';

class PlaylistsPage extends ConsumerStatefulWidget {
  const PlaylistsPage({super.key});

  @override
  ConsumerState<PlaylistsPage> createState() => _PlaylistsPageState();
}

class _PlaylistsPageState extends ConsumerState<PlaylistsPage> {
  AppDatabase? _cachedDb;
  Stream<List<PlaylistSummary>>? _playlistsStream;

  /// 播单列表的滚动控制器：重复点击「播单」tab 时滚回顶部。
  final _scrollCtrl = ScrollController();

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  /// 重复点击「播单」tab：滚回顶部。
  void _scrollToTop() {
    if (!_scrollCtrl.hasClients) return;
    _scrollCtrl.animateTo(
      0,
      duration: isReducedMotion(context) ? Duration.zero : const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  /// 读取出错后重试：换一条新的流重新订阅。
  void _reload() => setState(() {
        _cachedDb = null;
        _playlistsStream = null;
      });

  Stream<List<PlaylistSummary>> _streamFor(AppDatabase db) {
    if (!identical(_cachedDb, db) || _playlistsStream == null) {
      _cachedDb = db;
      _playlistsStream = db.playlistSummariesStream();
    }
    return _playlistsStream!;
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(dbProvider);
    final playback = ref.watch(playbackProvider);
    final sand = AppPalette.sandOf(context);
    final sandDeep = AppPalette.sandDeepOf(context);
    final accent = AppPalette.accentOf(context);
    final ink = AppPalette.inkOf(context);
    final muted = AppPalette.mutedOf(context);
    ref.listen<int>(scrollToTopTickProvider, (_, _) => _scrollToTop());

    return Scaffold(
      appBar: AppBar(title: const Text('播单', style: TextStyle(fontWeight: FontWeight.w600))),
      floatingActionButton: ListenableBuilder(
        listenable: playback,
        builder: (context, _) => Padding(
          padding: EdgeInsets.only(bottom: playback.current != null ? 8 : 0),
          child: FloatingActionButton.extended(
            icon: const Icon(AppIcons.add),
            label: const Text('新建播单'),
            onPressed: () => _create(context, db),
          ),
        ),
      ),
      // 右下角悬着「新建播单」按钮：列表尾部留出 88（按钮高 56 + 边距），末张卡片不被盖住
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            child: InsetSectionCard(
              children: const [
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                  child: CurrentPlaylistTile(),
                ),
              ],
            ),
          ),
          Expanded(
            child: StreamBuilder<List<PlaylistSummary>>(
              stream: _streamFor(db),
              builder: (context, snap) {
                // 加载中 / 出错 / 为空分开画：出错时不再看起来像「没有播单」
                final placeholder = streamPlaceholder(context, snap, onRetry: _reload);
                if (placeholder != null) return placeholder;
                final list = snap.data ?? [];
                if (list.isEmpty) {
                  return Center(
                    child: Text(
                      '还没有播单\n点右下角新建，进入播单后可添加文件',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: muted, height: 1.6),
                    ),
                  );
                }
                return ListView.separated(
                  controller: _scrollCtrl,
                  // 尾部 88：给悬浮的「新建播单」按钮让位
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, i) {
                    final summary = list[i];
                    final p = summary.playlist;
                    final meta = summary.itemCount == 0
                        ? '暂无文件 · ${_fmtDate(p.createdAt)}'
                        : (summary.lastPlayedName != null
                            ? '共 ${summary.itemCount} 集 · 续播：${summary.lastPlayedName}'
                            : '共 ${summary.itemCount} 集 · ${_fmtDate(p.createdAt)}');
                    return InsetSectionCard(
                      children: [
                        InkWell(
                          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) =>
                                PlaylistDetailPage(playlistId: p.id, playlistName: p.name),
                          )),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                            child: Row(
                              children: [
                                // 叠层封面感图标
                                SizedBox(
                                  width: 44,
                                  height: 44,
                                  child: Stack(
                                    children: [
                                      Positioned(
                                        top: 0,
                                        left: 4,
                                        right: 4,
                                        child: Container(
                                          height: 8,
                                          decoration: BoxDecoration(
                                            color: sandDeep,
                                            borderRadius: const BorderRadius.vertical(
                                              top: Radius.circular(6),
                                            ),
                                          ),
                                        ),
                                      ),
                                      Positioned(
                                        top: 5,
                                        left: 0,
                                        right: 0,
                                        bottom: 0,
                                        child: Container(
                                          decoration: BoxDecoration(
                                            color: sand,
                                            borderRadius: BorderRadius.circular(11),
                                          ),
                                          alignment: Alignment.center,
                                          child: Icon(
                                            AppIcons.playlist,
                                            size: 20,
                                            color: accent,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        p.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: ink,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        meta,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: muted,
                                          fontFeatures: kTabularFigures,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                PopupMenuButton<String>(
                                  tooltip: '更多操作',
                                  icon: Icon(AppIcons.more, color: muted),
                                  onSelected: (action) {
                                    if (action == 'rename') _rename(context, db, p);
                                    if (action == 'delete') _delete(context, db, p);
                                  },
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(value: 'rename', child: Text('重命名')),
                                    PopupMenuItem(value: 'delete', child: Text('删除播单')),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} 创建';

  Future<void> _create(BuildContext context, AppDatabase db) async {
    final name = await _promptName(context, title: '新建播单');
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty) return;
    final safeName = trimmed.length > 100 ? trimmed.substring(0, 100) : trimmed;
    await db.createPlaylist(safeName);
  }

  Future<void> _rename(BuildContext context, AppDatabase db, Playlist p) async {
    final name = await _promptName(context, title: '重命名播单', initial: p.name);
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty) return;
    final safeName = trimmed.length > 100 ? trimmed.substring(0, 100) : trimmed;
    await db.renamePlaylist(p.id, safeName);
  }

  Future<void> _delete(BuildContext context, AppDatabase db, Playlist p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除播单'),
        content: Text('确定删除播单"${p.name}"吗？其中的文件不会被删除。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok == true) await db.deletePlaylist(p.id);
  }

  Future<String?> _promptName(
    BuildContext context, {
    required String title,
    String? initial,
  }) {
    return showDialog<String>(
      context: context,
      builder: (context) => _PlaylistNameDialog(title: title, initial: initial),
    );
  }
}

class _PlaylistNameDialog extends StatefulWidget {
  const _PlaylistNameDialog({required this.title, this.initial});

  final String title;
  final String? initial;

  @override
  State<_PlaylistNameDialog> createState() => _PlaylistNameDialogState();
}

class _PlaylistNameDialogState extends State<_PlaylistNameDialog> {
  late final TextEditingController _ctrl;
  String? _error;

  /// 空名字不悄悄吞掉：留在对话框里说明原因（原来点了没反应）。
  void _submit() {
    if (_ctrl.text.trim().isEmpty) {
      setState(() => _error = '请输入播单名称');
      return;
    }
    Navigator.pop(context, _ctrl.text);
  }

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initial ?? '');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        // 留着字数计数：超过 100 个字会被截断，得让人看见
        maxLength: 100,
        decoration: InputDecoration(hintText: '播单名称', errorText: _error, isDense: true),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(onPressed: _submit, child: const Text('确定')),
      ],
    );
  }
}
