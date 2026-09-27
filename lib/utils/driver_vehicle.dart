import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/api_service.dart';
import '../services/storage_service.dart';

/// The vehicle classes the driver marker can represent.
///
/// Each maps to its own top-down artwork in `assets/icons/` — see
/// `MapUtils.vehicleIcon`.
enum VehicleKind {
  /// Two wheelers.
  bike,

  /// Three wheelers (auto rickshaw).
  auto,

  /// Four wheelers seating up to four riders.
  car,

  /// Larger four wheelers — SUVs / MPVs seating five or more.
  carLarge,
}

/// Resolves which vehicle the signed-in driver actually drives, so the map
/// marker is their bike / auto / car rather than one hard-coded car image.
///
/// The answer changes about as often as the driver buys a new vehicle, so it
/// is held in memory for the session and mirrored into storage: the next cold
/// start paints the right icon without waiting on a profile request.
class DriverVehicle {
  DriverVehicle._();

  static VehicleKind? _kind;
  static Future<VehicleKind>? _pending;

  /// The kind resolved so far, or null if nothing has resolved it yet.
  static VehicleKind? get cached => _kind;

  /// Records the vehicle from a `vehicleType` node a screen has already
  /// fetched, so nothing else has to ask the API for it.
  static void remember(Object? vehicleType) {
    final kind = kindFrom(vehicleType);
    if (kind == null || kind == _kind) return;
    _kind = kind;
    unawaited(StorageService.saveVehicleKind(kind.name));
  }

  /// Clears the session's answer — call on logout, alongside
  /// [StorageService.clearAll].
  static void forget() {
    _kind = null;
    _pending = null;
  }

  /// The driver's vehicle kind, reading storage first and the driver profile
  /// second. Falls back to [VehicleKind.car] when neither can say.
  static Future<VehicleKind> resolve() {
    final known = _kind;
    if (known != null) return Future.value(known);
    return _pending ??= _resolveUncached();
  }

  static Future<VehicleKind> _resolveUncached() async {
    try {
      final stored = await StorageService.getVehicleKind();
      _kind ??= _byName(stored);

      final token = ApiService.authToken ?? await StorageService.getAuthToken();
      if (token != null) {
        final profile = await ApiService().getDriverProfile(token);
        final fresh = kindFrom(profile?['vehicleType']);
        if (fresh != null) {
          _kind = fresh;
          unawaited(StorageService.saveVehicleKind(fresh.name));
        }
      }
    } catch (e) {
      debugPrint('Vehicle type lookup failed: $e — using ${_kind ?? 'car'}');
    }
    _pending = null;
    return _kind ?? VehicleKind.car;
  }

  /// Maps a profile's `vehicleType` node onto a marker class.
  ///
  /// The node is either a plain string (`'BIKE'`) or an object carrying
  /// `vehicleType` / `name` and, on payloads that have it, a seat `capacity`.
  /// Returns null when it says too little to tell.
  static VehicleKind? kindFrom(Object? vehicleType) {
    final raw =
        (vehicleType is Map
                ? (vehicleType['vehicleType'] ?? vehicleType['name'])
                : vehicleType)
            ?.toString()
            .toUpperCase() ??
        '';
    final capacity = vehicleType is Map
        ? _asInt(vehicleType['capacity'])
        : null;

    if (_mentions(raw, const [
      'BIKE',
      'SCOOT',
      'MOTOR',
      'TWO WHEEL',
      'TWO-WHEEL',
    ])) {
      return VehicleKind.bike;
    }
    if (_mentions(raw, const [
      'AUTO',
      'RICKSHAW',
      'TUK',
      'THREE WHEEL',
      'THREE-WHEEL',
    ])) {
      return VehicleKind.auto;
    }
    if (_mentions(raw, const ['SUV', 'MPV', 'MUV', 'XL', 'VAN'])) {
      return VehicleKind.carLarge;
    }
    if (_mentions(raw, const [
      'CAR',
      'SEDAN',
      'HATCH',
      'MINI',
      'PRIME',
      'FOUR WHEEL',
      'FOUR-WHEEL',
    ])) {
      // A six seater gets the bigger artwork; anything up to four the small one.
      return capacity != null && capacity > 4
          ? VehicleKind.carLarge
          : VehicleKind.car;
    }

    // Older payloads name nothing useful and only carry the seat count.
    if (capacity != null) {
      if (capacity <= 1) return VehicleKind.bike;
      if (capacity <= 3) return VehicleKind.auto;
      return capacity > 4 ? VehicleKind.carLarge : VehicleKind.car;
    }
    return null;
  }

  static bool _mentions(String raw, List<String> needles) =>
      needles.any(raw.contains);

  static VehicleKind? _byName(String? name) {
    if (name == null || name.isEmpty) return null;
    for (final kind in VehicleKind.values) {
      if (kind.name == name) return kind;
    }
    return null;
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }
}
