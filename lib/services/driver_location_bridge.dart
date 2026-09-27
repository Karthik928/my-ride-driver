import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Events emitted by the native DriverLocationService.
class DriverLocationEvent {
  final String type;
  final Map<String, dynamic> data;
  const DriverLocationEvent(this.type, this.data);

  String? get rideId => data['rideId']?.toString();

  /// The ride payload from `available-ride`, exactly as the backend sent it.
  ///
  /// Carried across the channel as a JSON string so the native side never has
  /// to model a ride — the app keeps rendering from the same map shape the Dart
  /// poll produces, and a field added on the server needs no native change.
  Map<String, dynamic>? get ride {
    final raw = data['ride'];
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (e) {
      debugPrint('[Bridge] Could not decode ride payload: $e');
      return null;
    }
  }
}

/// What actually happened to a call that needs the native service.
///
/// The native handlers used to answer every one of these with a bare success,
/// even when nothing was bound and the call did nothing — so a token refresh
/// could report success while the service kept using the old credential.
/// Mirrors the OUTCOME_* constants in MainActivity.kt.
enum NativeCallOutcome {
  /// Reached the running service and took effect immediately.
  applied,

  /// Nothing was bound. The value was written to the store the service
  /// restores from, so it applies when the service next starts — but a
  /// service that is running right now has not seen it.
  persisted,

  /// Nothing was bound and there was no backstop. The call did not happen.
  unavailable;

  static NativeCallOutcome _parse(Object? raw) {
    switch (raw?.toString()) {
      case 'applied':
        return NativeCallOutcome.applied;
      case 'persisted':
        return NativeCallOutcome.persisted;
      case 'unavailable':
        return NativeCallOutcome.unavailable;
      default:
        // An older native build, or a platform with no implementation at all
        // (iOS has no service). Treated as "did not happen" rather than
        // assumed good — assuming good is the bug this enum exists to close.
        return NativeCallOutcome.unavailable;
    }
  }

  /// Whether the call reached a live service.
  bool get didApply => this == NativeCallOutcome.applied;
}

/// Flutter bridge to DriverLocationService.
///
/// Usage:
///   final bridge = DriverLocationBridge();
///   await bridge.startTracking(token: token, baseUrl: baseUrl);
///   bridge.events.listen((e) { ... });
///   await bridge.stopTracking();
///
/// The bridge sets _nativeLocationServiceActive = true on the dashboard
/// before starting, so the Dart-side 12s timer is suppressed.
class DriverLocationBridge {
  static const _method = MethodChannel('com.karthik.myride.driver/location_service');
  static const _event = EventChannel('com.karthik.myride.driver/location_events');

  Stream<DriverLocationEvent>? _eventStream;

  /// Start native location tracking.
  /// Call this BEFORE setting _nativeLocationServiceActive = true on the dashboard,
  /// so the Dart timer is suppressed before any location push can race.
  Future<void> startTracking({
    required String token,
    required String baseUrl,
    required String locationEndpoint,
    required String offerEndpoint,
    required String acceptEndpoint,
    required String rejectEndpoint,
  }) async {
    await _method.invokeMethod('startTracking', {
      'token': token,
      'baseUrl': baseUrl,
      'locationEndpoint': locationEndpoint,
      'offerEndpoint': offerEndpoint,
      'acceptEndpoint': acceptEndpoint,
      'rejectEndpoint': rejectEndpoint,
    });
  }

  /// Stop native location tracking.
  Future<void> stopTracking() async {
    await _method.invokeMethod('stopTracking');
  }

  /// Tear down the native session completely: stop tracking, cancel the
  /// restart watchdog, and wipe the native credential store.
  ///
  /// Static because logout has no dashboard instance to work through, and
  /// because it must work even when nothing is bound to the service.
  ///
  /// The timeout is a deliberate backstop: logout blocks on this, and a hung
  /// platform channel must not be able to trap the driver in a signed-in UI.
  /// A timeout still leaves the credential behind, so it is logged by callers.
  static Future<void> clearSession({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    await _method.invokeMethod('clearSession').timeout(timeout);
  }

  /// Update auth token at runtime (e.g. after token refresh).
  ///
  /// A [NativeCallOutcome.persisted] result means the new token is stored but
  /// a currently-running service is still pushing under the old one — worth
  /// acting on, because that service will 401 and tear itself down.
  Future<NativeCallOutcome> setToken(String token) async {
    final raw = await _method.invokeMethod<Object?>('setToken', {
      'token': token,
    });
    return NativeCallOutcome._parse(raw);
  }

  /// Update base URL at runtime.
  Future<NativeCallOutcome> setBaseUrl(String url) async {
    final raw = await _method.invokeMethod<Object?>('setBaseUrl', {'url': url});
    return NativeCallOutcome._parse(raw);
  }

  /// Query whether the native service is currently tracking.
  ///
  /// Falls back to the persisted session flag when nothing is bound, so this
  /// no longer reports `false` for a service that is running.
  Future<bool> isTracking() async {
    return await _method.invokeMethod<bool>('isTracking') ?? false;
  }

  // ─── Ride offers ───────────────────────────────────────────────────────────

  /// Suspend or resume native ride offers.
  ///
  /// Set while the driver has a trip. The native poller keeps running so that
  /// finishing a trip resumes offers without restarting the session; it just
  /// stops raising them.
  Future<NativeCallOutcome> setOnTrip(bool onTrip) async {
    final raw = await _method.invokeMethod<Object?>('setOnTrip', {
      'onTrip': onTrip,
    });
    return NativeCallOutcome._parse(raw);
  }

  Future<bool> isOnTrip() async {
    return await _method.invokeMethod<bool>('isOnTrip') ?? false;
  }

  /// Accept through the native service so the in-app and notification paths
  /// resolve the same offer state. Result arrives as a `ride_action_result`
  /// event rather than as a return value.
  Future<NativeCallOutcome> acceptRide(String rideId) async {
    final raw = await _method.invokeMethod<Object?>('acceptRide', {
      'rideId': rideId,
    });
    return NativeCallOutcome._parse(raw);
  }

  Future<NativeCallOutcome> rejectRide(String rideId) async {
    final raw = await _method.invokeMethod<Object?>('rejectRide', {
      'rideId': rideId,
    });
    return NativeCallOutcome._parse(raw);
  }

  /// Tell the native poller an offer is resolved, without it calling the API.
  ///
  /// Used after the in-app dialog has already accepted or rejected through
  /// ApiService: the notification and the poller must follow, but a second
  /// accept/reject request for the same ride must not be sent.
  Future<NativeCallOutcome> dismissOffer(String rideId) async {
    final raw = await _method.invokeMethod<Object?>('dismissRideOffer', {
      'rideId': rideId,
    });
    return NativeCallOutcome._parse(raw);
  }

  /// Drains the ride notification the driver tapped to get here, if any.
  ///
  /// Returns `{action: 'accept'|'open', rideId: String, result: {...}?}`. A
  /// missing `result` means the native call is still in flight and its outcome
  /// will arrive on [events] as `ride_action_result`.
  ///
  /// Consuming is destructive by design: delivering the same tap twice would
  /// re-navigate to a trip the driver has already moved past.
  Future<Map<String, dynamic>?> consumeRideNotificationAction() async {
    final raw = await _method.invokeMethod<Map<dynamic, dynamic>>(
      'consumeRideNotificationAction',
    );
    if (raw == null) return null;
    final action = Map<String, dynamic>.from(raw);
    final result = action['result'];
    if (result is Map) {
      action['result'] = Map<String, dynamic>.from(result);
    }
    return action;
  }

  /// Stream of events from the native service.
  ///
  /// Event types:
  ///  - 'location', 'push_status', 'status', 'error'
  ///  - 'auth_revoked', 'session_aborted'
  ///  - 'ride_offer'         — a trip is being offered; carries the ride payload
  ///  - 'ride_offer_cleared' — offer gone: expired / taken / accepted / declined
  ///  - 'ride_action_result' — outcome of an accept or decline
  Stream<DriverLocationEvent> get events {
    _eventStream ??= _event
        .receiveBroadcastStream()
        .map((dynamic raw) {
          final map = Map<String, dynamic>.from(raw as Map);
          return DriverLocationEvent(map['type']?.toString() ?? 'unknown', map);
        })
        .handleError((Object e) {
          // Log but don't crash the stream on channel errors
        });
    return _eventStream!;
  }

  void dispose() {
    _eventStream = null;
  }
}
