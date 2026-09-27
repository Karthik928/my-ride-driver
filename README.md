# MyRide Driver

MyRide Driver is a Flutter portfolio application for driver onboarding, ride operations, navigation, earnings, and support.

> **Setup notice:** Service credentials have intentionally been removed. Configure your own API, Firebase, and Google Maps projects before running service-backed features. The launcher currently uses a generic vehicle illustration; replace it with original MyRide artwork before a production release.

## Features

- Driver sign-in using phone number and OTP.
- Guided driver onboarding, including profile, vehicle, document, and selfie submission, with verification status and document re-upload flows.
- Driver dashboard with online/offline availability, incoming ride offers, active-trip status, recent rides, and performance/earnings summaries.
- Ride acceptance and lifecycle screens, pickup and passenger verification, map-based navigation, and trip completion/payment confirmation.
- Ride history, ride details, daily earnings, wallet, and subscription screens.
- Driver profile, FAQs, support tickets, and in-app notifications.
- Location permissions and tracking, with an Android native foreground-service implementation for background driver tracking.

Features that depend on the backend, Firebase, Google Maps, device permissions, or platform-specific native code require the matching services and platform configuration. A screen being present in the source does not imply that its backend feature is enabled in a particular deployment.

## Technology

- Flutter and Dart
- Material 3 widgets
- REST API integration using `package:http`
- Firebase Core and Firebase Cloud Messaging
- Google Maps, geolocation, and native Android location services
- Secure local storage and shared preferences
- Android (Kotlin), iOS (Swift), and Flutter web project scaffolding

Android is the primary target for native background location tracking. Other platform targets should be validated and configured independently before release; in particular, background tracking behavior is platform-specific.

## Requirements

- Flutter SDK `>= 3.44.0`
- Dart SDK `^3.12.0` (included with Flutter)
- Android Studio / Android SDK for Android builds
- JDK 17 for the Android Gradle build
- Xcode on macOS for iOS builds
- Access to an API environment compatible with the endpoints in `lib/constants/env.dart` and, when enabled, your own Firebase and Google Maps projects

## Getting started

1. Install Flutter and the platform tools listed above.
2. Clone the repository and enter its root directory.
3. Fetch packages:

	```sh
	flutter pub get
	```

4. Configure the backend, maps, and Firebase values for your own environment (see below). Do not commit signing keys, local machine settings, or unrestricted service credentials.
5. Check connected devices and run the app:

	```sh
	flutter devices
	flutter run --dart-define=BASE_URL=https://your-api.example.com
	```

The default backend URL is a reserved placeholder. Pass `BASE_URL` as a Dart define and ensure the API implements the driver endpoints used by `ApiService` with the expected request/response formats.

## Configuration and security

### Backend API

The app reads `BASE_URL` at build/run time. For example:

```sh
flutter run --dart-define=BASE_URL=https://your-api.example.com
```

Use HTTPS. The Android native location service also receives the API base URL from the app, so test its location and ride-offer flows against the intended backend.

### Google Maps

Android map rendering reads `GOOGLE_MAPS_API_KEY` from the untracked `android/local.properties` file. Add a line in that local file (do not commit it):

```properties
GOOGLE_MAPS_API_KEY=your-restricted-android-maps-key
```

The Google Maps Geocoding/Directions web-service calls read `GOOGLE_MAPS_KEY` at build time. For example, append `--dart-define=GOOGLE_MAPS_KEY=your-key` to `flutter run`. The default is empty, so those calls stay disabled until configured. A key embedded in a client application is not a server-side secret; restrict it and consider proxying billable web-service requests through a backend you control. The iOS map-rendering key placeholder is in `ios/Runner/Info.plist`; configure it locally with a restricted key before building for iOS.

### Firebase and push notifications

Firebase options are consumed from `lib/firebase_options.dart`. The checked-in Dart options contain placeholders only. Configure Firebase for the new application IDs (Android: `com.karthik.myride.driver`; iOS: `com.karthik.myride.driver`) using FlutterFire CLI. Supply the generated `android/app/google-services.json` and `ios/Runner/GoogleService-Info.plist` locally; those platform config files are ignored by Git. The Android Google Services Gradle plugin is applied only when its local JSON file exists. Verify that every platform points to the same Firebase project and that Firebase Messaging is configured for it. Until configured, Firebase-dependent services such as push notifications will not work.

### Before publishing or creating a distributable build

- Confirm you are authorized to publish and redistribute this source, artwork, and project assets. No license is specified in this repository; do not assume that public redistribution is permitted.
- Review Firebase configuration, Maps keys, API URLs, OAuth configuration, signing files, logs, and build artifacts before every release. Firebase client configuration is not a substitute for security rules or API key restrictions.
- Never commit `android/local.properties`, keystores, signing credentials, tokens, production logs, or private environment files. Review the staged Git changes before every commit.
- Use a release signing key you control. The current Android release signing configuration is not suitable for publishing as a production app.
- Recheck the app's privacy disclosures and location permission flows for the platforms and markets where it will be distributed.

## Useful commands

Run the test suite:

```sh
flutter test
```

Run static analysis:

```sh
flutter analyze
```

Build an Android APK (provide the API URL and other deployment configuration appropriate to your setup):

```sh
flutter build apk --release --dart-define=BASE_URL=https://your-api.example.com
```

For Play Store distribution, configure a production signing key and review all release credentials and platform settings before building. Replace the generic launcher illustration with MyRide artwork that you are authorized to distribute.

## Project layout

```text
lib/
  constants/   App routes, theme values, and environment configuration
  core/        Authentication, navigation, networking support
  models/      API and application data models
  screens/     Driver onboarding, dashboard, rides, earnings, and support UI
  services/    API, Firebase, storage, and location integrations
  utils/       Formatting, map, and vehicle helpers
  widgets/     Shared UI components
android/       Android app and native Kotlin location service
ios/           iOS Runner project
test/          Flutter unit and widget tests
assets/        Fonts, icons, and images
```

## Tests

Widget and unit tests live under `test/`. Run them with `flutter test`; tests that exercise API-backed screens should use their test fixtures or mocks and should not call production services.

## License

No license has been provided. All rights remain with their respective owners unless explicit permission or a license says otherwise.
