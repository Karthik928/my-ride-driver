import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import 'api_service.dart';

/// Dart-side location push.
///
/// This is the fallback path, used only when the native service is unavailable
/// (the dashboard's 12s timer, which runs when the platform channel throws).
/// The native `DriverLocationService` owns pushes whenever it is running.
///
/// Because both layers can write to the same endpoint, their quality filters
/// must agree. Divergent thresholds are their own failure mode: the server's
/// track would silently change character depending on which layer happened to
/// be pushing, and a fix rejected by one layer could be accepted moments later
/// by the other.
class LocationService {
  // ── Filters — keep in sync with DriverLocationService.kt ──────────────────
  // MAX_ACCURACY_M and MAX_SPEED_MPS in
  // android/app/src/main/kotlin/com/karthik/myride/driver/native/DriverLocationService.kt
  // Change these together or the two layers start disagreeing about what a
  // valid fix is.

  /// Reject fixes less accurate than this (metres).
  static const double maxAccuracyM = 40.0;

  /// Reject fixes implying travel faster than this (~216 km/h).
  static const double maxSpeedMps = 60.0;

  /// Last *accepted* fix, used as the speed filter's anchor.
  static Position? _lastAccepted;

  /// Drops the speed-filter anchor.
  ///
  /// Call when a tracking session starts, so the first fix of a new session is
  /// not compared against wherever the driver was when the last one ended —
  /// that would imply an impossible speed and reject it, and because a rejected
  /// fix never becomes the new anchor, it would keep rejecting.
  static void resetFilterState() => _lastAccepted = null;

  static Future<bool> updateCurrentDriverLocation({
    required ApiService apiService,
    required String token,
  }) async {
    final position = await currentPosition();
    if (position == null) return false;

    await apiService.updateDriverLocation(
      token: token,
      lat: position.latitude,
      lng: position.longitude,
      // The fix's own timestamp. Sending now() instead would tell the server
      // this position is current when it may be seconds old, which is the same
      // gap the native writer was fixed for.
      recordedAt: position.timestamp,
    );
    return true;
  }

  /// Current position, or null when unavailable or rejected by the quality
  /// filters.
  ///
  /// Deliberately does **not** request permission: prompting belongs to
  /// `LocationPermissionService`, driven by a deliberate driver action. A push
  /// timer must never surface a system dialog on its own.
  static Future<Position?> currentPosition() async {
    if (!await Geolocator.isLocationServiceEnabled()) return null;

    final permission = await Geolocator.checkPermission();
    if (permission != LocationPermission.always &&
        permission != LocationPermission.whileInUse) {
      return null;
    }

    final Position position;
    try {
      position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );
    } catch (error) {
      debugPrint('[LocationService] Fix failed: $error');
      return null;
    }

    return _accept(position) ? position : null;
  }

  /// Mirrors the native filter chain: accuracy ceiling, mock rejection, then
  /// speed plausibility.
  static bool _accept(Position position) {
    if (position.accuracy > maxAccuracyM) {
      debugPrint('[LocationService] Rejected: accuracy=${position.accuracy}m');
      return false;
    }

    if (position.isMocked) {
      debugPrint('[LocationService] Rejected: mocked location');
      return false;
    }

    final previous = _lastAccepted;
    if (previous != null) {
      // Both sides are fix timestamps. Comparing a fix time against a
      // processing-time clock is what broke the native filter (H3); don't
      // reintroduce it here.
      final elapsedMs = position.timestamp
          .difference(previous.timestamp)
          .inMilliseconds;

      if (elapsedMs <= 0) {
        debugPrint('[LocationService] Rejected: stale fix');
        return false;
      }

      final speed = _distanceMeters(previous, position) / (elapsedMs / 1000.0);
      if (speed > maxSpeedMps) {
        debugPrint('[LocationService] Rejected: implied speed=${speed}m/s');
        return false;
      }
    }

    _lastAccepted = position;
    return true;
  }

  /// Haversine great-circle distance in metres.
  static double _distanceMeters(Position a, Position b) {
    const earthRadiusM = 6371000.0;
    final dLat = _toRad(b.latitude - a.latitude);
    final dLng = _toRad(b.longitude - a.longitude);
    final sinLat = math.sin(dLat / 2);
    final sinLng = math.sin(dLng / 2);
    final h =
        sinLat * sinLat +
        math.cos(_toRad(a.latitude)) *
            math.cos(_toRad(b.latitude)) *
            sinLng *
            sinLng;
    return 2 * earthRadiusM * math.asin(math.sqrt(h.clamp(0.0, 1.0)));
  }

  static double _toRad(double degrees) => degrees * math.pi / 180;
}
