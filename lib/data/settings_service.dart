/// 应用设置（SharedPreferences）：站点地址、排序、播放模式、后台声音、缓冲档、全局倍速、OpenP2P 内网穿透。
library;

import 'package:shared_preferences/shared_preferences.dart';

import '../core/models.dart';
import '../core/openp2p_settings.dart';

class AppSettings {
  const AppSettings({
    required this.site,
    this.sortMode = SortMode.natural,
    this.defaultPlayMode = PlayMode.sequentialLoop,
    this.videoBackgroundAudio = true,
    this.bufferProfile = BufferProfile.balanced,
    this.globalSpeed = 1.0,
    this.themePreference = AppThemePreference.light,
    this.openP2p = const OpenP2pSettings(),
  });

  final SiteConfig? site;
  final SortMode sortMode;
  final PlayMode defaultPlayMode;
  final bool videoBackgroundAudio;
  final BufferProfile bufferProfile;
  final double globalSpeed;
  final AppThemePreference themePreference;
  final OpenP2pSettings openP2p;

  AppSettings copyWith({
    SiteConfig? site,
    bool clearSite = false,
    SortMode? sortMode,
    PlayMode? defaultPlayMode,
    bool? videoBackgroundAudio,
    BufferProfile? bufferProfile,
    double? globalSpeed,
    AppThemePreference? themePreference,
    OpenP2pSettings? openP2p,
  }) =>
      AppSettings(
        site: clearSite ? null : (site ?? this.site),
        sortMode: sortMode ?? this.sortMode,
        defaultPlayMode: defaultPlayMode ?? this.defaultPlayMode,
        videoBackgroundAudio: videoBackgroundAudio ?? this.videoBackgroundAudio,
        bufferProfile: bufferProfile ?? this.bufferProfile,
        globalSpeed: globalSpeed ?? this.globalSpeed,
        themePreference: themePreference ?? this.themePreference,
        openP2p: openP2p ?? this.openP2p,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppSettings &&
          other.site == site &&
          other.sortMode == sortMode &&
          other.defaultPlayMode == defaultPlayMode &&
          other.videoBackgroundAudio == videoBackgroundAudio &&
          other.bufferProfile == bufferProfile &&
          other.globalSpeed == globalSpeed &&
          other.themePreference == themePreference &&
          other.openP2p == openP2p;

  @override
  int get hashCode => Object.hash(
        site,
        sortMode,
        defaultPlayMode,
        videoBackgroundAudio,
        bufferProfile,
        globalSpeed,
        themePreference,
        openP2p,
      );
}

class SettingsService {
  SettingsService(this._prefs);
  final SharedPreferences _prefs;

  static const _kSiteName = 'site.name';
  static const _kSiteUrl = 'site.url';
  static const _kSort = 'browser.sort';
  static const _kPlayMode = 'play.mode.default';
  static const _kVideoBgAudio = 'play.video_bg_audio';
  static const _kBuffer = 'play.buffer_profile';
  static const _kSpeed = 'play.global_speed';
  static const _kTheme = 'ui.theme_mode';
  static const _kOpenP2pEnabled = 'openp2p.enabled';
  static const _kOpenP2pToken = 'openp2p.token';
  static const _kOpenP2pNodeName = 'openp2p.node_name';
  static const _kOpenP2pPeerNode = 'openp2p.peer_node';
  static const _kOpenP2pLocalPort = 'openp2p.local_port';
  static const _kOpenP2pRemotePort = 'openp2p.remote_port';
  static const _kOpenP2pEmbyPort = 'openp2p.emby_port';
  static const _kOpenP2pEmbyLocalPort = 'openp2p.emby_local_port';
  static const _kOpenP2pLunaPort = 'openp2p.luna_port';
  static const _kOpenP2pLunaLocalPort = 'openp2p.luna_local_port';
  static const _kOpenP2pShareMbps = 'openp2p.share_mbps';

  AppSettings load() {
    final rawUrl = _prefs.getString(_kSiteUrl);
    final url = rawUrl == null ? null : SiteConfig.tryNormalizeUrl(rawUrl);
    final site = url == null
        ? null
        : SiteConfig(baseUrl: url, name: _prefs.getString(_kSiteName));
    final rawSpeed = _prefs.getDouble(_kSpeed) ?? 1.0;
    final speed = rawSpeed.isFinite && rawSpeed > 0 ? rawSpeed.clamp(0.25, 4.0) : 1.0;
    return AppSettings(
      site: site,
      sortMode: _enumFromString(SortMode.values, _prefs.getString(_kSort), SortMode.natural),
      defaultPlayMode:
          _enumFromString(PlayMode.values, _prefs.getString(_kPlayMode), PlayMode.sequentialLoop),
      videoBackgroundAudio: _prefs.getBool(_kVideoBgAudio) ?? true,
      bufferProfile:
          _enumFromString(BufferProfile.values, _prefs.getString(_kBuffer), BufferProfile.balanced),
      globalSpeed: speed,
      themePreference: _enumFromString(
        AppThemePreference.values,
        _prefs.getString(_kTheme),
        AppThemePreference.light,
      ),
      openP2p: _loadOpenP2p(),
    );
  }

  OpenP2pSettings _loadOpenP2p() {
    final token = OpenP2pSettings.normalizeToken(_prefs.getString(_kOpenP2pToken) ?? '');
    final rawNodeName = (_prefs.getString(_kOpenP2pNodeName) ?? '').trim();
    final rawPeerNode = (_prefs.getString(_kOpenP2pPeerNode) ?? '').trim();
    final localPort =
        _prefs.getInt(_kOpenP2pLocalPort) ?? OpenP2pSettings.defaultLocalPort;
    final remotePort =
        _prefs.getInt(_kOpenP2pRemotePort) ?? OpenP2pSettings.defaultRemotePort;
    final shareMbps =
        _prefs.getInt(_kOpenP2pShareMbps) ?? OpenP2pSettings.defaultShareBandwidthMbps;
    return OpenP2pSettings(
      enabled: _prefs.getBool(_kOpenP2pEnabled) ?? false,
      token: token,
      // 历史值超长/为空时落回默认，避免脏数据卡死节点名校验
      nodeName: rawNodeName.isEmpty || !OpenP2pSettings.isValidNodeName(rawNodeName)
          ? ''
          : rawNodeName,
      peerNode: rawPeerNode.isEmpty ? OpenP2pSettings.defaultPeerNode : rawPeerNode,
      localPort: localPort >= 1 && localPort <= 65535
          ? localPort
          : OpenP2pSettings.defaultLocalPort,
      remotePort: remotePort >= 1 && remotePort <= 65535
          ? remotePort
          : OpenP2pSettings.defaultRemotePort,
      embyPort:
          _prefs.getInt(_kOpenP2pEmbyPort) ?? OpenP2pSettings.defaultEmbyPort,
      embyLocalPort:
          _prefs.getInt(_kOpenP2pEmbyLocalPort) ??
          OpenP2pSettings.defaultEmbyLocalPort,
      lunaPort:
          _prefs.getInt(_kOpenP2pLunaPort) ?? OpenP2pSettings.defaultLunaPort,
      lunaLocalPort:
          _prefs.getInt(_kOpenP2pLunaLocalPort) ??
          OpenP2pSettings.defaultLunaLocalPort,
      shareBandwidthMbps: shareMbps < 0 ? 0 : shareMbps,
    );
  }

  Future<void> saveSite(SiteConfig? site) async {
    final url = site == null ? null : SiteConfig.tryNormalizeUrl(site.baseUrl);
    if (site == null || url == null) {
      await _prefs.remove(_kSiteUrl);
      await _prefs.remove(_kSiteName);
      return;
    }
    await _prefs.setString(_kSiteUrl, url);
    final name = site.name?.trim() ?? '';
    name.isEmpty ? await _prefs.remove(_kSiteName) : await _prefs.setString(_kSiteName, name);
  }

  Future<void> saveSortMode(SortMode mode) => _prefs.setString(_kSort, mode.name);

  Future<void> saveDefaultPlayMode(PlayMode mode) => _prefs.setString(_kPlayMode, mode.name);

  Future<void> saveVideoBackgroundAudio(bool v) => _prefs.setBool(_kVideoBgAudio, v);

  Future<void> saveBufferProfile(BufferProfile p) => _prefs.setString(_kBuffer, p.name);

  Future<void> saveGlobalSpeed(double s) => _prefs.setDouble(_kSpeed, s);

  Future<void> saveThemePreference(AppThemePreference pref) =>
      _prefs.setString(_kTheme, pref.name);

  /// 落盘 OpenP2P 配置组（token 规整为纯数字串、文本字段去首尾空白）。
  Future<void> saveOpenP2p(OpenP2pSettings s) async {
    await _prefs.setBool(_kOpenP2pEnabled, s.enabled);
    await _prefs.setString(_kOpenP2pToken, OpenP2pSettings.normalizeToken(s.token));
    await _prefs.setString(_kOpenP2pNodeName, s.nodeName.trim());
    await _prefs.setString(_kOpenP2pPeerNode, s.peerNode.trim());
    await _prefs.setInt(_kOpenP2pLocalPort, s.localPort);
    await _prefs.setInt(_kOpenP2pRemotePort, s.remotePort);
    await _prefs.setInt(_kOpenP2pEmbyPort, s.embyPort);
    await _prefs.setInt(_kOpenP2pEmbyLocalPort, s.embyLocalPort);
    await _prefs.setInt(_kOpenP2pLunaPort, s.lunaPort);
    await _prefs.setInt(_kOpenP2pLunaLocalPort, s.lunaLocalPort);
    await _prefs.setInt(_kOpenP2pShareMbps, s.shareBandwidthMbps);
  }

  T _enumFromString<T extends Enum>(List<T> values, String? s, T fallback) {
    if (s == null) return fallback;
    for (final v in values) {
      if (v.name == s) return v;
    }
    return fallback;
  }
}
