# MyRide Driver

A Flutter driver-side application for a ride-hailing service: phone/OTP sign-in, document-based
onboarding and verification, going online, receiving and running trips, navigation, earnings,
wallet, subscriptions, and support.

The Dart package is named `my_ride_driver` (imports use `package:my_ride_driver/...`), and both
platform application IDs are `com.karthik.myride.driver`.

> **Setup notice**
> Service credentials are intentionally **not** in this repository. The app will build and run, but
> every backend-, maps-, and Firebase-dependent feature stays inert until you point it at projects
> you own — see [Configuration](#configuration). The default API base URL is the reserved-invalid
> host `https://api.example.invalid`, and the Google Maps web-service key defaults to empty.
>
> The launcher icon is generated from a generic vehicle illustration
> (`assets/icons/car_big.png`). Replace it with original artwork before any release.

---

## Contents

- [Features](#features)
- [Architecture](#architecture)
- [Requirements](#requirements)
- [Getting started](#getting-started)
- [Configuration](#configuration)
- [Security notes](#security-notes)
- [Project layout](#project-layout)
- [Backend contract](#backend-contract)
- [Tests and analysis](#tests-and-analysis)
- [Known gaps](#known-gaps)
- [Before you publish](#before-you-publish)
- [License](#license)

---

## Features

**Authentication and onboarding**

- Phone-number sign-in with OTP verification.
- Guided onboarding: language choice, basic profile, vehicle details, document upload, selfie
  (self-verification), and a review-and-submit step. Registration is submitted as a single
  multipart call carrying profile, vehicle, documents, and selfie together.
- Verification-status screen with per-document rejection reasons and targeted re-upload, so a
  driver re-submits only what was rejected.

**Going online and receiving trips**

- Dashboard with an online/offline toggle, performance and earnings summary, and recent rides.
  Four bottom-nav tabs: Home, Earnings, Rides, Profile.
- Ride offers are surfaced two ways: an in-app dialog when the app is in the foreground, and — on
  Android — a call-style notification with **Accept** / **Decline** actions raised by the native
  service when it is not. The alert tone loops until the offer is answered, reassigned, or expires.
- Three ride categories, read from the backend's `category` field: `CITY`, `INTERCITY`, and
  `PARCEL` (package delivery, with a receiver rather than a passenger). An unrecognised category is
  shown verbatim rather than being treated as a city ride.
- Multi-stop rides: several pickup points and drops per trip, parsed from three different
  coordinate shapes the backend emits.

**Running a trip**

- Trip lifecycle: accept, arrive at pickup, passenger/parcel verification, start, navigate,
  complete.
- Map-based navigation with route rendering. With no Maps web-service key configured, routes fall
  back to a straight line and reverse-geocoded addresses fall back to raw coordinates.
- Cancellation with a reason picker, and an SOS sheet on active trips offering emergency services
  (112), an SMS to a trusted contact carrying the driver's live location and ride details, and
  MyRide support.
- Trip completion with payment confirmation, including a QR code for collecting payment.

**Money and account**

- Daily and weekly earnings, ride history with per-ride detail, wallet with transactions and a
  withdrawal flow.
- Driver subscription packages: view, subscribe, history, and cancel.
- Profile and profile editing, ratings and reviews, ride-preference toggles (parcel delivery for
  two/three wheelers, intercity for four wheelers), settings, and language.

**Support and notifications**

- FAQs, support categories, ticket creation, ticket list, and per-ticket message threads.
- Contact channels (phone, email, WhatsApp) resolved through intents declared in the manifest.
- Push notifications via Firebase Cloud Messaging, plus local notifications.

A screen existing in `lib/screens/` does not mean its backend feature is live in a given
deployment. Anything depending on the API, Firebase, Google Maps, device permissions, or
platform-native code needs the matching service and platform configuration.

---

## Architecture

### Flutter side

A plain `MaterialApp` with Navigator 1.0 named routes declared in `lib/constants/app_routes.dart`
and wired up in `lib/main.dart`. No state-management package — screens hold their own state and
call `ApiService` directly. Material 3 with a seeded colour scheme, locked to portrait, with text
scaling clamped to 1.0–1.15.

Startup in `main()` is deliberately failure-tolerant: the auth-token migration and the whole
Firebase/FCM initialisation are individually guarded, so a device without Play Services, with stale
Play Services, or with a bad `google-services.json` loses push notifications rather than failing to
launch.

Supporting pieces in `lib/core/`:

| File | Role |
| --- | --- |
| `api_exception.dart` | Single exception hierarchy for every API failure; each subtype carries driver-facing copy. |
| `api_response_handler.dart` | Wraps every HTTP call and maps transport and status failures onto that hierarchy. |
| `auth_service.dart` | The one logout entry point. Refuses voluntary logout while a trip is in progress, and tears down the native service, FCM registration, and stored state together. |
| `navigation_service.dart` | Global navigator key, so services can navigate without a `BuildContext`. |
| `network_status.dart` | Offline/timeout/server classification used by the exception types. |
| `route_history_observer.dart` | Lets a screen ask whether an earlier route is still on the stack before calling `popUntil`. |

### Android native service

Background driver tracking is implemented natively in Kotlin under
`android/app/src/main/kotlin/com/karthik/myride/driver/native/`, not in Dart, so it survives the
Flutter engine being torn down:

| File | Role |
| --- | --- |
| `DriverLocationService.kt` | Foreground service (`foregroundServiceType="location"`). Streams GPS, POSTs location on an interval, writes a 60s heartbeat, and restores its auth token and base URL from `SharedPreferences` after process death. |
| `DriverLocationManager.kt` | FusedLocationProvider wrapper with its own restart watchdog. |
| `RideOfferManager.kt` | Polls the available-ride endpoint from inside the service and owns the lifecycle of the one offer the driver is currently shown. |
| `RideOffer.kt` | Parses only the fields the *notification* needs; the untouched JSON is forwarded to Flutter so Dart keeps rendering from the original shape. |
| `DriverNotificationHelper.kt` | Two channels: a silent ongoing "you are online" badge, and a high-importance ride offer that re-posts a countdown once a second. |
| `RideAlertPlayer.kt` | Owns the looping offer tone, so it works both for the notification and for the in-app dialog. |
| `RideActionReceiver.kt` | Handles **Decline** from the notification. Accept goes straight to the activity, because Android 12+ forbids launching an activity from a notification-triggered receiver. |
| `DriverWatchdogWorker.kt` | WorkManager job that verifies the heartbeat and restarts a killed service. |
| `DriverBootReceiver.kt` | Restarts tracking after device boot. |

`MainActivity.kt` exposes it over two platform channels, consumed by
`lib/services/driver_location_bridge.dart`:

- `com.karthik.myride.driver/location_service` — `MethodChannel`
- `com.karthik.myride.driver/location_events` — `EventChannel`

Method results report one of three outcomes rather than a bare success: `applied` (reached the
running service), `persisted` (nothing bound, value stored for the next start), or `unavailable`
(nothing happened). Any platform without the native implementation — including iOS — reports
`unavailable`.

`LocationPermissionService` keeps the Play-compliant ordering: prominent disclosure before the
system prompt, and background location requested only *after* foreground is granted. The
battery-optimisation exemption and OEM autostart guidance are attempted but never gate going
online — declining them degrades background reliability instead of locking a driver out of working.

**Android is the only target with native background tracking.** iOS declares the `location`,
`fetch`, and `remote-notification` background modes and the three location usage descriptions, but
has no equivalent service implementation in this repository.

---

## Requirements

| Tool | Version |
| --- | --- |
| Flutter SDK | `>= 3.44.0` |
| Dart SDK | `^3.12.0` (ships with Flutter) |
| JDK | 17 (Android Gradle build and Kotlin `jvmTarget`) |
| Android SDK | `compileSdk` / `minSdk` / `targetSdk` inherit Flutter's defaults |
| Xcode | macOS only, for iOS builds |

Also needed: an API environment implementing the endpoints in `lib/constants/env.dart`, and — for
the features that use them — your own Firebase project and Google Maps keys.

Platform folders present: `android/` (Kotlin), `ios/` (Swift), plus `web/`, `macos/`, and `linux/`
scaffolding generated by `flutter create`. Only Android is configured and exercised here; the rest
are untouched templates.

---

## Getting started

```sh
git clone https://github.com/Karthik928/my-ride-driver.git
cd my-ride-driver
flutter pub get
```

Then configure at least a backend URL and run:

```sh
flutter devices
flutter run --dart-define=BASE_URL=https://your-api.example.com
```

Running with no defines will start the app, but every network call will fail against
`api.example.invalid` and the map will render blank.

---

## Configuration

Two of the three secrets are passed as Dart defines at build/run time; the Android map-rendering key
comes from an untracked Gradle properties file. **None of them have committed defaults.**

| Value | How it is supplied | Default | Used by |
| --- | --- | --- | --- |
| `BASE_URL` | `--dart-define` | `https://api.example.invalid` | `Env.baseUrl`, and forwarded to the native service |
| `GOOGLE_MAPS_KEY` | `--dart-define` | *(empty)* | Geocoding + Directions web-service calls in `MapUtils` |
| `GOOGLE_MAPS_API_KEY` | `android/local.properties` | *(empty)* | `GoogleMap` widget rendering on Android |

A full run command:

```sh
flutter run \
  --dart-define=BASE_URL=https://your-api.example.com \
  --dart-define=GOOGLE_MAPS_KEY=your-maps-web-service-key
```

### The two Google Maps keys are not interchangeable

Worth stating plainly, because it is easy to get wrong: the map-rendering key and the web-service
key are independent values, and neither falls back to the other.

**Rendering key (Android).** Read from the gitignored `android/local.properties` and injected into
the manifest's `com.google.android.geo.API_KEY` placeholder by `android/app/build.gradle.kts`,
which also accepts a `-P` property or an environment variable for CI. If it is missing the build
prints a loud warning — without it you get a silently blank grey map and nothing in the log to
explain why.

```properties
# android/local.properties  — never commit this file
GOOGLE_MAPS_API_KEY=your-restricted-android-maps-key
```

Restrict this key by SHA-1 and package name. The iOS equivalent is the
`YOUR_IOS_GOOGLE_MAPS_API_KEY` placeholder in `ios/Runner/Info.plist`; replace it locally before
building for iOS.

**Web-service key (`GOOGLE_MAPS_KEY`).** Used for Geocoding and Directions over plain HTTPS. Google
does **not** honour Android app restrictions (SHA-1 + package) on the web-service APIs, so a key
shipped inside the APK for this purpose has to be unrestricted — extractable and billable by anyone
who unpacks the build. There is deliberately no default: when empty, `MapUtils` skips the call
instead of sending a request Google would reject. For anything beyond local development, proxy these
billable requests through a backend you control.

### Firebase and push notifications

`lib/firebase_options.dart` is checked in with **placeholders only**. Generate real options for the
application IDs above with the FlutterFire CLI, and supply the platform config files locally:

- `android/app/google-services.json` — gitignored. The Google Services Gradle plugin is applied
  *only* when this file exists, so the build works without it.
- `ios/Runner/GoogleService-Info.plist` — gitignored.

Confirm every platform points at the same Firebase project and that Cloud Messaging is enabled for
it. Until then push notifications do not work — and by design, that does not stop the app starting.

The Android manifest declares `high_importance_channel` as the default FCM notification channel and
`@drawable/ic_stat_ride` as the default icon.

### Dependency overrides

`pubspec.yaml` pins `package_info_plus` to `8.1.2` (and its platform interface to `3.0.0`) to avoid
a Kotlin build failure that occurs when the project and the pub cache sit on different drives.
Removing the override may break the Android build on such a setup.

---

## Security notes

Decisions already baked into this repository, worth knowing before you change them:

- **The auth token lives in the keystore, not `SharedPreferences`.** `StorageService` uses
  `flutter_secure_storage` with `encryptedSharedPreferences: true` (AES-256-GCM under a keystore
  master key) and `resetOnError: true`, so an undecryptable entry drops the token and the driver
  simply signs in again rather than being locked out of an app that cannot start.
  `migrateLegacyAuthToken()` moves any pre-upgrade plaintext token across on first launch; it is
  idempotent and runs before anything can read the token.
- **`android:allowBackup="false"`.** Auto Backup would otherwise upload app preferences — including
  the copy of the auth token the native service writes into `driver_location_prefs` — to the
  driver's Google Drive. Disabled outright rather than filtered, because a selective rule would have
  to name the Kotlin-written file too.
- **`android:usesCleartextTraffic="false"`.** Every host the app talks to is HTTPS already;
  permitting plaintext meant a mistyped `BASE_URL` or a server-side redirect could put the bearer
  token on the wire in the clear. Use HTTPS for `BASE_URL`.
- **Logout has one entry point.** `AuthService.logout()` — hand-rolled variants that only clear
  storage leave the native location service running under the old credential.
- **Receivers are not exported**, except `DriverBootReceiver`, which must be.
- `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` is declared because OEM process managers otherwise kill the
  tracking service and throttle the watchdog that restarts it. Play restricts this permission; a
  driver-tracking app qualifies, but the store listing has to declare it.

---

## Project layout

```text
lib/
  constants/     Routes, colours, cancel reasons, and env.dart (base URL, keys, every endpoint)
  core/          Exception hierarchy, response handling, auth/logout, navigation, route history
  models/        Auth, onboarding status, ride stops, ride type, subscriptions, support, picked file
  screens/       ~40 screens: onboarding, dashboard, trip lifecycle, earnings, wallet, support
  services/      ApiService, FCM, secure storage, location, and the native-service bridge
  utils/         Formatters, map helpers, vehicle helpers
  widgets/       Shared UI: ride dialogs, onboarding scaffolds, SOS sheet, cancel sheet
  main.dart      Guarded startup, theme, named routes
android/
  app/src/main/kotlin/.../native/   Foreground location service, ride offers, notifications, watchdog
  app/build.gradle.kts             Maps key injection, conditional Google Services plugin
ios/             Runner project (no native tracking service)
web/ macos/ linux/                 Untouched flutter create scaffolding
test/            Widget and unit tests, plus test/fixtures/
assets/icons/    Four vehicle PNGs (Auto, Bike, car, car_big)
```

---

## Backend contract

Every path the app calls is declared as a constant in `lib/constants/env.dart` — treat that file as
the API contract. It is grouped into auth, driver registration, onboarding, dashboard and status,
rides and ride actions, earnings and wallet, subscriptions, support tickets, help and support,
cities and vehicles, and payment.

Two details are easy to get wrong when implementing the server, and are commented as such in the
source:

- Subscription paths are inconsistent by design: `subscription-packages` and `subscription` are
  singular and hyphenated, while `subscribe`, `history`, and `cancel` sit under `/subscriptions/`.
- `helpSupport` is `/api/driver/help-support` — **singular** `driver`. It does not sit under the
  `/api/drivers` group like everything else.

The native Android service takes its own endpoint paths over the method channel, defaulting to
`/api/drivers/update-location` and `/api/drivers/available-ride`. It also receives the API base URL
from Dart, so test its location and offer flows against the intended backend.

Subscription endpoints wrap every payload in a `data` list, single objects included.

---

## Tests and analysis

```sh
flutter test        # unit and widget tests
flutter analyze     # static analysis (flutter_lints)
```

Tests under `test/` cover the cancel-ride sheet, dashboard, FAQs, onboarding scaffold,
review-and-submit, ride-history detail, the ride-request dialog, ride stops, subscriptions, support
contact, support models, support tickets, trip completion, and the wallet.

`test/fixtures/available_ride_multi_pickup.json` is the shared reference ride — both the Dart
`RideStop.fromJson` and the native `RideOffer.Stop` parser are expected to agree on it, so keep the
two in step when either changes.

Tests exercising API-backed screens should use fixtures or mocks, never production services.

Build a release APK:

```sh
flutter build apk --release --dart-define=BASE_URL=https://your-api.example.com
```

---

## Known gaps

Stated plainly so nobody has to rediscover them:

- **Release builds are signed with the debug key.** `android/app/build.gradle.kts` sets
  `release { signingConfig = signingConfigs.getByName("debug") }`. That is not publishable; wire up
  a release keystore you control.
- **The Poppins font is not bundled.** The theme sets `fontFamily: 'Poppins'`, but `pubspec.yaml`
  declares no `fonts:` section and `assets/font/fonts/` is empty, so text falls back to the system
  font. Add the font files and declare them, or drop the `fontFamily`.
- **No SOS backend.** The SOS sheet does not raise an alert with MyRide; it puts the driver one tap
  from emergency services, a trusted contact, and support. Add a server-side alert if you need one.
- **iOS has no background tracking.** The background modes are declared but unimplemented.
- **`test/widget_test.dart` is entirely commented out** — it is the disabled `flutter create`
  template, not a test.
- **No CI.** `.github/` holds only Dart/Flutter skill documents, and is gitignored.
- No state-management or DI layer; screens call `ApiService` statics directly.

---

## Before you publish

- Confirm you are authorised to publish and redistribute this source, artwork, and assets. No
  license is specified here — do not assume redistribution is permitted.
- Configure a release signing key. Never commit keystores or signing credentials.
- Never commit `android/local.properties`, `google-services.json`, `GoogleService-Info.plist`,
  tokens, production logs, or private environment files. All are gitignored; review staged changes
  before every commit anyway.
- Replace the generic launcher illustration with artwork you own.
- Restrict every API key. Firebase client configuration is not a substitute for security rules, and
  a key inside an APK is not a secret.
- Re-check the privacy policy and location-permission disclosures against the background-location
  and battery-exemption flows for every market you ship to. Play reviews both closely for driver
  apps.

---

## License

No license has been provided. All rights remain with their respective owners unless explicit
permission or a license states otherwise.
