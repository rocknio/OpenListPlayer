/// 内网穿透隧道的端到端连通状态：定时 /ping 探测、快慢重试、断线保活。
///
/// 移植自 EmbyPlayer 的 `HomeLink` 并瘦身为单路径（只管 OpenP2P 隧道，不做
/// 局域网/隧道双路选路；同网时 OpenP2P 自身会走内网直连，不需要上层切换）。
/// 隧道能不能用只看端到端探测，不看节点日志：日志说不全，日志只作为补探的提示。
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show immutable, visibleForTesting;

/// 隧道连通阶段。
enum TunnelPhase { idle, connecting, online, offline }

/// 端到端探测：请求一次当前 API 基地址的 `/ping`；给 false 表示不通。
typedef TunnelPing = Future<bool> Function(Duration timeout);

/// 链路的输入，来自设置。设置变了就换一份（[TunnelLink.reconfigure]）。
@immutable
class TunnelLinkConfig {
  const TunnelLinkConfig({required this.tunnelBase, this.tunnelAvailable = true});

  /// 节点在本机的转发端口（`http://127.0.0.1:<localPort>`）。
  final Uri tunnelBase;

  /// OpenP2P 未启用/未配置时为 false：链路保持 idle，不去探测。
  final bool tunnelAvailable;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TunnelLinkConfig &&
          other.tunnelBase == tunnelBase &&
          other.tunnelAvailable == tunnelAvailable;

  @override
  int get hashCode => Object.hash(tunnelBase, tunnelAvailable);
}

/// 某一时刻的隧道状态。
@immutable
class TunnelLinkState {
  const TunnelLinkState({
    this.phase = TunnelPhase.idle,
    this.latencyMs,
    this.detail = '',
    this.changedAt,
    this.everOnline = false,
    this.reconnectRound = 0,
  });

  final TunnelPhase phase;

  /// 最近一次探测的往返耗时。
  final int? latencyMs;

  /// 给人看的一句：在等什么，或者为什么连不上。
  final String detail;

  /// 状态最近一次变化的时间。
  final DateTime? changedAt;

  /// 本次链路会话是否连通过：冷启动首轮 ping 失败（节点端口未就绪）会把相位打回
  /// offline，但从未连通过时属于「建立期」，AppBar 胶囊仍按连接中展示（见 tunnel_stage.dart）。
  /// 回到前台后的首轮探测失败会另起一轮会话（清回 false）：节点多半在后台按空闲自停了。
  final bool everOnline;

  /// 断开轮次编号：0 = 当前没有断开（在线，或没在用隧道）；非 0 = 正处于第 N 轮
  /// 「断开 → 重新建立」里（offline 相位）。每次掉线都换一个新编号——冷启动首探失败、
  /// 在线后真断开、回到前台后的首轮探测失败——期间的重试失败沿用，连通后清零。
  /// 重连弹窗据此决定弹不弹，以及用户点过「取消」的那一轮什么时候作废。
  final int reconnectRound;

  bool get isOnline => phase == TunnelPhase.online;

  TunnelLinkState copyWith({int? latencyMs}) => TunnelLinkState(
    phase: phase,
    latencyMs: latencyMs ?? this.latencyMs,
    detail: detail,
    changedAt: changedAt,
    everOnline: everOnline,
    reconnectRound: reconnectRound,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TunnelLinkState &&
          other.phase == phase &&
          other.latencyMs == latencyMs &&
          other.detail == detail &&
          other.changedAt == changedAt &&
          other.everOnline == everOnline &&
          other.reconnectRound == reconnectRound;

  @override
  int get hashCode =>
      Object.hash(phase, latencyMs, detail, changedAt, everOnline, reconnectRound);
}

/// 到家里 OpenList 的隧道连通性：探测、保持、自动重连。
///
/// 时间都从 [now] 读，节拍靠 [tick] 驱动（每秒一次，生产由 Timer 驱动），
/// 测试里可以手动推进。
class TunnelLink {
  TunnelLink({
    required this.ping,
    required this.now,
    required TunnelLinkConfig config,
  }) {
    _config = config;
  }

  /// 隧道刚建好时第一条连接可能卡住约 3 秒（对端握手超时一次），给到 3.5 秒。
  static const Duration tunnelBudget = Duration(milliseconds: 3500);

  static const Duration fastRetry = Duration(milliseconds: 1500);
  static const Duration slowRetry = Duration(seconds: 8);

  /// 断了以后先快重试这一段，之后放慢。
  static const Duration fastWindow = Duration(seconds: 60);

  /// 在线时每隔这么久保活探测一次，断了立刻转入重连。
  static const Duration keepaliveEvery = Duration(seconds: 20);

  /// 网络切换后节点要十几秒才能重新登录，这几个时间点各补探一次。
  static const List<Duration> networkHintDelays = [
    Duration(seconds: 1),
    Duration(seconds: 8),
    Duration(seconds: 25),
  ];

  final TunnelPing ping;
  final DateTime Function() now;

  late TunnelLinkConfig _config;
  TunnelLinkState _state = const TunnelLinkState();
  final _changes = StreamController<TunnelLinkState>.broadcast();

  Timer? _ticker;
  bool _active = false;

  /// 非在线时下一次探测的时刻；在线时为 null。
  DateTime? _nextAttemptAt;
  DateTime? _downSince;
  DateTime _nextKeepaliveAt = _never;
  final List<DateTime> _hintRefreshes = [];

  Future<TunnelLinkState>? _inFlight;
  bool _refreshQueued = false;
  int _generation = 0;
  bool _probing = false;

  /// 退后台那一刻置位：之后第一个出结果的探测属于「回到前台后的首轮」。它要是失败，说明节点
  /// 多半在后台按空闲自停了（回到前台会自动重启），按新的一轮建立处理而不是「连通过再断」——
  /// 否则回前台重连的十几秒里，胶囊一直显示红色断开态。
  bool _probeAfterResume = false;

  /// 断开轮次计数：每轮一个新编号，写进 [TunnelLinkState.reconnectRound]。
  int _reconnectSerial = 0;

  static final DateTime _never = DateTime.fromMillisecondsSinceEpoch(
    0,
    isUtc: true,
  );

  TunnelLinkState get state => _state;
  TunnelLinkConfig get config => _config;
  Stream<TunnelLinkState> get changes => _changes.stream;

  /// 开始保持连通：先立刻探一次，之后按节拍探测。
  void start() {
    if (_active) return;
    _active = true;
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => tick());
    refreshNow();
  }

  /// 退到后台后不再探测（省电，进程随后也会被冻结）；回到前台再恢复。
  void setActive(bool active) {
    if (active == _active) return;
    _active = active;
    if (!active) {
      _probeAfterResume = true;
      _ticker?.cancel();
      _ticker = null;
    } else {
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => tick());
      refreshNow();
    }
  }

  /// 设置变了（端口、启停）：作废正在进行的探测，立刻重选。
  void reconfigure(TunnelLinkConfig config) {
    if (config == _config) return;
    _config = config;
    // 正在进行的探测用的是旧配置，作废
    _generation++;
    if (!config.tunnelAvailable) {
      _setState(const TunnelLinkState());
      return;
    }
    refreshNow();
  }

  /// 立刻重新探测。正在探的话排在其后。
  void refreshNow() {
    if (!_active) return;
    _nextAttemptAt = now();
    unawaited(refresh());
  }

  Future<TunnelLinkState> refresh() {
    if (!_config.tunnelAvailable) return Future.value(_state);
    final running = _inFlight;
    if (running != null) {
      _refreshQueued = true;
      return running;
    }
    if (_state.phase == TunnelPhase.idle) {
      _setState(
        TunnelLinkState(
          phase: TunnelPhase.connecting,
          detail: '正在建立内网穿透…（冷启动打洞约 10~25 秒）',
        ),
      );
    }
    final future = _evaluate().whenComplete(() {
      _inFlight = null;
      if (_refreshQueued) {
        // 下一个节拍（最多一秒后）再探一次
        _refreshQueued = false;
        _nextAttemptAt = now();
      }
    });
    _inFlight = future;
    return future;
  }

  /// 节点日志显示网络变了（信令断开）：之后几个时间点各补探一次。
  void hintNetworkChanged() {
    final base = now();
    _hintRefreshes
      ..clear()
      ..addAll([for (final delay in networkHintDelays) base.add(delay)]);
  }

  /// 节点日志显示隧道有进展（端口开始监听、隧道建好）：稍后补探一次。
  void hintTunnelProgress() =>
      _hintRefreshes.add(now().add(const Duration(milliseconds: 600)));

  /// 走一次节拍：到点的补探、保活。
  @visibleForTesting
  void tick() {
    if (!_active || !_config.tunnelAvailable) return;
    final current = now();
    if (_hintRefreshes.any((at) => !at.isAfter(current))) {
      _hintRefreshes.removeWhere((at) => !at.isAfter(current));
      unawaited(refresh());
      return;
    }
    final state = _state;
    if (state.isOnline) {
      if (_probing) return;
      if (!current.isBefore(_nextKeepaliveAt)) {
        unawaited(_keepalive());
      }
    } else if (_nextAttemptAt != null && !current.isBefore(_nextAttemptAt!)) {
      unawaited(refresh());
    }
  }

  Future<TunnelLinkState> _evaluate() async {
    if (!_config.tunnelAvailable) return _state;
    final generation = ++_generation;
    final stopwatch = Stopwatch()..start();
    final ok = await ping(tunnelBudget);
    final ms = stopwatch.elapsedMilliseconds;
    if (generation != _generation) return _state;
    final afterResume = _probeAfterResume;
    _probeAfterResume = false;
    if (ok) return _goOnline(ms);
    return _goOffline(newSession: afterResume);
  }

  TunnelLinkState _goOnline(int latencyMs) {
    final current = now();
    _downSince = null;
    _nextAttemptAt = null;
    _nextKeepaliveAt = current.add(keepaliveEvery);
    return _setState(
      TunnelLinkState(
        phase: TunnelPhase.online,
        latencyMs: latencyMs,
        changedAt: _state.phase == TunnelPhase.online ? _state.changedAt : current,
        everOnline: true,
      ),
    );
  }

  /// 探测失败。[newSession] 为真表示这是回到前台后的首轮探测（见 [_probeAfterResume]）：
  /// 另起一轮会话——清掉「连通过」标记、重新计快重试窗口，之后直到连通都算建立期。
  TunnelLinkState _goOffline({bool newSession = false}) {
    final current = now();
    if (newSession) _downSince = null;
    _downSince ??= current;
    final downFor = current.difference(_downSince!);
    _nextAttemptAt = current.add(downFor < fastWindow ? fastRetry : slowRetry);
    // 新的一轮断开：刚从在线 / 连接中掉线，或者回到前台后的首轮探测失败。之后的重试失败
    // 沿用当前轮次，直到连通才清零——重连弹窗按轮次认「这还是同一次断开」
    if (newSession || _state.phase != TunnelPhase.offline) _reconnectSerial++;
    final String detail;
    if (newSession) {
      detail = '正在重新建立内网穿透…';
    } else if (_state.isOnline) {
      detail = '连接断了，正在重试';
    } else if (_state.phase == TunnelPhase.connecting ||
        _state.phase == TunnelPhase.idle) {
      detail = '内网穿透隧道还没通，正在自动重试';
    } else {
      detail = _state.detail;
    }
    return _setState(
      TunnelLinkState(
        phase: TunnelPhase.offline,
        detail: detail,
        changedAt: current,
        // 从未连通过的失败仍是建立期（冷启动首轮 ping 会在节点端口就绪前被拒），
        // 连通过再断的才是真断开；AppBar 胶囊据此决定画连接中还是断开态。
        everOnline: newSession ? false : _state.everOnline,
        reconnectRound: _reconnectSerial,
      ),
    );
  }

  TunnelLinkState _setState(TunnelLinkState next) {
    if (next == _state) return _state;
    _state = next;
    _changes.add(next);
    return next;
  }

  /// 在线时定期探一下，断了就重新选路。
  Future<void> _keepalive() async {
    _nextKeepaliveAt = now().add(keepaliveEvery);
    _probing = true;
    try {
      final stopwatch = Stopwatch()..start();
      final ok = await ping(tunnelBudget);
      final ms = stopwatch.elapsedMilliseconds;
      if (ok) {
        _setState(_state.copyWith(latencyMs: ms));
      } else {
        unawaited(refresh());
      }
    } finally {
      _probing = false;
    }
  }

  void dispose() {
    _ticker?.cancel();
    _ticker = null;
    _hintRefreshes.clear();
    unawaited(_changes.close());
  }
}
