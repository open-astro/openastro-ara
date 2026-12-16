import '../services/dso_catalog_service.dart';

PlanningDso _o(
  String id,
  String name,
  String type,
  double mag,
  double ra,
  double dec,
) => PlanningDso(
  id: id,
  name: name,
  type: type,
  magnitude: mag,
  raDeg: ra,
  decDeg: dec,
);

/// The daemon's hardcoded starter catalog (TonightSkyService.Catalog),
/// verbatim: J2000 positions, OpenNGC type codes where definite. The LAST
/// resort — the cached openngc-dso mirror (dso_catalog_state.dart) supersedes
/// it whenever this machine has connected to a daemon with the catalog
/// installed.
final List<PlanningDso> starterTonightCatalog = [
  _o('M31', 'Andromeda Galaxy', 'galaxy', 3.4, 10.685, 41.269),
  _o('M33', 'Triangulum Galaxy', 'galaxy', 5.7, 23.462, 30.660),
  // OpenNGC type codes (not the old human-readable strings) so the §36.8
  // type-based score factor applies on the starter path too (#858 review).
  _o('M45', 'Pleiades', 'OCl', 1.6, 56.750, 24.117),
  _o('M1', 'Crab Nebula', 'SNR', 8.4, 83.633, 22.014),
  _o('M42', 'Orion Nebula', 'HII', 4.0, 83.822, -5.391),
  _o('NGC2237', 'Rosette Nebula', 'HII', 9.0, 97.950, 5.050),
  _o("M81", "Bode's Galaxy", 'galaxy', 6.9, 148.888, 69.065),
  _o('M97', 'Owl Nebula', 'PN', 9.9, 168.699, 55.019),
  _o('M104', 'Sombrero Galaxy', 'galaxy', 8.0, 189.998, -11.623),
  _o('M63', 'Sunflower Galaxy', 'galaxy', 8.6, 198.955, 42.029),
  _o('M51', 'Whirlpool Galaxy', 'galaxy', 8.4, 202.470, 47.195),
  _o('M101', 'Pinwheel Galaxy', 'galaxy', 7.9, 210.802, 54.349),
  _o('M13', 'Hercules Cluster', 'GCl', 5.8, 250.423, 36.461),
  _o('M20', 'Trifid Nebula', 'nebula', 6.3, 270.600, -23.030),
  _o('M8', 'Lagoon Nebula', 'HII', 6.0, 270.904, -24.387),
  _o('M16', 'Eagle Nebula', 'HII', 6.0, 274.700, -13.807),
  _o('M17', 'Omega Nebula', 'HII', 6.0, 275.196, -16.171),
  _o('M57', 'Ring Nebula', 'PN', 8.8, 283.396, 33.029),
  _o('M27', 'Dumbbell Nebula', 'PN', 7.4, 299.901, 22.721),
  _o('NGC7000', 'North America Nebula', 'HII', 4.0, 314.750, 44.330),
];
