/// 拖动调节类手势（音量 / 亮度）的触感规则：只在有意义的边界上震，纯函数便于单测。
library;

/// 这次拖动位移之后要不要震一下。
///
/// [before] / [after] 是调节前后的值（已按 [min] / [max] 截断）。只在有意义的边界上震：
/// 跨过 [muteAt]（进出静音），或从区间内第一次顶到 [min] / [max]；贴着边界继续拖不重复震，
/// 区间内连续拖动也不逐格震（会很吵）。[muteAt] 为空表示这个量没有「静音」的概念（亮度）。
bool dragBoundaryTick({
  required double before,
  required double after,
  required double min,
  required double max,
  double? muteAt,
}) {
  if (muteAt != null && (before <= muteAt) != (after <= muteAt)) return true;
  if (after >= max && before < max) return true;
  if (after <= min && before > min) return true;
  return false;
}
