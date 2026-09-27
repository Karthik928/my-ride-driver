import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:my_ride_driver/core/navigation_service.dart';
import 'package:my_ride_driver/core/route_history_observer.dart';
import 'package:my_ride_driver/firebase_options.dart';
import 'package:my_ride_driver/services/fcm_service.dart';
import 'package:my_ride_driver/services/storage_service.dart';

import 'constants/app_colors.dart';
import 'constants/app_routes.dart';
import 'screens/bottom_nav_screen.dart';
import 'screens/faqs_screen.dart';
import 'screens/language_screen.dart';
import 'screens/login_screen.dart';
import 'screens/otp_screen.dart';
import 'screens/profile_basic_screen.dart';
import 'screens/review_submit_screen.dart';
import 'screens/self_verification_screen.dart';
import 'screens/splash_screen.dart';
import 'screens/support_tickets_screen.dart';
import 'screens/upload_documents_screen.dart';
import 'screens/vehicle_details_screen.dart';
import 'screens/verification_pending_screen.dart';

/// ─── Background FCM Handler ─────────────────────────────────────────────────
/// Must be a top-level function — NOT inside any class
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  debugPrint('[FCM] Background message: ${message.notification?.title}');
}

/// ─── App Entry Point ────────────────────────────────────────────────────────
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 0. Move a pre-upgrade auth token out of plaintext SharedPreferences and
  // into the keystore. Runs before anything can read the token, so a driver
  // who was already signed in stays signed in. Idempotent and a no-op once
  // there is nothing left to migrate. Guarded so a storage fault can never
  // stop the app from starting — the driver would simply sign in again.
  try {
    await StorageService.migrateLegacyAuthToken();
  } catch (error) {
    debugPrint('[Startup] Auth token migration failed: $error');
  }

  // 1-3. Firebase, the background handler, and FCM.
  //
  // All of it is guarded. On a device with no Play Services, a stale Play
  // Services, or a bad google-services config, Firebase.initializeApp throws —
  // and an exception here used to escape main() before runApp() was ever
  // reached, so the driver got a blank screen with no error and no retry.
  // Push is a feature; starting is not. A failure costs notifications and
  // leaves everything else working, which is worth far more than refusing to
  // launch. Deliberately silent to the driver: there is nothing for them to
  // act on, and a dialog at launch would only look like a broken app.
  var firebaseReady = false;
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );

    // Must be registered before runApp, and only once Firebase is up.
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    firebaseReady = true;
  } catch (error, stackTrace) {
    debugPrint(
      '[Startup] Firebase unavailable, push disabled: $error\n$stackTrace',
    );
  }

  // Skipped rather than attempted-and-failed when Firebase is down: without a
  // default app this can only throw, and that second failure would bury the
  // one that actually explains it.
  if (firebaseReady) {
    try {
      await FCMService.instance.initialize();
    } catch (error, stackTrace) {
      debugPrint(
        '[Startup] FCM init failed, push disabled: $error\n$stackTrace',
      );
    }
  }

  // 4. Lock to portrait
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  // 5. Status bar styling
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
    ),
  );
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  runApp(const RiderDriverApp());
}

class RiderDriverApp extends StatelessWidget {
  const RiderDriverApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: NavigationService.navigatorKey,
      // Lets a screen ask whether an earlier route is still behind it. Review
      // & Submit's Edit buttons need that before calling popUntil, which
      // would otherwise pop the entire stack hunting for a route that is not
      // there.
      navigatorObservers: [RouteHistoryObserver.instance],
      debugShowCheckedModeBanner: false,
      title: 'MyRide Driver',
      builder: (context, child) {
        return MediaQuery.withClampedTextScaling(
          minScaleFactor: 1,
          maxScaleFactor: 1.15,
          child: child ?? const SizedBox.shrink(),
        );
      },
      theme: ThemeData(
        fontFamily: 'Poppins',
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.primary,
          primary: AppColors.primary,
          surface: Colors.white,
        ),
        scaffoldBackgroundColor: AppColors.surfaceAlt,
        textTheme: const TextTheme(
          headlineSmall: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: AppColors.dark,
          ),
          titleLarge: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: AppColors.dark,
          ),
          bodyMedium: TextStyle(
            fontSize: 13,
            color: AppColors.muted,
            fontWeight: FontWeight.w500,
          ),
        ),
        appBarTheme: const AppBarTheme(
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: true,
          backgroundColor: AppColors.surfaceAlt,
          foregroundColor: AppColors.dark,
          titleTextStyle: TextStyle(
            fontFamily: 'Poppins',
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: AppColors.dark,
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: AppColors.onPrimary,
            elevation: 0,
            textStyle: const TextStyle(
              fontFamily: 'Poppins',
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.primary,
            textStyle: const TextStyle(
              fontFamily: 'Poppins',
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
            side: const BorderSide(color: AppColors.line),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 13,
          ),
          hintStyle: const TextStyle(color: AppColors.muted, fontSize: 13),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppColors.line),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppColors.line),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppColors.primary, width: 1.4),
          ),
        ),
        bottomNavigationBarTheme: const BottomNavigationBarThemeData(
          backgroundColor: Colors.white,
          elevation: 0,
          selectedItemColor: AppColors.primary,
          unselectedItemColor: AppColors.muted,
          selectedLabelStyle: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
          unselectedLabelStyle: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w500,
          ),
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      home: const SplashScreen(),
      routes: {
        AppRoutes.language: (_) => const LanguageScreen(),
        AppRoutes.login: (_) => const LoginScreen(),
        AppRoutes.otp: (_) => const OtpScreen(),
        AppRoutes.profileBasic: (_) => const ProfileBasicScreen(),
        AppRoutes.uploadDocuments: (_) => const UploadDocumentsScreen(),
        AppRoutes.vehicleDetails: (_) => const VehicleDetailsScreen(),
        AppRoutes.reviewSubmit: (_) => const ReviewSubmitScreen(),
        AppRoutes.selfVerification: (_) => const SelfVerificationScreen(),
        AppRoutes.verificationPending: (_) => const VerificationPendingScreen(),
        AppRoutes.dashboard: (_) => const BottomNavScreen(),
        AppRoutes.supportTickets: (_) => const SupportTicketsScreen(),
        AppRoutes.faqs: (_) => const FaqsScreen(),
      },
    );
  }
}
