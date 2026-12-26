// FlexPlayer patch: see PATCHES.md.
import 'dart:math' as math;

/// The size to draw a [videoWidth]×[videoHeight] picture at so that it fits
/// [boxWidth]×[boxHeight] pixels, or null when it already fits. Never enlarges
/// and keeps the proportions. With [eitherWay] the box may also be turned by
/// 90°, for screens that rotate: the larger of the two results is used.
({int width, int height})? fitVideoSize(
  int videoWidth,
  int videoHeight,
  num boxWidth,
  num boxHeight, {
  bool eitherWay = false,
}) {
  if (videoWidth <= 0 || videoHeight <= 0 || boxWidth < 16 || boxHeight < 16) return null;
  var scale = math.min(boxWidth / videoWidth, boxHeight / videoHeight);
  if (eitherWay) {
    scale = math.max(scale, math.min(boxHeight / videoWidth, boxWidth / videoHeight));
  }
  if (scale >= 1) return null;
  return (
    width: math.max(2, (videoWidth * scale).round()),
    height: math.max(2, (videoHeight * scale).round()),
  );
}
