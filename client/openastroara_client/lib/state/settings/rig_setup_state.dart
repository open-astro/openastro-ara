import 'dart:io' show InternetAddress, InternetAddressType;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/profile_api.dart';
import '../../util/host_port.dart';
import 'loaded_section.dart';

/// What the rig must know that no device reports (`rig-setup`): how long to
/// wait after a slew, how far the rotator may turn, and where AlpacaBridge is.
/// Null is a value here: no wait of its own, no limits, no address.
@immutable
class RigSetup {
  const RigSetup({
    this.slewSettleSeconds,
    this.rotatorMinDeg,
    this.rotatorMaxDeg,
    this.bridgeAddress,
  });

  /// Null: Ara's own wait. 0: none.
  final int? slewSettleSeconds;

  /// The rotator's own (mechanical) angles. The range runs up from
  /// [rotatorMinDeg] to [rotatorMaxDeg], past 0 when the first is the larger.
  final double? rotatorMinDeg;
  final double? rotatorMaxDeg;

  /// `host` or `host:port`.
  final String? bridgeAddress;

  bool get hasRotatorLimits => rotatorMinDeg != null || rotatorMaxDeg != null;

  static const maxSettleSeconds = 120;

  RigSetup withSettle(int? seconds) => RigSetup(
    slewSettleSeconds: seconds,
    rotatorMinDeg: rotatorMinDeg,
    rotatorMaxDeg: rotatorMaxDeg,
    bridgeAddress: bridgeAddress,
  );

  RigSetup withRotator(double? min, double? max) => RigSetup(
    slewSettleSeconds: slewSettleSeconds,
    rotatorMinDeg: min,
    rotatorMaxDeg: max,
    bridgeAddress: bridgeAddress,
  );

  RigSetup withBridge(String? address) => RigSetup(
    slewSettleSeconds: slewSettleSeconds,
    rotatorMinDeg: rotatorMinDeg,
    rotatorMaxDeg: rotatorMaxDeg,
    bridgeAddress: address,
  );

  @override
  bool operator ==(Object other) =>
      other is RigSetup &&
      other.slewSettleSeconds == slewSettleSeconds &&
      other.rotatorMinDeg == rotatorMinDeg &&
      other.rotatorMaxDeg == rotatorMaxDeg &&
      other.bridgeAddress == bridgeAddress;

  @override
  int get hashCode => Object.hash(
    slewSettleSeconds,
    rotatorMinDeg,
    rotatorMaxDeg,
    bridgeAddress,
  );
}

bool settleSecondsAllowed(int seconds) =>
    seconds >= 0 && seconds <= RigSetup.maxSettleSeconds;

/// Why the rig refuses a pair of rotator limits (its `RotatorRange.Error`).
enum RotatorLimitsProblem { oneMissing, outOfBounds, sameAngle, fullTurn }

RotatorLimitsProblem? rotatorLimitsProblem(double? min, double? max) {
  if (min == null && max == null) return null;
  if (min == null || max == null) return RotatorLimitsProblem.oneMissing;
  if (!min.isFinite || !max.isFinite || min.abs() > 360 || max.abs() > 360) {
    return RotatorLimitsProblem.outOfBounds;
  }
  final span = max < min ? max - min + 360 : max - min;
  if (span <= 0) return RotatorLimitsProblem.sameAngle;
  // The rig must be able to tell one end from the other.
  return span > 358 ? RotatorLimitsProblem.fullTurn : null;
}

final _hostName = RegExp(
  r'^(?!-)[\p{L}\p{N}_-]{1,63}(\.(?!-)[\p{L}\p{N}_-]{1,63})*\.?$',
  unicode: true,
);
final _portAtTheEnd = RegExp(r':\d+$');

/// Whether [text] is an address the rig can use (its `AlpacaBridgeAddress`):
/// `host` or `host:port`, an IPv6 address with a port in brackets. Blank is no
/// address, which is fine. `OpenAstroAra.Test/bridge-addresses.json` holds the
/// cases both sides are tested with.
bool bridgeAddressAllowed(String? text) {
  final raw = text?.trim() ?? '';
  if (raw.isEmpty) return true;
  final (:host, :port) = parseHostPort(raw);
  if (host == null) return false;
  final hostOnly = raw == host;
  if (!hostOnly &&
      (port == null || port < 1 || port > 65535 || !_portAtTheEnd.hasMatch(raw))) {
    return false;
  }
  final bare = host.startsWith('[') && host.endsWith(']')
      ? host.substring(1, host.length - 1)
      : host;
  return bare.contains(':') || bare != host
      ? InternetAddress.tryParse(bare)?.type == InternetAddressType.IPv6
      : _hostName.hasMatch(bare);
}

/// The rig answered that it has no such section: its software is older.
bool rigIsTooOldForSetup(Object? error) =>
    error is DioException && error.response?.statusCode == 404;

/// The rig's copy, or null from a rig that is too old to have one.
Future<Tagged<RigSetup>?> readRigSetup(ProfileApi api) async {
  try {
    return await api.getRigSetupSection();
  } on DioException catch (e) {
    if (rigIsTooOldForSetup(e)) return null;
    rethrow;
  }
}

class RigSetupNotifier extends SectionNotifier<RigSetup> {
  void setSettle(int? seconds) {
    if (seconds != null && !settleSecondsAllowed(seconds)) return;
    edit((v) => v.withSettle(seconds));
  }

  // One angle at a time, so a half-typed pair is held; the page does not save
  // it ([rotatorLimitsProblem]).
  void setRotatorMin(double? deg) =>
      edit((v) => v.withRotator(deg, v.rotatorMaxDeg));
  void setRotatorMax(double? deg) =>
      edit((v) => v.withRotator(v.rotatorMinDeg, deg));

  void setBridge(String text) {
    final address = text.trim();
    edit((v) => v.withBridge(address.isEmpty ? null : address));
  }

  @override
  Future<Tagged<RigSetup>> fetch(ProfileApi api) => api.getRigSetupSection();

  @override
  Future<Tagged<RigSetup>> send(ProfileApi api, RigSetup value, String? etag) =>
      api.putRigSetupSection(value, ifMatch: etag);
}

final rigSetupProvider =
    NotifierProvider<RigSetupNotifier, LoadedSection<RigSetup>>(
      RigSetupNotifier.new,
    );
