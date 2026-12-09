/// 音频播放页设计 token：对应 Ardot「简约音频播放器 UI」设计稿。
/// 色板取自设计稿「选择颜色」（8 色），版式取自画板 390×844 的自动布局参数。
library;

import 'package:flutter/material.dart';

class AudioTone {
  const AudioTone._();

  /// F5F2EC 页面米白底
  static const bg = Color(0xFFF5F2EC);

  /// 21201D 墨色（主文字）
  static const ink = Color(0xFF21201D);

  /// 6C6358 暖石灰（次要文字 / 图标，在米白/白卡/浅沙上均达 WCAG AA ≥ 4.5:1）
  static const muted = Color(0xFF6C6358);

  /// B85C38 陶土（主色：进度、播放键、当前项）
  static const accent = Color(0xFFB85C38);

  /// 9A4728 深陶土文字（小字号主色文字与浅沙胶囊上确保对比度 ≥ 4.5:1）
  static const accentText = Color(0xFF9A4728);

  /// 4E7A5B 鼠尾草绿（已播完 / 已连接完成态语义）
  static const success = Color(0xFF4E7A5B);

  /// 3F6849 深鼠尾草绿文字（绿色当**文字**用：页面底 5.72、白卡 6.39、14% 绿底 5.23，均 ≥ 4.5:1；
  /// success 本身只有 4.41 / 4.12，只适合图形与图标）
  static const successText = Color(0xFF3F6849);

  /// FFFFFF 卡片白
  static const surface = Color(0xFFFFFFFF);

  /// EDE4D8 浅沙（chip / 次级底）
  static const sand = Color(0xFFEDE4D8);

  /// E6DED3 沙灰（进度条未播放段 / 分隔）
  static const sandDeep = Color(0xFFE6DED3);

  /// C2B8A9 暖褐（描边）
  static const taupe = Color(0xFFC2B8A9);

  /// F1EDE5 封面占位暖底（介于 bg 与 sand 之间）
  static const coverFill = Color(0xFFF1EDE5);

  /// 墨色轻阴影
  static const cardShadow = Color(0x0D21201D);
  static const barShadow = Color(0x1A21201D);

  // ---- 排版（全 App 共用的字号尺度）----
  // 规则：任何文字不小于 12；列表行标题 14；次要信息 12.5；区块标题 15 / 16；播放页大标题 29。
  // 只定字号 / 字重 / 行高、不带颜色——文字颜色跟随主题（深色模式由 AppPalette 取色）。
  // 新写 UI 优先取这里的 token，不要再手写小于 12 的字号。
  static const title = TextStyle(
    fontSize: 29,
    fontWeight: FontWeight.w700,
    height: 1.25,
    letterSpacing: -0.6,
  );

  /// 区块标题（分组卡标题、面板标题）
  static const sectionTitle = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);

  /// 顶栏 / 卡片标题
  static const topBarTitle = TextStyle(fontSize: 15, fontWeight: FontWeight.w600);

  /// 列表行标题（文件名、播单条目、历史、队列）
  static const rowTitle = TextStyle(fontSize: 14, fontWeight: FontWeight.w500);

  /// 正文
  static const body = TextStyle(fontSize: 14, height: 1.4);

  /// 次要信息（时长、路径、文件大小、说明文字）
  static const meta = TextStyle(fontSize: 12.5, height: 1.3);

  /// 小字下限（徽章、刻度、标注）
  static const caption = TextStyle(fontSize: 12);

  static const sectionLabel = TextStyle(fontSize: 12, fontWeight: FontWeight.w500);
  static const rowMeta = TextStyle(fontSize: 12);
  static const time = TextStyle(fontSize: 12.5);

  /// 版式：内容区左右 24，元素纵向间距 18（取自设计稿自动布局）
  static const pageH = 24.0;
  static const gap = 18.0;
}

/// 封面/占位卡片的浅色/深色网格底（设计稿里封面区是带细网格的暖格）
class GridBackdrop extends CustomPainter {
  const GridBackdrop({this.isDark = false});

  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = isDark ? const Color(0x14F2EDE6) : const Color(0x0F21201D)
      ..strokeWidth = 1;
    const step = 18.0;
    for (var x = step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(GridBackdrop oldDelegate) => oldDelegate.isDark != isDark;
}
