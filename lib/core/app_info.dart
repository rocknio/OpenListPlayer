/// 应用版本信息：「关于」页展示的版本号从随包的 pubspec.yaml 解析，与安装包 versionName 同源。
library;

/// 从 pubspec.yaml 源码里解析版本名：`version: 1.5.0+11` → `1.5.0`。
///
/// 只认行首无缩进的 `version:` 行（注释行与嵌套字段都不算），去掉 `+构建号` 后缀与引号，
/// 不引入 yaml 依赖；没有这一行或值为空时返回 null。
String? parsePubspecVersion(String source) {
  final match = RegExp(
    r'''^version:[ \t]*["']?([^\s"']+)''',
    multiLine: true,
  ).firstMatch(source);
  if (match == null) return null;
  final name = match.group(1)!.split('+').first;
  return name.isEmpty ? null : name;
}

/// 「关于」页的副标题；版本号读取中或读不到时省略版本前缀。
String aboutSubtitle(String? version) =>
    version == null ? 'OpenList 云端音视频播放器' : 'v$version · OpenList 云端音视频播放器';
