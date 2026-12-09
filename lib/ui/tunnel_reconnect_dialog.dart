/// 重连弹窗：内网穿透断开后的统一处理——不管是怎么断的（冷启动没连上、使用中真断开、
/// 退后台久了节点自停后回到前台），只要隧道处于 offline 就盖在整个 App 上层展示四步
/// stepper 并挡住操作。连通后自动关闭；确定连不上（节点报错 / 对端下线）或等待超时，
/// 给出「重试 / 取消」。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/connection/node_manager.dart';
import '../core/connection/tunnel_link.dart';
import '../core/connection/tunnel_stage.dart';
import '../providers.dart';
import 'app_theme.dart';
import 'icons.dart';
import 'tunnel_stage_bar.dart';
import 'widgets.dart';

/// 挂在 `MaterialApp.builder` 上（Navigator 外层）：监听隧道状态，断开时从根导航器弹出
/// 弹窗，连通（或不再是断开重连，比如内网穿透被关掉）后关闭。
///
/// 用模态路由而不是在 builder 里叠一层：模态路由天然挡住所有页面、底栏和返回键；弹出时
/// 指针随退场动画一起放行——连上的那一刻用户就能操作，弹窗只是淡出。
class TunnelReconnectHost extends ConsumerStatefulWidget {
  const TunnelReconnectHost({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  /// 根导航器的钥匙：builder 的 context 在 Navigator 之上拿不到它，由 `App` 递进来。
  final GlobalKey<NavigatorState> navigatorKey;

  final Widget child;

  @override
  ConsumerState<TunnelReconnectHost> createState() => _TunnelReconnectHostState();
}

class _TunnelReconnectHostState extends ConsumerState<TunnelReconnectHost> {
  /// 弹窗对应的那一轮断开的编号（`TunnelLinkState.reconnectRound`）；0 = 没有弹窗。
  int _openFor = 0;

  /// 用户点过「取消」的那一轮：同一次断开不再弹（下次再断开是新的一轮）。
  int _dismissed = 0;

  /// 弹窗路由在树上（含退场动画期间）：同一帧里状态连变两次也只弹一个。
  bool _routeShown = false;

  @override
  Widget build(BuildContext context) {
    final tunnel = ref.watch(tunnelLinkProvider);
    final round = tunnel.reconnectRound;
    if (isTunnelReconnecting(tunnel) && round != _dismissed) {
      if (_openFor == 0) {
        _openFor = round;
        _postFrame(_open);
      } else {
        // 弹窗开着时又断了一轮（多半是退后台再回来）：换了一轮，弹窗内容自己跟进
        _openFor = round;
      }
    } else if (_openFor != 0) {
      _postFrame(_close);
    }
    return widget.child;
  }

  /// 推 / 弹路由不能发生在 build 里，挪到本帧结束后。
  void _postFrame(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) action();
    });
  }

  void _open() {
    final context = widget.navigatorKey.currentContext;
    final round = _openFor;
    if (context == null || round == 0 || _routeShown) return;
    _routeShown = true;
    // 启动页是等超时才放行的：这一轮直接以失败态打开（用一次就清，之后的轮次照常从头等）
    final timedOutRound = ref.read(bootTunnelTimeoutRoundProvider);
    final openAsFailed = timedOutRound != 0 && timedOutRound == round;
    if (openAsFailed) ref.read(bootTunnelTimeoutRoundProvider.notifier).clear();
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: AppPalette.scrimStrong,
      builder: (_) => TunnelReconnectDialog(
        round: round,
        onCancel: _cancel,
        openAsFailed: openAsFailed,
      ),
    ).whenComplete(() {
      if (!mounted) return;
      _routeShown = false;
      // 只在它还是「当前这轮」时清零，免得误清掉退场动画期间新开的那一轮
      if (_openFor == round) _openFor = 0;
      // 退场动画期间又断了一轮（极少见）：现在把它弹出来
      if (_openFor != 0) _postFrame(_open);
    });
  }

  void _close() {
    if (_openFor == 0) return;
    // 先清零再 pop：退场动画期间再来的关闭请求不会落到弹窗下面的页面上
    _openFor = 0;
    widget.navigatorKey.currentState?.pop();
  }

  /// 用户放弃等待：记住这一轮不再弹，关掉弹窗（链路与节点巡检照常在后台自动重试）。
  void _cancel() {
    if (_openFor != 0) _dismissed = _openFor;
    _close();
  }
}

/// 重连弹窗本体：连接中展示 stepper 并挡住返回键；确定失败后给出「重试 / 取消」。
class TunnelReconnectDialog extends ConsumerStatefulWidget {
  const TunnelReconnectDialog({
    super.key,
    required this.round,
    required this.onCancel,
    this.openAsFailed = false,
  });

  /// 弹窗打开时的那一轮断开的编号（`TunnelLinkState.reconnectRound`）。
  final int round;

  /// 一打开就是失败态：冷启动时启动页已经为这一轮等满了 40 秒才放行，不必再让用户等第二遍。
  final bool openAsFailed;

  /// 用户放弃等待（点了「取消」，或失败态按返回键）：宿主据此关闭弹窗并记住这一轮不再弹。
  final VoidCallback onCancel;

  @override
  ConsumerState<TunnelReconnectDialog> createState() => _TunnelReconnectDialogState();
}

enum _DialogPhase { connecting, failed }

class _TunnelReconnectDialogState extends ConsumerState<TunnelReconnectDialog>
    with WidgetsBindingObserver {
  /// 等待上限：与启动页同一兜底时长（节点冷启动实测约 16–17 秒，弱网打洞更久）。
  static const Duration reconnectTimeout = Duration(seconds: 40);

  /// 连接中 / 失败态之间淡切的时长。
  static const Duration _switchDuration = Duration(milliseconds: 200);

  _DialogPhase _phase = _DialogPhase.connecting;
  String _reason = '';
  Timer? _timeoutTimer;

  /// 正在跟踪的那一轮断开编号：弹窗开着时又断了一轮会换编号。
  late int _round = widget.round;

  /// 上一次看到的节点状态，也是失败判定的基线：只认相对它**新出现**的节点报错 / 对端下线
  /// 为「确定失败」。点「重试」时上一次的错误还挂在状态上，得给重启留时间——之后错误
  /// 清掉又出现才算新的失败。
  NodeState _seen = const NodeState();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.openAsFailed) {
      // 启动页已经等满一轮才放行的：直接给「重试 / 取消」，不再从头计时
      _phase = _DialogPhase.failed;
      _reason = _timeoutReason(ref.read(nodeManagerProvider));
    } else {
      _restartTimeout();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timeoutTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      // App 随后会被冻结，挂着的定时器回前台那一刻可能立刻到点、把还在重连误报成超时：先撤掉。
      // 同时记下此刻的节点状态，作为回来后新一轮重连的失败判定基线
      _timeoutTimer?.cancel();
      _seen = ref.read(nodeManagerProvider);
    } else if (state == AppLifecycleState.resumed) {
      // 回到前台重新计时（新一轮重连从现在开始）
      _restartTimeout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tunnel = ref.watch(tunnelLinkProvider);
    final node = ref.watch(nodeManagerProvider);
    _reconcile(tunnel, node);

    final reduced = isReducedMotion(context);
    final Widget body = switch (_phase) {
      _DialogPhase.connecting => Padding(
          key: const ValueKey('connecting'),
          padding: const EdgeInsets.only(bottom: 16),
          child: TunnelStageProgress(
            nodeState: node,
            title: '正在建立内网穿透…',
            subtitle: '通常需要 10~25 秒，连通后自动关闭',
          ),
        ),
      _DialogPhase.failed => _failedBody(context),
    };
    return PopScope(
      // 不让返回键关掉弹窗（挡操作是它的本意）；失败态按返回键等同「取消」
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _phase == _DialogPhase.failed) widget.onCancel();
      },
      child: Dialog(
        backgroundColor: AppPalette.surfaceOf(context),
        // 边距与 App 里其它对话框（AlertDialog）一致；再限一个最大宽度，
        // 宽屏 / 横屏下不至于摊成一条
        insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
        constraints: const BoxConstraints(minWidth: 280, maxWidth: 320),
        child: Padding(
          // 左、右、上各 20；底部由两种内容各自给，统一留一个值会显得下沉
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
          // 高度变化由 AnimatedSize 承担，两种内容之间淡切。卡片本身被 Dialog 居中，
          // 过渡期间让内容也居中，就不会跟着卡片缩放上下滑动
          child: AnimatedSize(
            duration: reduced ? Duration.zero : _switchDuration,
            curve: Curves.easeOutCubic,
            alignment: Alignment.center,
            child: AnimatedSwitcher(
              duration: reduced ? Duration.zero : _switchDuration,
              child: body,
            ),
          ),
        ),
      ),
    );
  }

  Widget _failedBody(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ink = AppPalette.inkOf(context);
    final muted = AppPalette.mutedOf(context);
    return Padding(
      key: const ValueKey('failed'),
      // 按钮盒子 48 高、可见下沿距盒子下沿还有 4：加起来与连接中内容的 16 留白一致
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        // Dialog 给的是有界的宽松约束：不收缩的话 Column 会撑满可用高度，卡片下方留一大片空白
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(AppIcons.cloud, size: 18, color: cs.error),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '内网穿透未连通',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(_reason, style: TextStyle(fontSize: 12, color: muted)),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              // 默认尺寸（视觉 40、点击区 48）：失败态下这两个是唯一出口，别用紧凑密度缩点击区
              TextButton(
                onPressed: widget.onCancel,
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _retry,
                child: const Text('重试'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 把隧道 / 节点状态折算成弹窗相位。在 build 里调用：只改字段、不 setState。
  void _reconcile(TunnelLinkState tunnel, NodeState node) {
    // 连通了 / 不再是断开重连（内网穿透被关掉）：宿主正在关弹窗，别在最后一帧闪出失败态
    if (!isTunnelReconnecting(tunnel)) return;
    final failure = _definiteFailure(node);
    _seen = node;
    if (tunnel.reconnectRound != _round) {
      // 弹窗开着时又断了一轮：从头计时；停在失败态的话回到连接态（等于自动重试）
      _round = tunnel.reconnectRound;
      _phase = _DialogPhase.connecting;
      _reason = '';
      _restartTimeout();
    }
    if (_phase != _DialogPhase.connecting) return;
    if (failure != null) {
      _timeoutTimer?.cancel();
      _phase = _DialogPhase.failed;
      _reason = failure;
    }
  }

  /// 「确定失败」：与启动页同一判据（节点报错 / 对端下线），但只认相对上一次看到的
  /// 状态**新出现**的——之前就挂着的不算（见 [_seen]）。
  ///
  /// 节点报错比的是失败序号 `errorSeq` 而不是文本：重试后节点报出一模一样的错也是一次新的
  /// 失败，按文本比会把它当成「旧错误还挂着」而白等满 40 秒。没带序号的状态（序号为 0，
  /// 手写构造的）退回比文本。
  String? _definiteFailure(NodeState node) {
    final error = node.lastError;
    if (error != null &&
        (node.errorSeq != _seen.errorSeq ||
            (node.errorSeq == 0 && error != _seen.lastError))) {
      return error;
    }
    if (node.status.peerOffline && !_seen.status.peerOffline) {
      return node.status.summary;
    }
    return null;
  }

  /// 等到上限也没连上：把节点侧已知的线索带出来，没有就提示检查网络。
  String _timeoutReason(NodeState node) => node.lastError ??
      ((node.status.peerOffline || node.status.lastError != null)
          ? node.status.summary
          : '等待 ${reconnectTimeout.inSeconds} 秒仍未连通，请检查网络或家里节点后重试');

  void _restartTimeout() {
    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(reconnectTimeout, _onTimeout);
  }

  void _onTimeout() {
    if (!mounted || _phase != _DialogPhase.connecting) return;
    setState(() {
      _phase = _DialogPhase.failed;
      _reason = _timeoutReason(ref.read(nodeManagerProvider));
    });
  }

  /// 确保节点在跑（上次没启动成会在这里重新拉起）并立刻重探，随后重新计时。
  void _retry() {
    _seen = ref.read(nodeManagerProvider);
    setState(() {
      _phase = _DialogPhase.connecting;
      _reason = '';
    });
    _restartTimeout();
    unawaited(ref.read(nodeManagerProvider.notifier).onAppResumed());
    ref.read(tunnelLinkProvider.notifier).refreshNow();
  }
}
