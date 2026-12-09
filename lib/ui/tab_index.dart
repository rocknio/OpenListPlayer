/// 全局 tab 索引（首页引导"去设置"需要跨页切换 tab）；
/// 重复点击当前 tab 时通知各页面滚回顶部（见 `scrollToTopTickProvider`）。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';

class TabIndexNotifier extends Notifier<int> {
  @override
  int build() => 0;

  /// 切到第 [i] 个 tab。点的已经是当前 tab（重复点击）时页面滚回顶部——列表类页面的常规行为。
  void set(int i) {
    if (state == i) {
      ref.read(scrollToTopTickProvider.notifier).bump();
      return;
    }
    state = i;
  }
}

final tabIndexProvider = NotifierProvider<TabIndexNotifier, int>(TabIndexNotifier.new);
