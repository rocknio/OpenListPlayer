/// "添加到播单"底部弹层：选已有播单或新建，统一暖陶卡片与顶部拖拽条风格。
/// 弹层里的错误提示画在弹层内部——Scaffold 的 SnackBar 会被弹层自己盖住，用户根本看不到。
library;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../data/app_database.dart';
import '../app_theme.dart';
import '../icons.dart';
import '../widgets.dart';

/// 返回实际新增的条目数；用户取消返回 null。
Future<int?> showAddToPlaylistSheet(
    BuildContext context, AppDatabase db, List<QueueItem> items) async {
  if (items.isEmpty) return null;
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.72),
    builder: (context) => _AddToPlaylistSheet(db: db, items: items),
  );
}

class _AddToPlaylistSheet extends StatefulWidget {
  const _AddToPlaylistSheet({required this.db, required this.items});
  final AppDatabase db;
  final List<QueueItem> items;

  @override
  State<_AddToPlaylistSheet> createState() => _AddToPlaylistSheetState();
}

class _AddToPlaylistSheetState extends State<_AddToPlaylistSheet> {
  final _newNameCtrl = TextEditingController();
  late Stream<List<PlaylistSummary>> _summariesStream;
  bool _submitting = false;

  /// 画在弹层内部的错误提示（添加失败 / 创建失败 / 名字为空）。
  String? _errorText;

  void _fail(String message) {
    if (mounted) setState(() => _errorText = message);
  }

  @override
  void initState() {
    super.initState();
    _summariesStream = widget.db.playlistSummariesStream();
  }

  @override
  void dispose() {
    _newNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _addTo(int playlistId) async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    try {
      final count = await widget.db.addItemsToPlaylist(playlistId, widget.items);
      if (mounted) Navigator.of(context).pop(count);
    } catch (e) {
      // 异常原文只进日志：界面上给一句人话
      debugPrint('[OLP] addToPlaylist failed: $e');
      _fail('添加失败，请重试');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _createAndAdd() async {
    if (_submitting) return;
    final trimmed = _newNameCtrl.text.trim();
    setState(() => _errorText = null);
    // 名字为空不悄悄吞掉（原来点了没反应）：在弹层里说明原因
    if (trimmed.isEmpty) {
      _fail('请输入新播单的名称');
      return;
    }
    final name = trimmed.length > 100 ? trimmed.substring(0, 100) : trimmed;
    setState(() => _submitting = true);
    try {
      final id = await widget.db.createPlaylist(name);
      final count = await widget.db.addItemsToPlaylist(id, widget.items);
      if (mounted) Navigator.of(context).pop(count);
    } catch (e) {
      debugPrint('[OLP] createPlaylist failed: $e');
      _fail('创建失败，请重试');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final accent = AppPalette.accentOf(context);
    final sand = AppPalette.sandOf(context);
    final sandDeep = AppPalette.sandDeepOf(context);
    final ink = AppPalette.inkOf(context);
    final muted = AppPalette.mutedOf(context);

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, 16 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetDragHandle(),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '添加 ${widget.items.length} 个文件到播单',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: ink),
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  icon: Icon(AppIcons.close, size: 20, color: muted),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            if (_errorText != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  _errorText!,
                  style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 6),
            Flexible(
              child: StreamBuilder<List<PlaylistSummary>>(
                stream: _summariesStream,
                builder: (context, snap) {
                  // 加载中 / 出错 / 为空分开画
                  final placeholder = streamPlaceholder(
                    context,
                    snap,
                    onRetry: () => setState(
                      () => _summariesStream = widget.db.playlistSummariesStream(),
                    ),
                  );
                  if (placeholder != null) return placeholder;
                  final list = snap.data ?? [];
                  if (list.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        '还没有播单，在下方新建一个吧',
                        style: TextStyle(color: muted, fontSize: 13),
                      ),
                    );
                  }
                  return SingleChildScrollView(
                    child: InsetSectionCard(
                      children: [
                        for (var i = 0; i < list.length; i++) ...[
                          if (i > 0) Divider(height: 1, indent: 60, color: sandDeep),
                          InkWell(
                            onTap: _submitting ? null : () => _addTo(list[i].playlist.id),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                              child: Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: sand,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    alignment: Alignment.center,
                                    child: Icon(AppIcons.playlistPlay, size: 20, color: accent),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          list[i].playlist.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w500,
                                            color: ink,
                                          ),
                                        ),
                                        Text(
                                          '共 ${list[i].itemCount} 集',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: muted,
                                            fontFeatures: kTabularFigures,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(AppIcons.chevronRight, size: 18, color: muted),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _newNameCtrl,
                    enabled: !_submitting,
                    maxLength: 100,
                    decoration: const InputDecoration(
                      labelText: '新播单名称',
                      counterText: '',
                      isDense: true,
                    ),
                    onSubmitted: (_) => _createAndAdd(),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  icon: const Icon(AppIcons.add, size: 18),
                  label: const Text('新建并添加'),
                  onPressed: _submitting ? null : _createAndAdd,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
