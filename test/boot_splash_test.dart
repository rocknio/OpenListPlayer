/// 启动引导测试：BootGate 闸门时序（就绪/失败降级）与 BootSplash 品牌元素。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openlistplayer/core/models.dart';
import 'package:openlistplayer/ui/boot_splash.dart';
import 'package:openlistplayer/ui/icons.dart';

Widget _fakeApp() => MaterialApp(
      debugShowCheckedModeBanner: false,
      home: const Scaffold(body: Center(child: Text('fake-app'))),
    );

Future<void> _pumpGate(WidgetTester tester, Future<void> ready) => tester.pumpWidget(
      BootGate(
        ready: ready,
        themePreference: AppThemePreference.light,
        child: _fakeApp(),
      ),
    );

void main() {
  testWidgets('启动页品牌元素：声环微标 + 云序字标 + 三柱声波', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: BootSplash()),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(YunxuLogoMark), findsOneWidget);
    expect(find.text('云序'), findsOneWidget);
    expect(find.byType(PlayingWaveBars), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('BootGate：ready 前只有启动页；完成后淡出露出 App 并移除启动页', (tester) async {
    final ready = Completer<void>();
    await _pumpGate(tester, ready.future);
    await tester.pump();
    expect(find.byType(BootSplash), findsOneWidget);
    expect(find.text('fake-app'), findsNothing);

    ready.complete();
    await tester.pump(); // App 挂载（启动页仍盖在上面）
    expect(find.text('fake-app'), findsOneWidget);
    expect(find.byType(BootSplash), findsOneWidget);
    // postFrame 启动 320ms 淡出
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(); // whenComplete 移除启动页
    expect(find.byType(BootSplash), findsNothing);
    expect(find.text('fake-app'), findsOneWidget);
  });

  testWidgets('BootGate：重初始化失败也降级进入 App，不卡在启动页', (tester) async {
    final ready = Completer<void>();
    await _pumpGate(tester, ready.future);
    await tester.pump();
    expect(find.byType(BootSplash), findsOneWidget);

    ready.completeError(StateError('init boom'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(BootSplash), findsNothing);
    expect(find.text('fake-app'), findsOneWidget);
  });

  testWidgets('BootGate：挂载时已就绪（快机器）也先展示一帧启动页再淡入', (tester) async {
    await _pumpGate(tester, Future<void>.value());
    await tester.pump();
    expect(find.byType(BootSplash), findsOneWidget);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('fake-app'), findsOneWidget);
  });
}
