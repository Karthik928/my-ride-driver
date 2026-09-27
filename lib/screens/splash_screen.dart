import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../constants/app_colors.dart';
import '../constants/app_routes.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import 'navigation_screen.dart';
import 'ride_details_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  static const Duration _splashDuration = Duration(seconds: 2);

  Timer? _navigationTimer;

  @override
  void initState() {
    super.initState();
    _navigationTimer = Timer(_splashDuration, _handleStartupNavigation);
  }

  @override
  void dispose() {
    _navigationTimer?.cancel();
    super.dispose();
  }

  Future<void> _handleStartupNavigation() async {
    if (!mounted) return;

    String? token;
    try {
      token = await StorageService.getAuthToken();
    } catch (error) {
      debugPrint('Startup storage read failed: $error');
      token = null;
    }

    if (token == null || token.isEmpty) {
      // First launch: let the driver pick a language before logging in.
      // Drivers with an existing session skip this so they are never
      // bounced back to login by an app update.
      var language = '';
      try {
        language = await StorageService.getLanguage();
      } catch (error) {
        debugPrint('Startup storage read failed: $error');
      }

      if (!mounted) return;
      Navigator.pushReplacementNamed(
        context,
        language.isEmpty ? AppRoutes.language : AppRoutes.login,
      );
      return;
    }

    ApiService.authToken = token;
    var driverStatus = '';
    var isProfileComplete = false;
    var isLoggedIn = false;

    try {
      isLoggedIn = await StorageService.getIsLoggedIn();
      driverStatus = (await StorageService.getDriverStatus()).toUpperCase();
      isProfileComplete = await StorageService.getIsProfileComplete();
    } catch (error) {
      debugPrint('Startup storage read failed: $error');
    }

    // Rule 1: a saved session goes straight back to the dashboard (via an
    // active-ride check). An invalid token is caught by the API layer, which
    // logs the driver out and routes back to login.
    if (isLoggedIn) {
      if (!mounted) return;
      final redirected = await _checkAndNavigateToActiveRide(token);
      if (redirected) return;

      if (!mounted) return;
      Navigator.pushReplacementNamed(
        context,
        AppRoutes.dashboard,
        arguments: {'token': token},
      );
      return;
    }

    // Rule 2: onboarding submitted but not approved yet -> verification
    // pending, so the driver can watch for the decision.
    if ((isProfileComplete || driverStatus.isNotEmpty) &&
        driverStatus != 'APPROVED') {
      if (!mounted) return;
      Navigator.pushReplacementNamed(
        context,
        AppRoutes.verificationPending,
        arguments: {'token': token},
      );
      return;
    }

    // Rule 3: anything else (incomplete onboarding, or approved but no active
    // session) -> login. Onboarding only ever continues forward from within a
    // live session, never from splash.
    if (!mounted) return;
    Navigator.pushReplacementNamed(context, AppRoutes.login);
  }

  /// Checks if there's an active ride and navigates to the correct screen
  /// based on the ride's status. Returns true if navigation happened.
  Future<bool> _checkAndNavigateToActiveRide(String token) async {
    try {
      final apiService = ApiService();
      final activeRides = await apiService.getActiveRide(token);
      if (activeRides.isEmpty || !mounted) return false;

      final ride = activeRides.first;
      final status = ride['status']?.toString().toUpperCase() ?? '';

      Widget targetScreen;
      switch (status) {
        case 'ACCEPTED':
          targetScreen = RideDetailsScreen(ride: ride);
          break;
        case 'ARRIVED':
          // Same screen as ACCEPTED, resumed at the OTP step.
          targetScreen = RideDetailsScreen(
            ride: ride,
            initialPhase: RidePhase.atPickup,
          );
          break;
        case 'IN_PROGRESS':
        case 'STARTED':
          targetScreen = NavigationScreen(ride: ride);
          break;
        default:
          return false;
      }

      if (!mounted) return false;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => targetScreen),
      );
      return true;
    } catch (e) {
      debugPrint('Active ride check failed: $e');
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: AppColors.white,
        // No SafeArea: the splash is full-bleed white and the design
        // positions everything as a fraction of the full screen height.
        body: LayoutBuilder(
          builder: (context, constraints) {
            final viewPadding = MediaQuery.paddingOf(context);
            final width = constraints.maxWidth;
            // Use safe-area height so percentage offsets are computed
            // against the visible content area, not the raw screen
            // (which includes the notch/status bar and home indicator).
            final height =
                constraints.maxHeight - viewPadding.top - viewPadding.bottom;

            // Logo occupies ~half the screen width, its top edge ~13.5%
            // down — matching the design.
            final logoWidth = (width * .52).clamp(120.0, 260.0);
            // Height comes from the asset's own 220x250 ratio, so the
            // layout is settled on the first frame instead of shifting
            // once the image finishes decoding.
            final logoHeight = logoWidth * 250 / 220;
            final barWidth = (width * .63).clamp(160.0, 320.0);

            return Padding(
              padding: EdgeInsets.only(
                left: 24,
                right: 24,
                top: viewPadding.top,
                bottom: viewPadding.bottom,
              ),
              child: Center(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(height: height * .135),

                    Image.asset(
                      'assets/icons/car_big.png',
                      width: logoWidth,
                      height: logoHeight,
                      fit: BoxFit.contain,
                    ),

                    const Spacer(),

                    const Text(
                      'Your ride, our priority.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.dark,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        height: 1.35,
                      ),
                    ),
                    const Text(
                      'Always on time.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.primary,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        height: 1.35,
                      ),
                    ),

                    const SizedBox(height: 20),

                    _SplashProgressBar(
                      duration: _splashDuration,
                      width: barWidth,
                    ),

                    SizedBox(height: height * .173),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Thin gold loader that fills while the startup checks run.
class _SplashProgressBar extends StatelessWidget {
  const _SplashProgressBar({required this.duration, required this.width});

  final Duration duration;
  final double width;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.08, end: 1),
      duration: duration,
      curve: Curves.easeInOut,
      builder: (context, value, _) {
        return Container(
          width: width,
          height: 6,
          decoration: BoxDecoration(
            color: AppColors.line,
            borderRadius: BorderRadius.circular(3),
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: value.clamp(0.0, 1.0),
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
