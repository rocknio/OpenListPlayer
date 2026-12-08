/// 内网穿透连接阶段水平 stepper（M7 动效）：完成=鼠尾草绿实心点、当前=陶土点+
/// 外扩脉冲环、未到=空心；成功态整条转绿、打勾按 40ms 交错 easeOutBack 弹入。
/// 首页隧道横幅与冷启动启动页共用；禁动效时全部静态。
library;

import 'package:flutter/material.dart';

import '../core/connection/tunnel_stage.dart';
import 'app_theme.dart';

class TunnelStageBar extends StatefulWidget {
  const TunnelStageBar({super.key, required this.completed, this.success = false});

  /// 已完成的阶段数（0~3）；「验证连通」为当前步时传 3。
  final int completed;

  /// 成功态：整条转绿 + 打勾交错弹入（连通确认瞬间）。
  final bool success;

  @override
  State<TunnelStageBar> createState() => _TunnelStageBarState();
}

class _TunnelStageBarState extends State<TunnelStageBar>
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
  void didUpdateWidget(TunnelStageBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 启动页里同一条 bar 会原地切 success（横幅场景则经 KeyedSubtree 重建，
    // 两种路径都要求动画形态跟着切换）
    if (oldWidget.success != widget.success) {
      _syncAnimation();
    }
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
