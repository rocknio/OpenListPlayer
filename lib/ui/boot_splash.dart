/// 启动引导：首帧即上屏的品牌动画页（BootSplash）+ 根部启动闸门（BootGate）。
///
/// 冷启动的重初始化（MediaKit / audio_service / 会话恢复）挪到首帧之后并行执行，
/// 启动页用「声环留声」微标入场 + 呼吸 + 三柱声波掩盖等待；初始化完成后
/// 启动页 320ms 淡出露出真正的 App（重初始化失败也降级进入，不卡在启动页）。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/models.dart';
import 'app_theme.dart';
import 'icons.dart';
import 'widgets.dart' show isReducedMotion;

/// 根部启动闸门：[ready] 完成前盖着品牌启动页，完成后淡出露出 [child]（真正的 App）。
class BootGate extends StatefulWidget {
  const BootGate({
    super.key,
    required this.ready,
    required this.themePreference,
    required this.child,
  });

  /// 重初始化完成信号；失败也视为完成（带着降级状态进 App）。
  final Future<void> ready;

  /// 与 App 共用同一主题偏好，保证淡入前后底色一致不闪。
  final AppThemePreference themePreference;

  final Widget child;

  @override
  State<BootGate> createState() => _BootGateState();
}

class _BootGateState extends State<BootGate> with SingleTickerProviderStateMixin {
  bool _appMounted = false;
  bool _splashGone = false;
  late final AnimationController _fade;
  late final Animation<double> _fadeOut;

  @override
  void initState() {
    super.initState();
    _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));
    // 控制器从 0 走到 1，透明度从 1（不透明）走到 0（完全露出 App）
    _fadeOut = Tween<double>(begin: 1, end: 0).animate(_fade);
    widget.ready.then(
      (_) => _reveal(),
      onError: (Object e, StackTrace st) {
        debugPrint('[OLP] boot: 重初始化失败（$e），降级进入 App');
        _reveal();
      },
    );
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  void _reveal() {
    if (!mounted) return;
    setState(() => _appMounted = true);
    // App 挂载发生在本帧，等这一帧画完再开始淡出，随后移除启动页
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (isReducedMotion(context)) {
        setState(() => _splashGone = true);
        return;
      }
      _fade.forward().whenComplete(() {
        if (mounted) setState(() => _splashGone = true);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      textDirection: TextDirection.ltr,
      children: [
        if (_appMounted) widget.child,
        if (!_splashGone)
          FadeTransition(
            opacity: _fadeOut,
            child: _SplashApp(themePreference: widget.themePreference),
          ),
      ],
    );
  }
}

/// 启动页自己的最小 MaterialApp（与 App 同一套主题 Token）。
class _SplashApp extends StatelessWidget {
  const _SplashApp({required this.themePreference});

  final AppThemePreference themePreference;

  @override
  Widget build(BuildContext context) {
    final themeMode = switch (themePreference) {
      AppThemePreference.light => ThemeMode.light,
      AppThemePreference.dark => ThemeMode.dark,
      AppThemePreference.system => ThemeMode.system,
    };
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      home: const BootSplash(),
    );
  }
}

/// 品牌启动动画页：微标 420ms 淡入缩放后进入 2s 呼吸，字标与三柱声波交错入场。
/// 禁动效时静态呈现。遵循 M 系规范：仅 Transform / Opacity，无模糊开销。
class BootSplash extends StatefulWidget {
  const BootSplash({super.key});

  @override
  State<BootSplash> createState() => _BootSplashState();
}

class _BootSplashState extends State<BootSplash> with TickerProviderStateMixin {
  late final AnimationController _enter;
  late final AnimationController _breath;
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    _enter = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _breath = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = isReducedMotion(context);
    // 未开始同步过（enter 尚未起步）或禁动效开关翻转时才重新同步
    final synced = reduced == _reduced && (_enter.isAnimating || _enter.isCompleted);
    if (synced) return;
    _reduced = reduced;
    _syncAnimation();
  }

  void _syncAnimation() {
    if (_reduced) {
      _enter
        ..stop()
        ..value = 1;
      if (_breath.isAnimating) _breath.stop();
    } else {
      if (!_enter.isCompleted) _enter.forward();
      if (!_breath.isAnimating) _breath.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _enter.dispose();
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = AppPalette.bgOf(context);
    final ink = AppPalette.inkOf(context);
    final accent = AppPalette.accentOf(context);
    final enter = CurvedAnimation(parent: _enter, curve: Curves.easeOutCubic);
    final enterScale = Tween<double>(begin: 0.88, end: 1.0).animate(enter);

    return Scaffold(
      backgroundColor: bg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 微标：入场缩放 + 呼吸（1.0→1.03 正弦往返）
            AnimatedBuilder(
              animation: _breath,
              builder: (_, child) {
                final k = _reduced ? 0.0 : 0.5 - 0.5 * math.cos(2 * math.pi * _breath.value);
                return Transform.scale(scale: 1.0 + 0.03 * k, child: child);
              },
              child: FadeTransition(
                opacity: enter,
                child: ScaleTransition(scale: enterScale, child: const YunxuLogoMark(size: 84)),
              ),
            ),
            const SizedBox(height: 20),
            // 字标：入场后半段跟上（letterSpacing 会右多出半个字距，平移半格回正）
            FadeTransition(
              opacity: CurveTween(
                curve: const Interval(0.25, 1.0, curve: Curves.easeOutCubic),
              ).animate(_enter),
              child: Transform.translate(
                offset: const Offset(4, 0),
                child: Text(
                  '云序',
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 8,
                    color: ink,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            // 三柱声波：陶土色脉动，暗示「正在唤醒播放引擎」
            FadeTransition(
              opacity: CurveTween(
                curve: const Interval(0.5, 1.0, curve: Curves.easeOutCubic),
              ).animate(_enter),
              child: PlayingWaveBars(playing: !_reduced, color: accent, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}
