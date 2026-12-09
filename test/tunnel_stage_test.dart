/// 连接阶段推导单测：阶段门控、乱序信号、停滞计时与重置。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:openlistplayer/core/connection/tunnel_link.dart';
import 'package:openlistplayer/core/connection/tunnel_stage.dart';

void main() {
  group('completedStageCount 按最弱信号门控', () {
    test('什么信号都没有时停在「启动节点」', () {
      expect(
        completedStageCount(
          nodeRunning: false,
          signedIn: false,
          tunnelEstablished: false,
        ),
        0,
      );
    });

    test('节点在跑但未登录 → 第 1 步完成', () {
      expect(
        completedStageCount(
          nodeRunning: true,
          signedIn: false,
          tunnelEstablished: false,
        ),
        1,
      );
    });

    test('已登录但隧道未建立 → 第 2 步完成', () {
      expect(
        completedStageCount(
          nodeRunning: true,
          signedIn: true,
          tunnelEstablished: false,
        ),
        2,
      );
    });

    test('隧道建立 → 第 3 步完成，「验证连通」为当前步', () {
      expect(
        completedStageCount(
          nodeRunning: true,
          signedIn: true,
          tunnelEstablished: true,
        ),
        3,
      );
    });

    test('乱序日志：先见隧道、未见登录时仍停在「节点登录」，不冒进', () {
      expect(
        completedStageCount(
          nodeRunning: true,
          signedIn: false,
          tunnelEstablished: true,
        ),
        1,
      );
    });
  });

  group('isTunnelEstablishing 建立期判定', () {
    test('从未连通过且无故障信号 → 建立期（冷启动首轮 ping 被拒）', () {
      expect(
        isTunnelEstablishing(everOnline: false, nodeFailed: false, peerOffline: false),
        isTrue,
      );
    });

    test('连通过再断 → 非建立期（真断开，胶囊显示断开态）', () {
      expect(
        isTunnelEstablishing(everOnline: true, nodeFailed: false, peerOffline: false),
        isFalse,
      );
    });

    test('节点启动失败 → 非建立期（胶囊不按连接中展示）', () {
      expect(
        isTunnelEstablishing(everOnline: false, nodeFailed: true, peerOffline: false),
        isFalse,
      );
    });

    test('对端下线 → 非建立期（家里节点不在线，重试也无济于事）', () {
      expect(
        isTunnelEstablishing(everOnline: false, nodeFailed: false, peerOffline: true),
        isFalse,
      );
    });
  });

  group('TunnelStageTracker 停滞计时', () {
    test('阶段推进时重置计时，不误报停滞', () {
      var now = DateTime(2026, 12, 7, 10);
      final tracker = TunnelStageTracker(now: () => now);

      // 第 0 秒：启动节点中
      var view = tracker.track(nodeRunning: false, signedIn: false, tunnelEstablished: false);
      expect(view.completed, 0);
      expect(view.stalled, isFalse);

      // 第 25 秒仍卡在第 0 步：未到阈值
      now = now.add(const Duration(seconds: 25));
      view = tracker.track(nodeRunning: false, signedIn: false, tunnelEstablished: false);
      expect(view.stalled, isFalse);

      // 第 26 秒推进到登录：计时重置
      now = now.add(const Duration(seconds: 1));
      view = tracker.track(nodeRunning: true, signedIn: false, tunnelEstablished: false);
      expect(view.completed, 1);
      expect(view.stalled, isFalse);
    });

    test('同一阶段停滞超过 30 秒才标记 stalled', () {
      var now = DateTime(2026, 12, 7, 10);
      final tracker = TunnelStageTracker(now: () => now);
      tracker.track(nodeRunning: false, signedIn: false, tunnelEstablished: false);

      now = now.add(const Duration(seconds: 30));
      expect(
        tracker.track(nodeRunning: false, signedIn: false, tunnelEstablished: false).stalled,
        isFalse,
      );

      now = now.add(const Duration(seconds: 1));
      expect(
        tracker.track(nodeRunning: false, signedIn: false, tunnelEstablished: false).stalled,
        isTrue,
      );
    });

    test('current 指向进行中的那一步', () {
      var now = DateTime(2026, 12, 7, 10);
      final tracker = TunnelStageTracker(now: () => now);
      var view = tracker.track(nodeRunning: false, signedIn: false, tunnelEstablished: false);
      expect(view.current, TunnelStage.startNode);

      view = tracker.track(nodeRunning: true, signedIn: true, tunnelEstablished: true);
      expect(view.current, TunnelStage.verify);
    });
  });

  test('阶段标签按展示顺序排列', () {
    expect(
      TunnelStage.values.map((s) => s.label).toList(),
      ['启动节点', '节点登录', '建立隧道', '验证连通'],
    );
  });

  group('isTunnelReconnecting：offline 且带断开轮次就算，不区分是怎么断的', () {
    test('offline 且带轮次编号：算', () {
      expect(
        isTunnelReconnecting(
          const TunnelLinkState(phase: TunnelPhase.offline, reconnectRound: 3),
        ),
        isTrue,
      );
    });

    test('offline 但没有轮次编号：不算（链路进入 offline 时总会给编号，这里只是防御）', () {
      expect(
        isTunnelReconnecting(const TunnelLinkState(phase: TunnelPhase.offline)),
        isFalse,
      );
    });

    test('已连通 / connecting / idle 即使残留编号也不算', () {
      for (final phase in [
        TunnelPhase.online,
        TunnelPhase.connecting,
        TunnelPhase.idle,
      ]) {
        expect(
          isTunnelReconnecting(TunnelLinkState(phase: phase, reconnectRound: 3)),
          isFalse,
          reason: '$phase',
        );
      }
    });
  });
}
