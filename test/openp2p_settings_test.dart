/// OpenP2P 设置模型与持久化单测：校验、tunnelBase、脱敏、SharedPreferences 往返。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:openlistplayer/core/openp2p_settings.dart';
import 'package:openlistplayer/data/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('OpenP2pSettings 纯模型', () {
    test('默认值：未启用、家节点沿用 EmbyPlayer、端口避开 5244', () {
      const s = OpenP2pSettings();
      expect(s.enabled, isFalse);
      expect(s.peerNode, 'NeoSong.Mini');
      expect(s.localPort, 15244);
      expect(s.remotePort, 5244);
      expect(s.shareBandwidthMbps, 10);
      expect(s.isActive, isFalse);
      expect(s.tunnelBase, Uri.parse('http://127.0.0.1:15244'));
    });

    test('isActive：开关 + token + 节点名 全部合法才激活', () {
      const valid = OpenP2pSettings(
        enabled: true,
        token: '1234567890123456789',
        nodeName: 'Model-ABCD',
      );
      expect(valid.isActive, isTrue);
      expect(valid.copyWith(enabled: false).isActive, isFalse);
      expect(valid.copyWith(token: 'abc').isActive, isFalse);
      expect(valid.copyWith(token: '').isActive, isFalse);
      // uint64 溢出
      expect(
        valid.copyWith(token: '99999999999999999999999').isActive,
        isFalse,
      );
      // 节点名过短 / 过长
      expect(valid.copyWith(nodeName: 'Model').isActive, isFalse);
      expect(valid.copyWith(nodeName: 'a' * 32).isActive, isFalse);
      // 家节点为空
      expect(valid.copyWith(peerNode: ' ').isActive, isFalse);
    });

    test('normalizeToken 去空白；tokenPreview 只露尾号', () {
      expect(OpenP2pSettings.normalizeToken(' 123 456 \n'), '123456');
      const s = OpenP2pSettings(token: '1234567890123');
      expect(s.tokenPreview, '****0123');
      expect(OpenP2pSettings(token: '').tokenPreview, isEmpty);
      expect(const OpenP2pSettings(token: '123').tokenPreview, '****');
    });

    test('validationErrors 逐项报错，合法时为空', () {
      const s = OpenP2pSettings(enabled: true);
      final errors = s.validationErrors();
      expect(errors, contains(contains('token')));
      expect(errors, contains(contains('本机节点名')));

      const ok = OpenP2pSettings(
        enabled: true,
        token: '1234567890123456789',
        nodeName: 'Model-ABCD',
      );
      expect(ok.validationErrors(), isEmpty);
      // 未启用时不校验 token / 节点名（配置可以先存着不生效）
      expect(const OpenP2pSettings().validationErrors(), isEmpty);
    });

    test('validationErrors(allowEmptyNodeName)：节点名留空合法，填了仍校验长度', () {
      const blankName = OpenP2pSettings(enabled: true, token: '1234567890123456789');
      expect(blankName.validationErrors(allowEmptyNodeName: true), isEmpty);
      expect(blankName.validationErrors(), isNotEmpty); // 默认仍要求填好

      const tooShort = OpenP2pSettings(enabled: true, token: '123', nodeName: 'ab');
      expect(
        tooShort.validationErrors(allowEmptyNodeName: true),
        contains(contains('本机节点名')),
      );
    });

    test('单字段校验：文案与整组校验同源，供设置页 / 向导逐字段提示', () {
      expect(OpenP2pSettings.tokenError(' 123 456 '), isNull);
      expect(OpenP2pSettings.tokenError('abc'), 'token 必须是不超过 uint64 的十进制数字串');
      expect(OpenP2pSettings.tokenError(''), OpenP2pSettings.tokenError('abc'));
      expect(OpenP2pSettings.nodeNameError(''), OpenP2pSettings.nodeNameError('abc'));
      expect(OpenP2pSettings.nodeNameError('', allowEmpty: true), isNull);
      expect(OpenP2pSettings.nodeNameError('Model-ABCD'), isNull);
      expect(
        OpenP2pSettings.nodeNameError('太短'),
        '本机节点名长度须在 '
        '${OpenP2pSettings.minNodeNameLength}–${OpenP2pSettings.maxNodeNameLength} 个字符之间',
      );
      // 同一条配置：逐字段报出来的与整组报的第一条一致
      const bad = OpenP2pSettings(enabled: true, token: 'abc', nodeName: 'Model-ABCD');
      expect(bad.validationErrors(), [OpenP2pSettings.tokenError('abc')]);
    });

    test('copyWith / == / hashCode', () {
      const a = OpenP2pSettings(token: '123');
      final b = a.copyWith(enabled: true);
      expect(b.enabled, isTrue);
      expect(b.token, '123');
      expect(a == a.copyWith(), isTrue);
      expect(a == b, isFalse);
      expect(a.hashCode, a.copyWith().hashCode);
    });
  });

  group('SettingsService 持久化', () {
    test('保存与读取往返一致', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final svc = SettingsService(prefs);

      const saved = OpenP2pSettings(
        enabled: true,
        token: ' 1234567890123456789 ',
        nodeName: ' Model-ABCD ',
        peerNode: 'Home.Mini',
        localPort: 15245,
        remotePort: 5245,
        shareBandwidthMbps: 20,
      );
      await svc.saveOpenP2p(saved);
      final loaded = svc.load().openP2p;
      expect(loaded.enabled, isTrue);
      expect(loaded.token, '1234567890123456789');
      expect(loaded.nodeName, 'Model-ABCD');
      expect(loaded.peerNode, 'Home.Mini');
      expect(loaded.localPort, 15245);
      expect(loaded.remotePort, 5245);
      expect(loaded.shareBandwidthMbps, 20);
    });

    test('空偏好时读到默认值；脏数据被收敛回默认', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final svc = SettingsService(prefs);
      final loaded = svc.load().openP2p;
      expect(loaded.enabled, isFalse);
      expect(loaded.token, isEmpty);
      expect(loaded.peerNode, OpenP2pSettings.defaultPeerNode);
      expect(loaded.localPort, OpenP2pSettings.defaultLocalPort);

      // 写入脏数据再读：非法节点名清空、端口越界落回默认
      await prefs.setString('openp2p.node_name', 'xx');
      await prefs.setInt('openp2p.local_port', 99999);
      await prefs.setInt('openp2p.remote_port', 0);
      await prefs.setInt('openp2p.share_mbps', -5);
      final sanitized = svc.load().openP2p;
      expect(sanitized.nodeName, isEmpty);
      expect(sanitized.localPort, OpenP2pSettings.defaultLocalPort);
      expect(sanitized.remotePort, OpenP2pSettings.defaultRemotePort);
      expect(sanitized.shareBandwidthMbps, 0);
    });

    test('AppSettings 挂载 openP2p 组且参与相等比较', () async {
      SharedPreferences.setMockInitialValues({'site.url': 'http://192.168.2.29:5244'});
      final prefs = await SharedPreferences.getInstance();
      final svc = SettingsService(prefs);
      final s1 = svc.load();
      final s2 = s1.copyWith(
        openP2p: s1.openP2p.copyWith(enabled: true, token: '1234567890123456789'),
      );
      expect(s1 == s2, isFalse);
      expect(s2.openP2p.enabled, isTrue);
      expect(s1.site, s2.site);
    });
  });
}
