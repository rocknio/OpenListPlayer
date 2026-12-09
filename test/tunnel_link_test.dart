/// 隧道链路单测：手动时钟 + tick 驱动选路、快慢重试、保活与日志提示补探。
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openlistplayer/core/connection/tunnel_link.dart';

class _Env {
  _Env({bool reachable = true})
      : clock = DateTime(2026, 12, 6, 12),
        reach = reachable {
    link = TunnelLink(
      ping: (timeout) async {
        probes++;
        if (slow) {
          final gate = Completer<bool>();
          pending.add(gate);
          return gate.future;
        }
        return reach;
      },
      now: () => clock,
      config: TunnelLinkConfig(tunnelBase: Uri.parse('http://127.0.0.1:15244')),
    );
  }

  late final TunnelLink link;
  DateTime clock;
  bool reach;
  bool slow = false;
  int probes = 0;
  final List<Completer<bool>> pending = [];

  void completePending(bool ok) {
    for (final gate in pending) {
      if (!gate.isCompleted) gate.complete(ok);
    }
    pending.clear();
  }

  /// 只排空微任务让探测结果落地，不走节拍（避免与 start() 的在途探测竞争）。
  Future<void> settle() async {
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  /// 推进时钟并走一拍节拍，随后排空微任务让探测结果落地。
  Future<void> advance(Duration by) async {
    clock = clock.add(by);
    link.tick();
    await settle();
  }
}

void main() {
  test('启动立即探测：连通即 online，detail 清空', () async {
    final env = _Env();
    addTearDown(env.link.dispose);
    env.link.start();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(env.probes, 1);
    expect(env.link.state.isOnline, isTrue);
    expect(env.link.state.detail, '');
    expect(env.link.state.everOnline, isTrue);
  });

  test('冷启动先拒后通：建立期 offline 不误标 everOnline，连通后置位', () async {
    final env = _Env(reachable: false);
    addTearDown(env.link.dispose);
    env.link.start();
    await env.settle();
    // 节点端口未就绪，首轮 ping 被拒：offline 但仍是建立期
    expect(env.link.state.phase, TunnelPhase.offline);
    expect(env.link.state.everOnline, isFalse);
    expect(env.link.state.detail, contains('还没通'));

    // 节点起来后重试连通
    env.reach = true;
    await env.advance(const Duration(milliseconds: 1500));
    expect(env.link.state.isOnline, isTrue);
    expect(env.link.state.everOnline, isTrue);
  });

  test('未连通 → offline；快重试 1.5s，60 秒窗口后转慢重试 8s', () async {
    final env = _Env(reachable: false);
    addTearDown(env.link.dispose);
    env.link.start();
    await env.settle();
    expect(env.link.state.phase, TunnelPhase.offline);
    expect(env.link.state.detail, contains('还没通'));
    expect(env.link.state.everOnline, isFalse);
    expect(env.probes, 1);

    // 快重试窗口内：每 1.5 秒一探
    await env.advance(const Duration(milliseconds: 1499));
    expect(env.probes, 1);
    await env.advance(const Duration(milliseconds: 1));
    expect(env.probes, 2);

    // 直接跳到断开满 60 秒之后，节奏放慢到 8 秒
    env.clock = env.clock.add(const Duration(seconds: 60));
    await env.advance(Duration.zero);
    expect(env.probes, 3);
    await env.advance(const Duration(seconds: 7, milliseconds: 999));
    expect(env.probes, 3);
    await env.advance(const Duration(milliseconds: 1));
    expect(env.probes, 4);
  });

  test('在线时 20 秒保活一次；保活失败转入重连并给出「连接断了」', () async {
    final env = _Env();
    addTearDown(env.link.dispose);
    env.link.start();
    await env.settle();
    expect(env.probes, 1);

    await env.advance(const Duration(seconds: 19));
    expect(env.probes, 1);
    await env.advance(const Duration(seconds: 1));
    expect(env.probes, 2);
    expect(env.link.state.isOnline, isTrue);
    expect(env.link.state.latencyMs, isNotNull);

    env.reach = false;
    await env.advance(const Duration(seconds: 20));
    expect(env.link.state.phase, TunnelPhase.offline);
    expect(env.link.state.detail, '连接断了，正在重试');
    // 连通过再断：真断开，everOnline 保持
    expect(env.link.state.everOnline, isTrue);
  });

  test('hintNetworkChanged：hint 时刻早于退避重试触发补探', () async {
    final env = _Env(reachable: false);
    addTearDown(env.link.dispose);
    env.link.start();
    await env.settle();
    expect(env.probes, 1);
    // offline 后下一次退避重试排在 1.5 秒后

    env.link.hintNetworkChanged();
    await env.advance(const Duration(milliseconds: 999));
    expect(env.probes, 1);
    // hint 的 1 秒点先于 1.5 秒的退避重试触发
    await env.advance(const Duration(milliseconds: 1));
    expect(env.probes, 2);
    // hint 清单消费完不再额外触发（后面的探测都来自退避节奏）
    await env.advance(const Duration(milliseconds: 3000));
    final afterFast = env.probes;
    expect(afterFast, greaterThan(2));
    await env.advance(const Duration(milliseconds: 500));
    expect(env.probes, afterFast);
  });

  test('hintTunnelProgress：600ms 后补探一次', () async {
    final env = _Env(reachable: false);
    addTearDown(env.link.dispose);
    env.link.start();
    await env.settle();
    expect(env.probes, 1);

    env.link.hintTunnelProgress();
    await env.advance(const Duration(milliseconds: 599));
    expect(env.probes, 1);
    await env.advance(const Duration(milliseconds: 1));
    expect(env.probes, 2);
  });

  test('setActive(false) 暂停节拍；回前台立刻补探', () async {
    final env = _Env(reachable: false);
    addTearDown(env.link.dispose);
    env.link.start();
    await env.settle();
    expect(env.probes, 1);

    env.link.setActive(false);
    await env.advance(const Duration(seconds: 30));
    expect(env.probes, 1);

    env.link.setActive(true);
    expect(env.probes, 2);
  });

  test('reconfigure 到未启用：回到 idle 且不再探测', () async {
    final env = _Env();
    addTearDown(env.link.dispose);
    env.link.start();
    await env.settle();
    expect(env.link.state.isOnline, isTrue);
    expect(env.probes, 1);

    env.link.reconfigure(
      TunnelLinkConfig(
        tunnelBase: Uri.parse('http://127.0.0.1:15244'),
        tunnelAvailable: false,
      ),
    );
    expect(env.link.state.phase, TunnelPhase.idle);
    await env.advance(const Duration(seconds: 60));
    expect(env.probes, 1);
  });

  test('reconfigure 端口变化：作废在途探测并立即重探', () async {
    final env = _Env();
    addTearDown(env.link.dispose);
    env.link.start();
    await env.settle();
    expect(env.probes, 1);

    env.link.reconfigure(
      TunnelLinkConfig(tunnelBase: Uri.parse('http://127.0.0.1:15245')),
    );
    expect(env.probes, 2);
    expect(env.link.config.tunnelBase.port, 15245);
  });

  test('在途探测期间不并发：新请求排队到下一拍', () async {
    final env = _Env();
    addTearDown(env.link.dispose);
    env.slow = true;

    env.link.start();
    await Future<void>.delayed(Duration.zero);
    expect(env.probes, 1);
    expect(env.link.state.phase, TunnelPhase.connecting);
    expect(env.link.state.detail, contains('正在建立内网穿透'));

    // 在途时再触发两次，不并发
    env.link.refreshNow();
    env.link.refreshNow();
    await env.settle();
    expect(env.probes, 1);

    env.completePending(true);
    await env.settle();
    expect(env.link.state.isOnline, isTrue);

    // 排队的刷新只改时间戳：在线态由保活节拍接管，下一拍（20 秒内）不再探测
    env.link.tick();
    await env.settle();
    expect(env.probes, 1);
    await env.advance(const Duration(seconds: 20));
    expect(env.probes, 2);
  });

  group('回前台', () {
    test('退后台久了节点自停：回前台首轮探测失败算新的一轮建立，不再按「连通过再断」', () async {
      final env = _Env();
      addTearDown(env.link.dispose);
      env.link.start();
      await env.settle();
      expect(env.link.state.isOnline, isTrue);

      // 退后台：停探测；期间节点空闲自停
      env.link.setActive(false);
      env.reach = false;
      await env.advance(const Duration(minutes: 6));
      expect(env.probes, 1);

      // 回前台：立刻探测，失败 → 建立期（stepper），「连通过」标记清零
      env.link.setActive(true);
      await env.settle();
      expect(env.probes, 2);
      expect(env.link.state.phase, TunnelPhase.offline);
      expect(env.link.state.everOnline, isFalse);
      expect(env.link.state.detail, contains('重新建立'));

      // 之后的重试失败仍属建立期，快重试从回前台起重新计
      await env.advance(const Duration(milliseconds: 1500));
      expect(env.probes, 3);
      expect(env.link.state.everOnline, isFalse);
      expect(env.link.state.detail, contains('重新建立'));

      // 节点起来后连通
      env.reach = true;
      await env.advance(const Duration(milliseconds: 1500));
      expect(env.link.state.isOnline, isTrue);
      expect(env.link.state.everOnline, isTrue);
    });

    test('短暂退后台节点还在：回前台首轮就通，相位不动；之后的断开仍是真断开', () async {
      final env = _Env();
      addTearDown(env.link.dispose);
      env.link.start();
      await env.settle();
      final phases = <TunnelPhase>[];
      env.link.changes.listen((s) => phases.add(s.phase));

      env.link.setActive(false);
      await env.advance(const Duration(seconds: 30));
      env.link.setActive(true);
      await env.settle();
      expect(env.probes, 2);
      expect(env.link.state.isOnline, isTrue);
      expect(phases, everyElement(TunnelPhase.online));

      // 这轮成功之后，前台里的保活失败仍是真断开
      env.reach = false;
      await env.advance(const Duration(seconds: 20));
      expect(env.link.state.phase, TunnelPhase.offline);
      expect(env.link.state.everOnline, isTrue);
      expect(env.link.state.detail, '连接断了，正在重试');
    });

    test('回前台前已是真断开：回后台再回来的失败同样转入建立期', () async {
      final env = _Env();
      addTearDown(env.link.dispose);
      env.link.start();
      await env.settle();
      env.reach = false;
      await env.advance(const Duration(seconds: 20));
      expect(env.link.state.everOnline, isTrue);

      env.link.setActive(false);
      env.link.setActive(true);
      await env.settle();
      expect(env.link.state.phase, TunnelPhase.offline);
      expect(env.link.state.everOnline, isFalse);
      expect(env.link.state.detail, contains('重新建立'));
    });

    test('reconnectRound：每次掉线换一个新轮次，同一轮的重试不变，连通后清零', () async {
      final env = _Env(reachable: false);
      addTearDown(env.link.dispose);
      env.link.start();
      await env.settle();
      // 冷启动首探失败：第 1 轮断开
      expect(env.link.state.phase, TunnelPhase.offline);
      expect(env.link.state.reconnectRound, 1);

      // 同一轮里的重试失败：编号不变
      await env.advance(const Duration(milliseconds: 1500));
      expect(env.probes, 2);
      expect(env.link.state.reconnectRound, 1);

      // 连通：清零
      env.reach = true;
      await env.advance(const Duration(milliseconds: 1500));
      expect(env.link.state.isOnline, isTrue);
      expect(env.link.state.reconnectRound, 0);

      // 前台内的真断开（保活失败）：新的一轮，仍是真断开
      env.reach = false;
      await env.advance(const Duration(seconds: 20));
      expect(env.link.state.phase, TunnelPhase.offline);
      expect(env.link.state.everOnline, isTrue);
      expect(env.link.state.reconnectRound, 2);

      // 退后台再回来、首轮探测失败：又是新的一轮，并转回建立期
      env.link.setActive(false);
      env.link.setActive(true);
      await env.settle();
      expect(env.link.state.reconnectRound, 3);
      expect(env.link.state.everOnline, isFalse);

      // 回前台首轮就通：不算断开，编号保持清零
      env.reach = true;
      await env.advance(const Duration(milliseconds: 1500));
      expect(env.link.state.isOnline, isTrue);
      env.link.setActive(false);
      env.link.setActive(true);
      await env.settle();
      expect(env.link.state.isOnline, isTrue);
      expect(env.link.state.reconnectRound, 0);
    });
  });
}
