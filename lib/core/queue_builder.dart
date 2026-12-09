/// 队列构建：目录条目 → "正在播放"队列（同目录非递归、整体替换语义）。
library;

import 'media_types.dart';
import 'models.dart';
import 'natural_sort.dart';

/// 拼接网盘路径（dirPath 以 / 开头，根目录为 /）
String joinPath(String dir, String name) =>
    dir == '/' ? '/$name' : '$dir/$name';

/// 按排序模式排序的目录条目（目录在前，文件在后）
List<FsEntry> sortEntries(List<FsEntry> entries, SortMode mode) {
  final dirs = entries.where((e) => e.isDirectory).toList();
  final files = entries.where((e) => !e.isDirectory).toList();
  int cmp(FsEntry a, FsEntry b) => switch (mode) {
        SortMode.natural => compareNatural(a.name, b.name),
        SortMode.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        SortMode.modified => (a.modified?.millisecondsSinceEpoch ?? 0)
            .compareTo(b.modified?.millisecondsSinceEpoch ?? 0),
      };
  dirs.sort(cmp);
  files.sort(cmp);
  return [...dirs, ...files];
}

/// 从播放队列里移除第 [index] 项之后的结果（纯函数；调用方见 `PlaybackController.removeFromQueue`）。
///
/// - 移除的不是当前项（[current]）：正在播放的文件不变，`reopen` 为 false；移的在当前项前面时，
///   当前项的下标前移一位。
/// - 移除的是当前项：队列空了 `newIndex = -1`（调用方停止播放）；否则接上相邻一项——后面还有就播
///   后面的（下标不变），移掉的是最后一项就播新的最后一项（下标减一）。这两种都要重新打开，
///   `reopen` 为 true。
({List<QueueItem> queue, int newIndex, bool reopen}) removeQueueItem(
  List<QueueItem> queue,
  int index,
  int current,
) {
  if (index < 0 || index >= queue.length) {
    return (queue: List.of(queue), newIndex: current, reopen: false);
  }
  final next = [...queue]..removeAt(index);
  if (index != current) {
    return (queue: next, newIndex: current > index ? current - 1 : current, reopen: false);
  }
  if (next.isEmpty) return (queue: next, newIndex: -1, reopen: false);
  return (queue: next, newIndex: index < next.length ? index : next.length - 1, reopen: true);
}

/// 从目录条目构建音视频队列（过滤非媒体，按设置排序，保证与文件浏览器列表顺序一致）
List<QueueItem> buildQueueFromDir(String dirPath, List<FsEntry> entries, SortMode mode) {
  final mediaEntries = sortEntries(
    entries.where((e) => !e.isDirectory && isMediaFile(e.name)).toList(),
    mode,
  );
  return mediaEntries
      .map((e) => QueueItem(
            path: joinPath(dirPath, e.name),
            name: e.name,
            isVideo: isVideoFile(e.name),
            size: e.size,
            thumb: e.thumb,
          ))
      .toList();
}
