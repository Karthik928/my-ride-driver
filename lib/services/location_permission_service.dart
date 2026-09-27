import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import '../constants/app_colors.dart';
import 'storage_service.dart';

/// Whether the app can actually track right now.
///
/// Deliberately reports state only — nothing here prompts. Auto-resume paths
/// need to know the answer without ever surfacing a system dialog the driver
/// did not ask for.
enum LocationReadiness { ready, serviceDisabled, denied, deniedForever }

/// Location, background-location, battery-exemption and OEM-autostart flow.
///
/// Split out of the dashboard because the Play-compliant ordering matters and is
/// easy to get subtly wrong: prominent disclosure must precede the system
/// prompt, and background location must be requested *after* foreground is
/// already granted, never alongside it.
class LocationPermissionService {
  LocationPermissionService._();

  /// Current tracking readiness. Never prompts, never has side effects.
  static Future<LocationReadiness> readiness() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      return LocationReadiness.serviceDisabled;
    }

    switch (await Geolocator.checkPermission()) {
      case LocationPermission.always:
      case LocationPermission.whileInUse:
        return LocationReadiness.ready;
      case LocationPermission.deniedForever:
        return LocationReadiness.deniedForever;
      case LocationPermission.denied:
      case LocationPermission.unableToDetermine:
        return LocationReadiness.denied;
    }
  }

  /// Whether "Allow all the time" is currently granted. Needed for the restart
  /// paths (boot receiver, watchdog), which start the service from the
  /// background where Android denies location without it.
  static Future<bool> hasBackgroundLocation() =>
      Permission.locationAlways.isGranted;

  /// Full go-online flow, only ever called in response to a driver action.
  ///
  /// Returns true when foreground location is usable. Background location,
  /// battery exemption and OEM guidance are attempted but **do not gate the
  /// result** — declining them degrades background reliability rather than
  /// making tracking impossible, and blocking on them would lock a driver out
  /// of working at all.
  static Future<bool> requestForGoingOnline(BuildContext context) async {
    var state = await readiness();

    if (state == LocationReadiness.serviceDisabled) {
      if (context.mounted) {
        await _alert(
          context,
          title: 'Turn on location',
          message:
              'Location services are switched off on this device. '
              'Turn on GPS to go online and receive ride requests.',
        );
      }
      return false;
    }

    if (state == LocationReadiness.denied) {
      // Play policy: prominent disclosure must come BEFORE the system prompt.
      if (!context.mounted) return false;
      if (!await _ensureDisclosureAccepted(context)) return false;

      await Geolocator.requestPermission();
      state = await readiness();
    }

    if (state == LocationReadiness.deniedForever) {
      if (context.mounted) {
        await _openSettingsAndRecheck(
          context,
          title: 'Location permission needed',
          message:
              'Location permission is blocked for this app. Open Settings and '
              'allow location access, then come back to go online.',
        );
      }
      state = await readiness();
    }

    if (state != LocationReadiness.ready) return false;

    // Foreground is usable from here on. Everything below is best-effort.
    if (context.mounted) await _ensureBackgroundLocation(context);
    if (context.mounted) await _ensureBatteryExemption(context);
    if (context.mounted) await _showAutostartGuidanceOnce(context);

    return true;
  }

  // ── Prominent disclosure ──────────────────────────────────────────────────

  static Future<bool> _ensureDisclosureAccepted(BuildContext context) async {
    if (await StorageService.getLocationDisclosureAccepted()) return true;
    if (!context.mounted) return false;

    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Location use while you drive'),
        content: const SingleChildScrollView(
          child: Text(
            'MyRide Driver collects your location to match you with nearby '
            'ride requests, show your position to riders during a trip, and '
            'record trip routes for fares and support.\n\n'
            'This includes collecting location in the background — while the '
            'app is minimised or closed — whenever you are on duty. Location '
            'is not collected while you are offline.',
            style: TextStyle(fontSize: 13.5, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Not now'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );

    if (accepted == true) {
      await StorageService.saveLocationDisclosureAccepted(true);
      return true;
    }
    return false;
  }

  // ── Background location ───────────────────────────────────────────────────

  /// Requests "Allow all the time".
  ///
  /// On Android 11+ (API 30) the system permission dialog does **not** offer
  /// this option — it can only be granted from the app's location settings
  /// page. So: attempt the runtime request (which does show a dialog on API
  /// 29), and fall back to an explainer plus a Settings redirect on anything
  /// that does not come back granted. That path is correct on every version, so
  /// this does not depend on how permission_handler happens to behave.
  static Future<void> _ensureBackgroundLocation(BuildContext context) async {
    if (await Permission.locationAlways.isGranted) return;

    final result = await Permission.locationAlways.request();
    if (result.isGranted) return;

    if (!context.mounted) return;
    await _openSettingsAndRecheck(
      context,
      title: 'Keep tracking when the app is closed',
      message:
          'To keep receiving rides when your screen is off or the app is '
          'closed, set location access to "Allow all the time".\n\n'
          'Open Settings → Permissions → Location → Allow all the time.',
    );

    if (!await Permission.locationAlways.isGranted && context.mounted) {
      // Not fatal: foreground tracking still works. But the restart paths
      // (reboot, watchdog) will not get location, so say so plainly rather
      // than letting the driver discover it after a silent gap.
      await _alert(
        context,
        title: 'Limited background tracking',
        message:
            'Without "Allow all the time", tracking may stop if your phone '
            'restarts or the system closes the app. You can still go online, '
            'but keep the app open when you can.',
      );
    }
  }

  // ── Battery optimisation ──────────────────────────────────────────────────

  /// Asks for the battery-optimisation exemption, then **re-reads the real
  /// status** rather than assuming the prompt succeeded because it was shown.
  static Future<void> _ensureBatteryExemption(BuildContext context) async {
    if (await Permission.ignoreBatteryOptimizations.isGranted) return;
    if (await StorageService.getBatteryPromptDismissed()) return;

    if (!context.mounted) return;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Stop the system pausing you'),
        content: const Text(
          'Battery optimisation can shut down location tracking while you are '
          'on duty, which stops new ride requests reaching you.\n\n'
          'Allow this app to run unrestricted to avoid that.',
          style: TextStyle(fontSize: 13.5, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Skip'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Allow'),
          ),
        ],
      ),
    );

    if (proceed != true) {
      // Don't nag on every go-online.
      await StorageService.saveBatteryPromptDismissed(true);
      return;
    }

    await Permission.ignoreBatteryOptimizations.request();

    // The request resolves to a real status; trust that, not the fact that a
    // dialog was displayed.
    if (!await Permission.ignoreBatteryOptimizations.isGranted) {
      await StorageService.saveBatteryPromptDismissed(true);
      debugPrint('[Permissions] Battery optimisation exemption not granted');
    }
  }

  // ── OEM autostart ─────────────────────────────────────────────────────────

  /// Shown once, after the background-location step.
  ///
  /// Placed there because it is the same subject — staying alive in the
  /// background — so the driver deals with it in one sitting instead of being
  /// interrupted again later. There is no standard API for these screens and
  /// the vendor-specific intents are undocumented and crash-prone, so this
  /// gives instructions and opens the standard app-settings page rather than
  /// guessing at an OEM activity.
  static Future<void> _showAutostartGuidanceOnce(BuildContext context) async {
    if (await StorageService.getAutostartGuidanceShown()) return;
    if (!context.mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('One last step on some phones'),
        content: const SingleChildScrollView(
          child: Text(
            'Xiaomi, Oppo, Vivo, Realme and OnePlus phones close background '
            'apps aggressively. If rides stop reaching you after a while, '
            'enable "Autostart" (or "Auto launch") for MyRide Driver and set '
            'background activity to "No restrictions" in your phone settings.',
            style: TextStyle(fontSize: 13.5, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Got it'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              openAppSettings();
            },
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );

    await StorageService.saveAutostartGuidanceShown(true);
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  static Future<void> _alert(
    BuildContext context, {
    required String title,
    required String message,
  }) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(title),
        content: Text(
          message,
          style: const TextStyle(fontSize: 13.5, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  /// Explains, opens Settings, then waits for the driver to actually come back
  /// before the caller re-reads status. `openAppSettings()` resolves as soon as
  /// the page is launched, so re-checking immediately after it would always
  /// read the pre-change value.
  static Future<void> _openSettingsAndRecheck(
    BuildContext context, {
    required String title,
    required String message,
  }) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(title),
        content: Text(
          message,
          style: const TextStyle(fontSize: 13.5, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Not now'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );

    if (go != true) return;

    final resumed = _ResumeWaiter();
    try {
      await openAppSettings();
      // Bounded: if the driver never returns, don't leave a future hanging.
      await resumed.future.timeout(
        const Duration(minutes: 3),
        onTimeout: () {},
      );
    } finally {
      resumed.dispose();
    }
  }
}

/// Completes when the app next returns to the foreground.
class _ResumeWaiter with WidgetsBindingObserver {
  _ResumeWaiter() {
    WidgetsBinding.instance.addObserver(this);
  }

  final Completer<void> _completer = Completer<void>();

  Future<void> get future => _completer.future;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_completer.isCompleted) {
      _completer.complete();
    }
  }

  void dispose() => WidgetsBinding.instance.removeObserver(this);
}
