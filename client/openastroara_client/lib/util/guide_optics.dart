/// §63.19 guide-setup-type helpers — pure math, no Flutter imports.
///
/// An off-axis guider (OAG) sits behind the SAME optical train as the main
/// camera, so its guide focal length is not user-entered: it is the main
/// telescope's focal length times the reducer/barlow factor.
library;

/// Derived guide focal length (mm, rounded to the nearest integer) for an
/// off-axis guider: `opticsFocalLengthMm × reducerFactor`.
///
/// Returns 0 ("unset" — the daemon keeps the OpenAstro Guider profile default) when the
/// main optics aren't configured yet (focal length ≤ 0) or the reducer factor
/// is non-positive (physically impossible; the optics section rejects it too).
int derivedOagGuideFocalLength(double opticsFocalLengthMm, double reducerFactor) {
  if (opticsFocalLengthMm <= 0 || reducerFactor <= 0) return 0;
  return (opticsFocalLengthMm * reducerFactor).round();
}

/// The reducer factor the OAG derivation should use given the base profile's
/// optics section: the base value when it's a usable positive number, else
/// 1.0. Shared by the wizard's preview AND its save mapper so the number the
/// user sees is the number that gets persisted.
double effectiveOagReducerFactor(double? baseReducerFactor) =>
    (baseReducerFactor != null && baseReducerFactor > 0)
        ? baseReducerFactor
        : 1.0;

/// True when a guide scope's focal length equals the main scope's (with or without the reducer): the
/// signature of a value copied from the main optics, not measured. Off-axis guiders share the train on
/// purpose, so callers ask only for a separate guide scope. 0 means unset on either side.
bool guideFocalLengthLooksCopiedFromMainScope(
  int guideFocalLengthMm,
  double mainFocalLengthMm,
  double reducerFactor,
) {
  if (guideFocalLengthMm <= 0 || mainFocalLengthMm <= 0) return false;
  return guideFocalLengthMm == mainFocalLengthMm.round() ||
      guideFocalLengthMm ==
          derivedOagGuideFocalLength(mainFocalLengthMm, reducerFactor);
}

/// Arc-seconds per pixel for [pixelSizeUm] behind [focalLengthMm], or null
/// when either is unset (≤ 0). The daemon's GuidingUnits.ImageScale.
double? imageScaleArcsecPerPx(double pixelSizeUm, double focalLengthMm) =>
    pixelSizeUm > 0 && focalLengthMm > 0
        ? 206.265 * pixelSizeUm / focalLengthMm
        : null;

/// The dither size in guide-camera pixels for [mainPx] main-camera pixels:
/// × main scale ÷ guide scale, as the daemon sends it. Null when a scale is
/// unknown (the daemon then sends the number as it is).
double? ditherGuidePx(double mainPx, double? mainScale, double? guideScale) =>
    mainScale != null && guideScale != null && guideScale > 0
        ? mainPx * mainScale / guideScale
        : null;

/// A settle tolerance in arc-seconds as guide-camera pixels, or null when the
/// guide scale is unknown.
double? settleGuidePx(double arcsec, double? guideScale) =>
    guideScale != null && guideScale > 0 ? arcsec / guideScale : null;
