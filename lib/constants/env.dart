class Env {
  static const String baseUrl = String.fromEnvironment(
    'BASE_URL',
    defaultValue: 'https://api.example.invalid',
  );

  /// Key for the Google Maps **web service** calls — Geocoding and Directions,
  /// issued from [MapUtils] over plain HTTPS.
  ///
  /// Deliberately has no default. A literal here ships inside the APK, and
  /// because Google does not honour Android app restrictions (SHA-1 +
  /// package) on the web service APIs, the key it would ship has to be
  /// unrestricted — extractable and billable by anyone who unpacks the build.
  ///
  /// Supply it at build time, matching how [baseUrl] is configured:
  ///     flutter run --dart-define=GOOGLE_MAPS_KEY=your-key-here
  ///
  /// This is NOT the map-rendering key. That one is a separate value injected
  /// into the Android manifest from `android/local.properties` (and into
  /// `ios/Runner/Info.plist`); the two are independent and neither falls back
  /// to the other.
  ///
  /// When empty, [MapUtils] skips the call rather than sending a request that
  /// Google would reject — reverse-geocoded addresses fall back to raw
  /// coordinates and routes fall back to a straight line.
  static const String googleMapsKey = String.fromEnvironment(
    'GOOGLE_MAPS_KEY',
    defaultValue: '',
  );

  /// Whether web-service map calls can be made at all.
  static bool get hasGoogleMapsKey => googleMapsKey.isNotEmpty;

  // Auth
  static const String sendOtp = "/api/auth/driver/send-otp";
  static const String verifyOtp = "/api/auth/driver/verify-otp";

  // Driver registration — one multipart call carrying profile, vehicle,
  // documents and selfie.
  static const String registerDriver = "/api/drivers/register";

  // Driver onboarding (status + rejected-document re-uploads)
  static const String onboardingProfile = "/api/drivers/onboarding/profile";
  static const String onboardingDocuments = "/api/drivers/onboarding/documents";
  static const String onboardingVehicle = "/api/drivers/onboarding/vehicle";
  static const String onboardingSubmit = "/api/drivers/onboarding/submit";

  static const String completeDriverProfile = "/api/drivers/complete-profile";
  static const String uploadDriverDocument = "/api/drivers/documents";
  static const String updateDriverLocation = "/api/drivers/update-location";
  static const String getAvailableRides = "/api/drivers/available-ride";
  static const String getActiveRide = "/api/drivers/active-ride";
  static const String getRideHistory = "/api/drivers/my-rides";
  static const String getRideDetails = "/api/drivers/ride/{id}";
  static const String getRideSummary = "/api/drivers/ride-summary/{id}";
  static const String getEarnings = "/api/drivers/earnings";
  static const String getDailyEarnings = "/api/drivers/earnings/daily";
  static const String getWeeklyEarnings = "/api/drivers/earnings/weekly";
  static const String getWallet = "/api/wallet";
  static const String getWalletTransactions = "/api/wallet/transactions";

  // Subscriptions. The first two are singular/hyphenated and the rest sit
  // under `/subscriptions/` — as the backend defines them.
  static const String subscriptionPackages =
      "/api/drivers/subscription-packages";
  static const String activeSubscription = "/api/drivers/subscription";
  static const String subscribe = "/api/drivers/subscriptions/subscribe";
  static const String subscriptionHistory =
      "/api/drivers/subscriptions/history";
  static const String cancelSubscription = "/api/drivers/subscriptions/cancel";
  static const String rideAction = "/api/drivers/ride-action";
  static const String getDashboard = "/api/drivers/dashboard";
  static const String getDriverStatus = "/api/drivers/onboarding/status";
  static const String toggleOnline = "/api/drivers/toggle-online";
  static const String getDriverProfile = "/api/drivers/profile";
  static const String updateDriverProfile = "/api/drivers/update-profile";

  /// Parcel delivery (two/three wheelers) and intercity (four wheelers).
  static const String updateRidePreferences = "/api/drivers/ride-preferences";

  // Rides

  static const String acceptRide = "/api/rides/accept";
  static const String rejectRide = "/api/rides/reject";
  static const String cancelRide = "/api/rides/cancel";
  static const String startRide = "/api/rides/start";
  static const String completeRide = "/api/rides/end";

  static const String arriveAtPickup = "/api/rides/arrive-at-pickup";

  static const String uploadPath = "/uploads/driver/VEHICLE_FRONT_BACK";

  static const String getCities = "/api/city/all";
  static const String getVehicles = "/api/drivers/vehicles";

  // Support tickets
  static const String supportCategories = "/api/drivers/support-categories";
  static const String supportTickets = "/api/drivers/support-tickets";
  static const String supportTicketDetails =
      "/api/drivers/support-tickets/{id}";
  static const String supportTicketMessages =
      "/api/drivers/support-tickets/{id}/messages";

  // Help & support: contact channels + FAQs. Note the singular `driver` —
  // this endpoint does not sit under the /api/drivers group.
  static const String helpSupport = "/api/driver/help-support";

  static const String updatePayment = "/api/drivers/payment-received/{id}";
  static const String getPaymentQr = "/api/drivers/payment-qr/{id}";
}
