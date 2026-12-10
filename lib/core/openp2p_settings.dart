/// OpenP2P 内网穿透设置（纯数据模型）：字段校验、隧道地址计算与 token 脱敏。
///
/// 对应的节点启动配置（`OpenP2PNodeConfig`）在 `core/connection/node_manager.dart`
/// 里由 [openP2pNodeConfigOf] 产出，避免 core 依赖插件包。
library;

/// OpenP2P 内网穿透配置组。
///
/// [enabled] 为 false 或 token 未填写时走直连（`SiteConfig.baseUrl`）；
/// 激活时 API 与代理直链全部经本机隧道端口 [tunnelBase] 转发到家里节点。
class OpenP2pSettings {
  const OpenP2pSettings({
    this.enabled = false,
    this.token = '',
    this.nodeName = '',
    this.peerNode = defaultPeerNode,
    this.localPort = defaultLocalPort,
    this.remotePort = defaultRemotePort,
    this.embyPort = defaultEmbyPort,
    this.embyLocalPort = defaultEmbyLocalPort,
    this.lunaPort = defaultLunaPort,
    this.lunaLocalPort = defaultLunaLocalPort,
    this.shareBandwidthMbps = defaultShareBandwidthMbps,
  });

  /// 家里服务器在 OpenP2P 网络里的节点名（沿用 EmbyPlayer 的默认值）。
  static const String defaultPeerNode = 'NeoSong.Mini';

  /// 本机转发监听端口，刻意避开 OpenP2P App 常映射的 5244，避免共存时冲突。
  static const int defaultLocalPort = 15244;

  /// 家节点侧 OpenList 服务端口（OpenList 默认 5244）。
  static const int defaultRemotePort = 5244;

  /// 和 EmbyPlayer 约定的转发：本机 18096 → 家里 Emby 8096、本机 13000 → LunaTV 3000。
  ///
  /// 两个 App 用同一个 token 时，谁先起来谁把这几条转发一次建好，另一个探测到端口
  /// 能用就直接借，不再各起一个节点。
  static const int defaultEmbyPort = 8096;
  static const int defaultEmbyLocalPort = 18096;
  static const int defaultLunaPort = 3000;
  static const int defaultLunaLocalPort = 13000;

  static const int defaultShareBandwidthMbps = 10;

  /// 节点名字符集与长度约束（与插件包 `OpenP2PNodeConfig` 一致）。
  static const int minNodeNameLength = 8;
  static const int maxNodeNameLength = 31;

  /// 是否启用内嵌节点建隧道。
  final bool enabled;

  /// OpenP2P 账号级 node token（十进制数字串）。
  final String token;

  /// 本机节点名，全网唯一；为空时用 `suggestNodeName` 预填。
  final String nodeName;

  /// 家里服务器节点名（转发规则的目标节点）。
  final String peerNode;

  /// 本机隧道监听端口（只绑回环地址）。
  final int localPort;

  /// 家节点侧 OpenList 端口。
  final int remotePort;

  /// 家里 Emby 的端口和本机转发端口（借给 EmbyPlayer 用）。
  final int embyPort;
  final int embyLocalPort;

  /// 家里 LunaTV 的端口和本机转发端口。
  final int lunaPort;
  final int lunaLocalPort;

  /// 提供给别人中转用的带宽（Mbps），0 表示不共享（也用不了公共中转）。
  final int shareBandwidthMbps;

  /// API 走的隧道地址：`http://127.0.0.1:<localPort>`。
  Uri get tunnelBase => Uri(scheme: 'http', host: '127.0.0.1', port: localPort);

  bool get hasToken => token.trim().isNotEmpty;

  /// token 尾号脱敏预览，供设置页展示。
  String get tokenPreview {
    final t = token.trim();
    if (t.isEmpty) return '';
    return t.length <= 4 ? '****' : '****${t.substring(t.length - 4)}';
  }

  static String normalizeToken(String raw) => raw.replaceAll(RegExp(r'\s+'), '');

  static bool isValidToken(String token) {
    if (!RegExp(r'^\d{1,20}$').hasMatch(token)) return false;
    return token.length < 20 || token.compareTo('18446744073709551615') <= 0;
  }

  static bool isValidNodeName(String name) =>
      name.length >= minNodeNameLength && name.length <= maxNodeNameLength;

  // ---- 单字段校验（设置页 / 向导逐字段提示用）：返回错误文案，null 表示合法 ----
  // 文案与 [validationErrors] 里同名字段的一致，别各写各的。

  static String? tokenError(String rawToken) =>
      isValidToken(normalizeToken(rawToken)) ? null : 'token 必须是不超过 uint64 的十进制数字串';

  /// [allowEmpty]：本机节点名留空视为合法（提交时自动生成）。
  static String? nodeNameError(String rawName, {bool allowEmpty = false}) {
    final name = rawName.trim();
    if (allowEmpty && name.isEmpty) return null;
    return isValidNodeName(name)
        ? null
        : '本机节点名长度须在 $minNodeNameLength–$maxNodeNameLength 个字符之间';
  }

  /// 整组配置是否足以启动节点（开关开 + token / 本机节点名 / 家节点名全部合法）。
  bool get isActive =>
      enabled &&
      isValidToken(normalizeToken(token)) &&
      isValidNodeName(nodeName.trim()) &&
      peerNode.trim().isNotEmpty &&
      _validPort(localPort) &&
      _validPort(remotePort) &&
      _validPort(embyPort) &&
      _validPort(embyLocalPort) &&
      _validPort(lunaPort) &&
      _validPort(lunaLocalPort);

  static bool _validPort(int p) => p >= 1 && p <= 65535;

  /// 逐项校验错误信息；空列表表示全部合法。供设置表单逐字段提示。
  ///
  /// [allowEmptyNodeName]：本机节点名留空视为合法——提交时会自动生成一个
  /// （初始配置向导用；设置页开关即时生效的路径默认仍要求先填好）。
  List<String> validationErrors({bool allowEmptyNodeName = false}) {
    final errors = <String>[];
    if (enabled) {
      final tokenMsg = tokenError(token);
      if (tokenMsg != null) errors.add(tokenMsg);
      final nameMsg = nodeNameError(nodeName, allowEmpty: allowEmptyNodeName);
      if (nameMsg != null) errors.add(nameMsg);
      if (peerNode.trim().isEmpty) errors.add('家里节点名不能为空');
    }
    if (!_validPort(localPort)) errors.add('本机隧道端口须在 1–65535 之间');
    if (!_validPort(remotePort)) errors.add('OpenList 端口须在 1–65535 之间');
    if (!_validPort(embyPort) || !_validPort(embyLocalPort)) {
      errors.add('Emby 转发端口须在 1–65535 之间');
    }
    if (!_validPort(lunaPort) || !_validPort(lunaLocalPort)) {
      errors.add('LunaTV 转发端口须在 1–65535 之间');
    }
    if (shareBandwidthMbps < 0) errors.add('共享带宽不能为负数');
    return errors;
  }

  OpenP2pSettings copyWith({
    bool? enabled,
    String? token,
    String? nodeName,
    String? peerNode,
    int? localPort,
    int? remotePort,
    int? embyPort,
    int? embyLocalPort,
    int? lunaPort,
    int? lunaLocalPort,
    int? shareBandwidthMbps,
  }) =>
      OpenP2pSettings(
        enabled: enabled ?? this.enabled,
        token: token ?? this.token,
        nodeName: nodeName ?? this.nodeName,
        peerNode: peerNode ?? this.peerNode,
        localPort: localPort ?? this.localPort,
        remotePort: remotePort ?? this.remotePort,
        embyPort: embyPort ?? this.embyPort,
        embyLocalPort: embyLocalPort ?? this.embyLocalPort,
        lunaPort: lunaPort ?? this.lunaPort,
        lunaLocalPort: lunaLocalPort ?? this.lunaLocalPort,
        shareBandwidthMbps: shareBandwidthMbps ?? this.shareBandwidthMbps,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OpenP2pSettings &&
          other.enabled == enabled &&
          other.token == token &&
          other.nodeName == nodeName &&
          other.peerNode == peerNode &&
          other.localPort == localPort &&
          other.remotePort == remotePort &&
          other.embyPort == embyPort &&
          other.embyLocalPort == embyLocalPort &&
          other.lunaPort == lunaPort &&
          other.lunaLocalPort == lunaLocalPort &&
          other.shareBandwidthMbps == shareBandwidthMbps;

  @override
  int get hashCode => Object.hash(
        enabled,
        token,
        nodeName,
        peerNode,
        localPort,
        remotePort,
        embyPort,
        embyLocalPort,
        lunaPort,
        lunaLocalPort,
        shareBandwidthMbps,
      );
}
