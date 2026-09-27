import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Simple key-value storage helpers for auth and profile state.
///
/// The auth token is the one value here that does not live in
/// [SharedPreferences]. That file is plaintext XML inside the app sandbox —
/// readable on a rooted device, and swept up by Android Auto Backup into the
/// driver's Google Drive. A long-lived bearer credential belongs in the
/// keystore instead; see [_secureStorage] and [migrateLegacyAuthToken].
class StorageService {
  /// Keystore-backed store, used for the auth token only.
  ///
  /// `encryptedSharedPreferences` puts the value in AndroidX
  /// EncryptedSharedPreferences (AES-256-GCM under a keystore master key);
  /// it needs API 23+ and this app's minSdk is 24.
  ///
  /// `resetOnError` covers the case where the keystore entry can no longer be
  /// decrypted — OEM keystore corruption, or a device migration. Without it
  /// the plugin throws on every read and the driver is stuck in an app that
  /// cannot start; with it the unreadable value is dropped and they simply log
  /// in again.
  static const _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      encryptedSharedPreferences: true,
      resetOnError: true,
    ),
  );

  static const _keySecureAuthToken = 'auth_token';

  /// Where the token used to live, in plaintext. Read once by
  /// [migrateLegacyAuthToken] and then removed; never written again.
  static const _keyLegacyAuthToken = 'auth_token';
  static const _keyIsLoggedIn = 'is_logged_in';
  static const _keyIsProfileComplete = 'is_profile_complete';
  static const _keyUser = 'user_json';
  static const _keyDriverStatus = 'driver_status';
  static const _keyLanguage = 'app_language';
  static const _keyLocationDisclosure = 'location_disclosure_accepted';
  static const _keyBatteryPrompt = 'battery_prompt_dismissed';
  static const _keyAutostartGuidance = 'autostart_guidance_shown';
  static const _keyVehicleKind = 'vehicle_kind';
  static const _keyPickupProgress = 'trip_pickup_progress';

  static Future<SharedPreferences?> _getPrefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (error) {
      debugPrint('SharedPreferences unavailable: $error');
      return null;
    }
  }

  static Future<void> saveAuthToken(String token) async {
    try {
      await _secureStorage.write(key: _keySecureAuthToken, value: token);
    } catch (error) {
      // Same degrade-don't-crash contract as [_getPrefs]: a keystore that
      // cannot be written is not a reason to fail the sign-in that is in
      // progress. The session still works from ApiService.authToken in memory;
      // it just will not survive a restart.
      debugPrint('Secure storage write failed: $error');
    }
  }

  static Future<String?> getAuthToken() async {
    try {
      final token = await _secureStorage.read(key: _keySecureAuthToken);
      if (token != null && token.isNotEmpty) return token;
    } catch (error) {
      debugPrint('Secure storage read failed: $error');
    }

    // Nothing in the keystore. Either this driver has never signed in since
    // the upgrade, or startup migration has not run yet on this launch — so
    // try the legacy location rather than reporting them signed out.
    return migrateLegacyAuthToken();
  }

  /// Moves a pre-upgrade token out of [SharedPreferences] and into the
  /// keystore, returning it so the caller can carry on with the session.
  ///
  /// Idempotent and safe to call on every launch: once the legacy key is gone
  /// it is a single cheap read that returns null. Call it from `main()` so the
  /// move happens once at startup; [getAuthToken] also calls it as a backstop
  /// for the case where that startup call failed.
  ///
  /// The ordering matters and is the whole point of this method: the legacy
  /// key is removed **only after** the keystore write has succeeded. If the
  /// write throws, the plaintext token is deliberately left where it is — an
  /// un-migrated token is a security finding, but a driver silently signed out
  /// mid-shift is an outage.
  static Future<String?> migrateLegacyAuthToken() async {
    final prefs = await _getPrefs();
    if (prefs == null) return null;

    final legacy = prefs.getString(_keyLegacyAuthToken);
    if (legacy == null || legacy.isEmpty) return null;

    try {
      await _secureStorage.write(key: _keySecureAuthToken, value: legacy);
    } catch (error) {
      debugPrint('Auth token migration failed, leaving legacy value: $error');
      return legacy;
    }

    await prefs.remove(_keyLegacyAuthToken);
    debugPrint('Auth token migrated to secure storage');
    return legacy;
  }

  static Future<void> saveIsLoggedIn(bool isLoggedIn) async {
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.setBool(_keyIsLoggedIn, isLoggedIn);
  }

  static Future<bool> getIsLoggedIn() async {
    final prefs = await _getPrefs();
    if (prefs == null) return false;
    return prefs.getBool(_keyIsLoggedIn) ?? false;
  }

  static Future<void> saveDriverStatus(String status) async {
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.setString(_keyDriverStatus, status);
  }

  static Future<String> getDriverStatus() async {
    final prefs = await _getPrefs();
    if (prefs == null) return '';
    return prefs.getString(_keyDriverStatus) ?? '';
  }

  static Future<void> removeDriverStatus() async {
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.remove(_keyDriverStatus);
  }

  /// Preferred app language code: 'en', 'te' or 'hi'.
  /// Deliberately left out of [clearAll] so it survives logout.
  static Future<void> saveLanguage(String code) async {
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.setString(_keyLanguage, code);
  }

  static Future<String> getLanguage() async {
    final prefs = await _getPrefs();
    if (prefs == null) return '';
    return prefs.getString(_keyLanguage) ?? '';
  }

  // ── Device-level permission flags ─────────────────────────────────────────
  // Deliberately outside [clearAll]: these describe this *device*, not this
  // session. Re-showing the disclosure or the autostart guidance to the same
  // person after they log out and back in is noise, and the OS grants they
  // describe survive logout anyway.

  /// Whether the Play-required prominent disclosure has been accepted.
  static Future<bool> getLocationDisclosureAccepted() async {
    final prefs = await _getPrefs();
    return prefs?.getBool(_keyLocationDisclosure) ?? false;
  }

  static Future<void> saveLocationDisclosureAccepted(bool accepted) async {
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.setBool(_keyLocationDisclosure, accepted);
  }

  /// Set once the driver has declined the battery-optimisation prompt, so it
  /// isn't re-shown on every go-online.
  static Future<bool> getBatteryPromptDismissed() async {
    final prefs = await _getPrefs();
    return prefs?.getBool(_keyBatteryPrompt) ?? false;
  }

  static Future<void> saveBatteryPromptDismissed(bool dismissed) async {
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.setBool(_keyBatteryPrompt, dismissed);
  }

  static Future<bool> getAutostartGuidanceShown() async {
    final prefs = await _getPrefs();
    return prefs?.getBool(_keyAutostartGuidance) ?? false;
  }

  static Future<void> saveAutostartGuidanceShown(bool shown) async {
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.setBool(_keyAutostartGuidance, shown);
  }

  /// The driver's vehicle class, cached so the map marker can be drawn with
  /// the right artwork before the profile request comes back.
  static Future<void> saveVehicleKind(String kind) async {
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.setString(_keyVehicleKind, kind);
  }

  static Future<String?> getVehicleKind() async {
    final prefs = await _getPrefs();
    return prefs?.getString(_keyVehicleKind);
  }

  // ── Multi-pickup trip progress ────────────────────────────────────────────
  // The backend has no per-stop status: it knows a trip started at pickup 1,
  // and nothing about the pickups after it. How many of those the driver has
  // collected is recorded here instead, so a restart mid-trip resumes at the
  // right stop rather than sending them back to one already collected.
  //
  // One entry, keyed by ride id: a driver has one trip at a time, and a new
  // trip simply replaces the last one's entry.

  /// Records that the driver has collected [count] pickups on [rideId].
  static Future<void> savePickupsCollected(String rideId, int count) async {
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.setString(
      _keyPickupProgress,
      jsonEncode({'rideId': rideId, 'collected': count}),
    );
  }

  /// Pickups collected on [rideId], or null when nothing is recorded for it.
  static Future<int?> getPickupsCollected(String rideId) async {
    final prefs = await _getPrefs();
    final raw = prefs?.getString(_keyPickupProgress);
    if (raw == null || raw.isEmpty) return null;
    try {
      final stored = jsonDecode(raw);
      if (stored is! Map || stored['rideId'] != rideId) return null;
      final collected = stored['collected'];
      return collected is int ? collected : null;
    } catch (_) {
      return null;
    }
  }

  /// Forgets trip progress once the trip is over — completed, cancelled, or
  /// no longer on the server.
  static Future<void> clearPickupProgress() async {
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.remove(_keyPickupProgress);
  }

  static Future<void> saveIsProfileComplete(bool isComplete) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyIsProfileComplete, isComplete);
  }

  static Future<bool> getIsProfileComplete() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyIsProfileComplete) ?? false;
  }

  static Future<void> saveUser(Map<String, dynamic> user) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyUser, jsonEncode(user));
  }

  static Future<Map<String, dynamic>?> getUser() async {
    final prefs = await SharedPreferences.getInstance();
    final json = prefs.getString(_keyUser);
    if (json == null || json.isEmpty) return null;
    try {
      final map = jsonDecode(json) as Map<String, dynamic>;
      return map;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearAll() async {
    // The token now lives in the keystore, so logout has to reach there too —
    // clearing SharedPreferences alone would leave the credential behind.
    // Guarded because logout awaits this call before it navigates: a keystore
    // that refuses to delete must not strand the driver in a signed-in UI.
    try {
      await _secureStorage.delete(key: _keySecureAuthToken);
    } catch (error) {
      debugPrint('Secure storage delete failed: $error');
    }

    final prefs = await SharedPreferences.getInstance();
    // Still removed: a driver who upgraded but never re-launched before
    // logging out can have a token in the old location.
    await prefs.remove(_keyLegacyAuthToken);
    await prefs.remove(_keyIsLoggedIn);
    await prefs.remove(_keyIsProfileComplete);
    await prefs.remove(_keyUser);
    await prefs.remove(_keyDriverStatus);
    await prefs.remove(_keyVehicleKind);
    await prefs.remove(_keyPickupProgress);
  }
}
