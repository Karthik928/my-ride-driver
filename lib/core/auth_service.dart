import 'package:flutter/material.dart';
import 'package:my_ride_driver/core/navigation_service.dart';
import 'package:my_ride_driver/models/auth_models.dart';
import 'package:my_ride_driver/screens/login_screen.dart';
import 'package:my_ride_driver/services/api_service.dart';
import 'package:my_ride_driver/services/driver_location_bridge.dart';
import 'package:my_ride_driver/services/fcm_service.dart';
import 'package:my_ride_driver/services/storage_service.dart';
import 'package:my_ride_driver/utils/driver_vehicle.dart';
import 'package:my_ride_driver/widgets/session_expired_dialog.dart';

enum LogoutReason { manual, sessionExpired }

/// Outcome of the pre-logout active-trip check.
enum _TripCheck {
  /// Confirmed no trip in progress — logout may proceed.
  none,

  /// Confirmed a trip is in progress — block.
  active,

  /// Could not be determined. Also blocks; see [AuthService._checkActiveTrip].
  unknown,
}

class AuthService {
  AuthService._();

  static bool _isLoggingOut = false;

  static bool get isLoggingOut => _isLoggingOut;

  static Future<String?> token() {
    return StorageService.getAuthToken();
  }

  /// The single logout entry point. Every path that ends a session must go
  /// through here — hand-rolled variants that only clear [StorageService] leave
  /// the native location service running under the old credential.
  static Future<void> logout({
    LogoutReason reason = LogoutReason.manual,
  }) async {
    if (_isLoggingOut) return;

    _isLoggingOut = true;
    try {
      // A driver with a trip in progress must not be able to sign themselves
      // out: the ride stays assigned to an account that is no longer tracking
      // or reachable. Only voluntary logout is gated — a forced logout has no
      // valid session left to keep the trip under, so it must always proceed.
      if (reason == LogoutReason.manual) {
        final check = await _checkActiveTrip();
        if (check != _TripCheck.none) {
          await _showLogoutBlocked(check);
          return;
        }
      }

      if (reason == LogoutReason.sessionExpired) {
        await _showSessionExpired();
      } else {
        await _performLogout();
      }
    } finally {
      _isLoggingOut = false;
    }
  }

  static Future<void> _showSessionExpired() async {
    final context = NavigationService.context;
    if (context == null) {
      // No UI to explain it to — log out silently rather than leaving a dead
      // session in place.
      await _performLogout();
      return;
    }

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => SessionExpiredDialog(
        onLogin: () async {
          Navigator.of(dialogContext).pop();
          await _performLogout();
        },
      ),
    );
  }

  static Future<void> _performLogout() async {
    // Order matters. The native location service keeps its own copy of the auth
    // token in native storage, entirely separate from StorageService. Tear it
    // down and *wait* for it before clearing app state and navigating —
    // otherwise it keeps tracking and pushing under the credential we are in
    // the middle of revoking, and its persisted "online" flag lets the boot
    // receiver resurrect it after a reboot for a driver who is signed out.
    try {
      await DriverLocationBridge.clearSession();
    } catch (error) {
      // Logged rather than swallowed: if this fails the native credential is
      // still on the device, which is the exact leak this call exists to close.
      // That includes MissingPluginException — on an Android-only build it
      // means the channel is not wired up, which is a real failure, not an
      // expected platform gap.
      debugPrint('[Auth] Native session teardown failed: $error');
    }

    try {
      await FCMService.instance.deleteToken();
    } catch (_) {}

    await StorageService.clearAll();

    // Static in-memory token. It survives StorageService.clearAll() and is what
    // most screens actually read (`token ?? ApiService.authToken`), so leaving
    // it set carries the previous driver's credential into the next session.
    ApiService.authToken = null;

    // Same reasoning: the session-cached vehicle class would otherwise put the
    // previous driver's bike or auto on the next driver's map.
    DriverVehicle.forget();

    // An unfinished registration is held in memory too — the next driver to
    // sign in on this device must start from an empty form.
    DriverRegistrationSession.clear();

    NavigationService.navigator?.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  /// Whether the driver currently has a trip in progress.
  ///
  /// Uses `GET /api/drivers/active-ride` — the same source of truth the splash
  /// screen and dashboard already rely on — rather than any local flag.
  ///
  /// Relies on the existing 20s timeout in `ApiResponseHandler.handle`; no
  /// second timeout is added here, which would only compound the wait on a bad
  /// connection.
  static Future<_TripCheck> _checkActiveTrip() async {
    final token = ApiService.authToken ?? await StorageService.getAuthToken();
    // No session at all, so there is nothing a trip could be attached to.
    if (token == null || token.isEmpty) return _TripCheck.none;

    try {
      final rides = await ApiService().getActiveRide(token);
      return rides.isEmpty ? _TripCheck.none : _TripCheck.active;
    } catch (error) {
      // Fails CLOSED. A failed check cannot rule out a trip in progress, and
      // connectivity trouble correlates with actually being on the road, which
      // is the exact case this gate exists for. Being told to retry is
      // recoverable; a trip outliving its driver is not.
      debugPrint('[Auth] Active-trip check failed, blocking logout: $error');
      return _TripCheck.unknown;
    }
  }

  // NOTE: placeholder copy — final wording is a product decision.
  static Future<void> _showLogoutBlocked(_TripCheck check) async {
    if (check == _TripCheck.none) return;

    // Deliberately distinct copy: "we know you are on a trip" and "we could not
    // find out" are different situations, and telling a driver to complete a
    // trip they are not on would be actively confusing.
    final confirmedActive = check == _TripCheck.active;
    final title = confirmedActive
        ? 'Trip in progress'
        : "Couldn't check trip status";
    final message = confirmedActive
        ? 'You have an active trip in progress. '
              'Please complete it before signing out.'
        : "Couldn't confirm your trip status. "
              'Check your connection and try again.';

    final context = NavigationService.context;
    if (context == null) {
      debugPrint('[Auth] Logout blocked ($title) — no UI context to show it');
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}
