import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:my_ride_driver/constants/env.dart';
import 'package:my_ride_driver/core/api_exception.dart';
import 'package:my_ride_driver/core/api_response_handler.dart';

import '../models/auth_models.dart';
import '../models/picked_file.dart';
import '../models/ride_type.dart';
import '../models/subscription_models.dart';
import '../models/support_models.dart';

// NOTE: this file used to declare its own `class ApiException`, unrelated to
// the one in core/api_exception.dart that ApiResponseHandler throws. Screens
// importing only this file could therefore never catch a network, timeout or
// server error. Everything that used to throw the local class now throws
// [RequestFailedException] from the single hierarchy in core/api_exception.dart.

class ApiService {
  //static const String baseUrl = Env.baseUrl;
  static String? authToken;

  static String uploadedFileUrl(Object? path) {
    final value = path?.toString().trim() ?? '';
    if (value.isEmpty) return '';
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return value;
    }

    final base = Env.baseUrl.endsWith('/')
        ? Env.baseUrl.substring(0, Env.baseUrl.length - 1)
        : Env.baseUrl;
    final relative = value.startsWith('/') ? value : '/$value';

    final fullUrl = '$base$relative';

    print('Uploaded file path is relative, prepending base URL: $fullUrl');

    return fullUrl;
  }

  //======================================================
  // Common HTTP Methods
  //======================================================

  static Map<String, String> headers(String? token) {
    return {
      "Content-Type": "application/json",
      "Accept": "application/json",
      if (token != null) "Authorization": "Bearer $token",
    };
  }

  Future<Map<String, dynamic>> _get({required String url, String? token}) {
    return ApiResponseHandler.handle(
      http.get(Uri.parse(url), headers: headers(token)),
    );
  }

  Future<Map<String, dynamic>> _post({
    required String url,
    required Map<String, dynamic> body,
    String? token,
  }) {
    return ApiResponseHandler.handle(
      http.post(
        Uri.parse(url),
        headers: headers(token),
        body: jsonEncode(body),
      ),
    );
  }

  Future<Map<String, dynamic>> _put({
    required String url,
    required Map<String, dynamic> body,
    String? token,
  }) {
    return ApiResponseHandler.handle(
      http.put(Uri.parse(url), headers: headers(token), body: jsonEncode(body)),
    );
  }

  Future<Map<String, dynamic>> _delete({required String url, String? token}) {
    return ApiResponseHandler.handle(
      http.delete(Uri.parse(url), headers: headers(token)),
    );
  }

  Future<Map<String, dynamic>> _multipart({
    required String url,
    required String token,

    String method = "POST",

    Map<String, String> fields = const {},

    Map<String, String>? filePaths,

    Map<String, Uint8List>? fileBytes,

    List<http.MultipartFile>? files,

    Duration timeout = const Duration(seconds: 20),
  }) async {
    final request = http.MultipartRequest(method, Uri.parse(url));

    request.headers.addAll({
      "Authorization": "Bearer $token",
      "Accept": "application/json",
    });

    request.fields.addAll(fields);

    if (filePaths != null) {
      for (final entry in filePaths.entries) {
        if (entry.value.isEmpty) continue;

        request.files.add(
          await http.MultipartFile.fromPath(
            entry.key,
            entry.value,
            contentType: _contentTypeFor(entry.value),
          ),
        );
      }
    }

    if (fileBytes != null) {
      for (final entry in fileBytes.entries) {
        request.files.add(
          http.MultipartFile.fromBytes(
            entry.key,
            entry.value,
            filename: "${entry.key}.jpg",
            contentType: _contentTypeFor("${entry.key}.jpg"),
          ),
        );
      }
    }

    if (files != null) {
      request.files.addAll(files);
    }

    final streamed = await request.send().timeout(timeout);

    final response = await http.Response.fromStream(streamed);

    return ApiResponseHandler.handle(Future.value(response));
  }

  /// Raises anything the server refused, instead of handing it back as a
  /// result.
  ///
  /// `ApiResponseHandler` only decodes — a refusal arrives as HTTP 200 with
  /// `success: false` and passes straight through it. A method that returned
  /// that body untouched looked exactly the same on success as on failure, so
  /// the screen went on to say "uploaded successfully", pop with a success
  /// result, and save a local PENDING status for a submission the server had
  /// never accepted.
  ///
  /// The same gate [_rideAction] puts in front of the ride lifecycle, factored
  /// out so the calls that are not a POST to a ride endpoint — the multipart
  /// uploads, the profile PUT — can sit behind it too.
  Map<String, dynamic> _requireSuccess(
    Map<String, dynamic> body, {
    required String failureMessage,
  }) {
    // A 401 is turned into an empty body upstream, after the session-expired
    // flow has already taken over the UI. Returning it as a result is how a
    // revoked session still looked like a completed upload.
    if (body.isEmpty) {
      throw const SessionExpiredException();
    }

    if (body['success'] == false) {
      // The server's own wording first — it knows why it refused ("Licence
      // already registered", "File too large") better than we can guess.
      final message = body['message']?.toString().trim() ?? '';
      throw RequestFailedException(
        message.isNotEmpty ? message : failureMessage,
      );
    }

    return body;
  }

  // ─── Auth ──────────────────────────────────────────────────────────────────

  Future<String?> sendDriverOtp(String phone) async {
    final body = await _post(
      url: Env.baseUrl + Env.sendOtp,
      body: {"phone": phone},
    );

    if (body["success"] != true) {
      throw RequestFailedException(body["message"] ?? "Failed to send OTP");
    }

    return _firstData(body)?["otp"]?.toString() ?? body["otp"]?.toString();
  }

  /// [fcmToken] registers this device for push with the backend. Left out of
  /// the body when null — the backend is never sent an empty token.
  Future<AuthResult> verifyOtp({
    required String phone,
    required String otp,
    required String? fcmToken,
  }) async {
    try {
      return await _verifyOtpAtPath(
        path: Env.verifyOtp,
        phone: phone,
        otp: otp,
        fcmToken: fcmToken,
      );
    } on RequestFailedException catch (error) {
      // Narrowed from the old local `ApiException`, which only ever
      // represented a refused request. Matching on the message of a transport
      // failure (no internet, timeout) would be meaningless, and those must
      // reach the caller unaltered.
      if (!error.message.toLowerCase().contains('invalid otp')) rethrow;

      throw const RequestFailedException('Invalid OTP. Please try again.');
    }
  }

  Future<AuthResult> _verifyOtpAtPath({
    required String path,
    required String phone,
    required String otp,
    required String? fcmToken,
  }) async {
    final body = await _post(
      url: Env.baseUrl + path,
      body: {
        "phone": phone,
        "otp": otp,
        if (fcmToken != null && fcmToken.isNotEmpty) "fcmToken": fcmToken,
      },
    );

    if (body["success"] != true) {
      throw RequestFailedException(body["message"] ?? "OTP verification failed");
    }

    final data = _firstData(body);

    if (data != null) {
      final result = AuthResult.fromJson(data);
      authToken = result.token;
      return result;
    }

    if (body["token"] != null) {
      final result = AuthResult.fromJson(body);
      authToken = result.token;
      return result;
    }

    throw const RequestFailedException("Invalid login response.");
  }

  // ─── Driver onboarding ─────────────────────────────────────────────────────
  // Four sequential steps: profile -> documents -> vehicle -> submit.

  /// Step 1 — POST /api/drivers/onboarding/profile
  Future<Map<String, dynamic>> submitOnboardingProfile({
    required String token,
    required String name,
    required String gender,
    required String email,
    required String city,
  }) async {
    final response = await _post(
      url: Env.baseUrl + Env.onboardingProfile,
      token: token,
      body: {
        'name': name,
        'gender': gender,
        if (email.isNotEmpty) 'email': email,
        'city': city,
      },
    );

    return _requireSuccess(
      response,
      failureMessage: 'Could not save your details. Please try again.',
    );
  }

  /// Step 2 — POST /api/drivers/onboarding/documents
  ///
  /// [filePaths] / [fileBytes] are keyed by the form field the API expects:
  /// LICENSE, RC, PAN, AADHAR.
  Future<Map<String, dynamic>> submitOnboardingDocuments({
    required String token,
    Map<String, String> filePaths = const {},
    Map<String, Uint8List> fileBytes = const {},
  }) async {
    if (filePaths.isEmpty && fileBytes.isEmpty) {
      throw const RequestFailedException('Please select your documents');
    }

    final response = await _multipart(
      url: Env.baseUrl + Env.onboardingDocuments,
      token: token,
      // Paths are unusable on web — that platform sends bytes instead.
      filePaths: kIsWeb ? const {} : filePaths,
      fileBytes: fileBytes,
    );

    return _requireSuccess(
      response,
      failureMessage: 'Could not upload your documents. Please try again.',
    );
  }

  /// Re-upload only the documents an admin rejected.
  ///
  /// Keys are the `documentType` values the status endpoint reports
  /// (LICENSE, RC, PAN, AADHAAR, VEHICLE_FRONT_BACK); a single type may carry
  /// several files, which are sent as repeated multipart fields.
  Future<Map<String, dynamic>> reuploadDriverDocuments({
    required String token,
    Map<String, List<String>> filePaths = const {},
    Map<String, List<Uint8List>> fileBytes = const {},
  }) async {
    final files = <http.MultipartFile>[];

    // Paths are unusable on web — that platform sends bytes instead.
    if (!kIsWeb) {
      for (final entry in filePaths.entries) {
        for (final path in entry.value) {
          if (path.isEmpty) continue;
          files.add(
            await http.MultipartFile.fromPath(
              entry.key,
              path,
              contentType: _contentTypeFor(path),
            ),
          );
        }
      }
    }

    for (final entry in fileBytes.entries) {
      for (var i = 0; i < entry.value.length; i++) {
        final filename = '${entry.key}_$i.jpg';
        files.add(
          http.MultipartFile.fromBytes(
            entry.key,
            entry.value[i],
            filename: filename,
            contentType: _contentTypeFor(filename),
          ),
        );
      }
    }

    if (files.isEmpty) {
      throw const RequestFailedException('Please select the documents to re-upload');
    }

    final response = await _multipart(
      url: Env.baseUrl + Env.onboardingDocuments,
      token: token,
      files: files,
    );

    return _requireSuccess(
      response,
      failureMessage: 'Could not re-upload your documents. Please try again.',
    );
  }

  /// Step 3 — POST /api/drivers/onboarding/vehicle
  Future<Map<String, dynamic>> submitOnboardingVehicle({
    required String token,
    required String vehicleType,
    required String vehicleNumber,
    required String modelName,
    required String modelColor,
    bool? acceptsParcel,
    bool? acceptsIntercity,
  }) async {
    final response = await _post(
      url: Env.baseUrl + Env.onboardingVehicle,
      token: token,
      body: {
        'vehicleType': vehicleType,
        'vehicleNumber': vehicleNumber,
        'modelName': modelName,
        'modelColor': modelColor,
        'acceptsParcel': ?acceptsParcel,
        'acceptsIntercity': ?acceptsIntercity,
      },
    );

    return _requireSuccess(
      response,
      failureMessage: 'Could not save your vehicle details. Please try again.',
    );
  }

  /// Step 4 — POST /api/drivers/onboarding/submit (selfie)
  Future<Map<String, dynamic>> submitOnboarding({
    required String token,
    String? selfiePath,
    Uint8List? selfieBytes,
  }) async {
    final path = (!kIsWeb && selfiePath != null && selfiePath.isNotEmpty)
        ? selfiePath
        : null;
    if (path == null && selfieBytes == null) {
      throw const RequestFailedException('Please capture a selfie to continue');
    }

    final response = await _multipart(
      url: Env.baseUrl + Env.onboardingSubmit,
      token: token,
      filePaths: {'selfie': ?path},
      fileBytes: {'selfie': ?selfieBytes},
    );

    return _requireSuccess(
      response,
      failureMessage: 'Could not submit for verification. Please try again.',
    );
  }

  // ─── Driver ────────────────────────────────────────────────────────────────

  /// Driver registration — POST /api/drivers/register
  ///
  /// One multipart request carrying the profile, the vehicle, every document
  /// and the selfie. [files] is keyed by the multipart field the API expects:
  /// profileImage, license, aadhaar, rc, insurance, puc, vehicle_front_back
  /// and selfie.
  Future<Map<String, dynamic>> registerDriver({
    required String token,
    required String name,
    required String gender,
    required String cityId,
    required String vehicleTypeId,
    required String vehicleNumber,
    required String modelName,
    required String modelColor,
    required bool acceptsParcel,
    required bool acceptsIntercity,
    required String passengerPreference,
    String email = '',
    bool submitForReview = true,
    Map<String, PickedFileInfo> files = const {},
  }) async {
    final multipartFiles = <http.MultipartFile>[];

    for (final entry in files.entries) {
      final file = entry.value;
      final bytes = file.bytes;

      // Web has no usable file path, so those platforms carry bytes instead.
      if (bytes != null) {
        final filename = file.name.isNotEmpty ? file.name : '${entry.key}.jpg';
        multipartFiles.add(
          http.MultipartFile.fromBytes(
            entry.key,
            bytes,
            filename: filename,
            contentType: _contentTypeFor(filename),
          ),
        );
      } else if (!kIsWeb && file.path.isNotEmpty) {
        multipartFiles.add(
          await http.MultipartFile.fromPath(
            entry.key,
            file.path,
            contentType: _contentTypeFor(file.path),
          ),
        );
      }
    }

    final body = await _multipart(
      url: Env.baseUrl + Env.registerDriver,
      token: token,
      fields: {
        'name': name,
        'gender': gender,
        if (email.isNotEmpty) 'email': email,
        'cityId': cityId,
        'vehicleTypeId': vehicleTypeId,
        'vehicleNumber': vehicleNumber,
        'modelName': modelName,
        'modelColor': modelColor,
        'acceptsParcel': acceptsParcel.toString(),
        'acceptsIntercity': acceptsIntercity.toString(),
        'passengerPreference': passengerPreference,
        'submitForReview': submitForReview.toString(),
      },
      files: multipartFiles,
      // Eight images over a phone connection need far longer than a JSON call.
      timeout: const Duration(seconds: 120),
    );

    // The older step endpoints let `success: false` through untouched. This is
    // the one call the driver cannot safely repeat, so its failure is raised.
    if (body['success'] == false) {
      throw RequestFailedException(
        body['message']?.toString() ?? 'Registration failed. Please try again.',
      );
    }

    return body;
  }

  Future<Map<String, dynamic>> completeDriverProfile({
    required String token,
    required String name,
    required String vehicleNumber,
    required String vehicleTypeId,
    required String cityId,
    String? profileImagePath,
    List<int>? profileImageBytes,
    String? profileImageName,
  }) async {
    try {
      return await _multipart(
        url: Env.baseUrl + Env.completeDriverProfile,
        token: token,
        fields: {
          'name': name,
          'vehicleNumber': vehicleNumber,
          'vehicleTypeId': vehicleTypeId,
          'cityId': cityId,
        },
        filePaths: {'profileimage': ?profileImagePath},
        fileBytes: {
          if (profileImageBytes != null)
            'profileimage': Uint8List.fromList(profileImageBytes),
        },
      );
    } on RequestFailedException catch (e) {
      // Narrowed from the old local `ApiException`: only a refused request can
      // carry the server's "unexpected field" wording. A timeout or a dropped
      // connection must not be retried with a different field name.
      if (!e.message.toLowerCase().contains('unexpected field')) {
        rethrow;
      }

      return _multipart(
        url: Env.baseUrl + Env.completeDriverProfile,
        token: token,
        fields: {
          'name': name,
          'vehicleNumber': vehicleNumber,
          'vehicleTypeId': vehicleTypeId,
          'cityId': cityId,
        },
        filePaths: {'profileImage': ?profileImagePath},
        fileBytes: {
          if (profileImageBytes != null)
            'profileImage': Uint8List.fromList(profileImageBytes),
        },
      );
    }
  }

  Future<void> uploadDriverDocument({
    required String token,
    required String documentType,
    required List<String> filePaths,
    List<List<int>> fileBytes = const [],
    List<String> fileNames = const [],
  }) async {
    if (filePaths.isEmpty && fileBytes.isEmpty) {
      throw const RequestFailedException("Please select a document file");
    }

    final files = <http.MultipartFile>[];

    for (int i = 0; i < fileBytes.length; i++) {
      final fileName = i < fileNames.length ? fileNames[i] : "document_$i.jpg";

      files.add(
        http.MultipartFile.fromBytes(
          "files",
          fileBytes[i],
          filename: fileName,
          contentType: _contentTypeFor(fileName),
        ),
      );
    }

    if (!kIsWeb) {
      for (final path in filePaths) {
        if (path.isEmpty) continue;

        files.add(
          await http.MultipartFile.fromPath(
            "files",
            path,
            contentType: _contentTypeFor(path),
          ),
        );
      }
    }

    await _multipart(
      url: Env.baseUrl + Env.uploadDriverDocument,
      token: token,
      fields: {"documentType": documentType},
      files: files,
    );
  }

  Future<List<VehicleType>> getVehicles(String token) async {
    final body = await _get(url: Env.baseUrl + Env.getVehicles, token: token);

    final data = body["data"];

    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => VehicleType.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty)
          .toList();
    }

    return [];
  }

  Future<List<CityOption>> getCities(String token) async {
    final body = await _get(url: Env.baseUrl + Env.getCities, token: token);

    final data = body["data"];

    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => CityOption.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty && e.name.isNotEmpty)
          .toList();
    }

    return [];
  }

  Future<Map<String, dynamic>?> getDriverProfile(String token) async {
    final body = await _get(
      url: Env.baseUrl + Env.getDriverProfile,
      token: token,
    );

    return _firstData(body);
  }

  Future<void> updateDriverProfile({
    required String token,
    required String name,
    required String vehicleNumber,
    String? profileImagePath,
    List<int>? profileImageBytes,
    String? profileImageName,
    String? documentType,
    String? documentFilePath,
  }) async {
    final files = <http.MultipartFile>[];

    if (profileImageBytes != null && profileImageBytes.isNotEmpty) {
      files.add(
        http.MultipartFile.fromBytes(
          "profileImage",
          profileImageBytes,
          filename: profileImageName ?? "profile.jpg",
          contentType: _contentTypeFor(profileImageName ?? "profile.jpg"),
        ),
      );
    } else if (!kIsWeb &&
        profileImagePath != null &&
        profileImagePath.isNotEmpty) {
      files.add(
        await http.MultipartFile.fromPath(
          "profileImage",
          profileImagePath,
          contentType: _contentTypeFor(profileImagePath),
        ),
      );
    }

    if (!kIsWeb &&
        documentType != null &&
        documentFilePath != null &&
        documentFilePath.isNotEmpty) {
      files.add(
        await http.MultipartFile.fromPath(
          "files",
          documentFilePath,
          contentType: _contentTypeFor(documentFilePath),
        ),
      );
    }

    final response = await _multipart(
      method: "PUT",
      url: Env.baseUrl + Env.updateDriverProfile,
      token: token,
      fields: {
        "name": name,
        "vehicleNumber": vehicleNumber,
        "documentType": ?documentType,
      },
      files: files,
    );

    _requireSuccess(
      response,
      failureMessage: 'Could not update your profile. Please try again.',
    );
  }

  /// PUT /api/drivers/ride-preferences
  ///
  /// A driver is asked about one preference only: parcel delivery on a two or
  /// three wheeler, intercity on a four wheeler — so only that flag is sent.
  Future<Map<String, dynamic>> updateRidePreferences({
    required String token,
    bool? acceptsParcel,
    bool? acceptsIntercity,
  }) async {
    if (acceptsParcel == null && acceptsIntercity == null) {
      throw const RequestFailedException('Nothing to update');
    }

    final response = await _put(
      url: Env.baseUrl + Env.updateRidePreferences,
      token: token,
      body: {
        'acceptsParcel': ?acceptsParcel,
        'acceptsIntercity': ?acceptsIntercity,
      },
    );

    return _requireSuccess(
      response,
      failureMessage: 'Could not update your preference. Please try again.',
    );
  }

  /// GET /api/drivers/dashboard — today's totals, online state and counters.
  Future<Map<String, dynamic>?> getDashboard(String token) async {
    final body = await _get(url: Env.baseUrl + Env.getDashboard, token: token);

    return _firstData(body);
  }

  Future<Map<String, dynamic>?> getDriverStatus(String token) async {
    final body = await _get(
      url: Env.baseUrl + Env.getDriverStatus,
      token: token,
    );

    return _firstData(body);
  }

  Future<bool> toggleOnline({
    required String token,
    required bool isOnline,
  }) async {
    final body = await _post(
      url: Env.baseUrl + Env.toggleOnline,
      token: token,
      body: {"isOnline": isOnline},
    );

    // A 401 is turned into an empty body upstream (after the session-expired
    // dialog), so treat that as a failure instead of "you're offline".
    if (body.isEmpty) {
      throw const RequestFailedException('Session expired. Please log in again.');
    }

    if (body["success"] == false) {
      throw RequestFailedException(
        body["message"]?.toString() ?? 'Could not update your online status.',
      );
    }

    final data = _firstData(body);
    // The API may echo the flag at the top level, inside `data`, or inside
    // `data.driver` (the shape /dashboard uses).
    final driver = data?["driver"];
    final value =
        (driver is Map ? driver["isOnline"] : null) ??
        data?["isOnline"] ??
        body["isOnline"];

    if (value is bool) return value;
    if (value is String) return value.toLowerCase() == 'true';

    // Request succeeded but the API didn't echo the state back — the
    // requested value is the truth.
    return isOnline;
  }

  /// The Dart-side fallback location push, used only when the native service
  /// is unavailable.
  ///
  /// Payload shape is kept identical to the native writer in
  /// `DriverLocationService.sendSample` — same `recordedAt` / `sentAt` / `key`
  /// fields — so the server sees one contract regardless of which layer
  /// happened to send. [recordedAt] is when the fix was taken, not now.
  ///
  /// There is no retry queue on this path (the native service owns that); the
  /// key is still sent so a duplicate can be recognised if one ever arrives.
  Future<void> updateDriverLocation({
    required String token,
    required double lat,
    required double lng,
    DateTime? recordedAt,
  }) async {
    final fixTime = (recordedAt ?? DateTime.now()).millisecondsSinceEpoch;
    await _post(
      url: Env.baseUrl + Env.updateDriverLocation,
      token: token,
      body: {
        "lat": lat,
        "lng": lng,
        "recordedAt": fixTime,
        "sentAt": DateTime.now().millisecondsSinceEpoch,
        "key": _locationPushKey(fixTime, lat, lng),
      },
    );
  }

  /// Stable identifier for one location sample.
  ///
  /// Derived from the fix rather than random, so the same fix sent twice — the
  /// push timer firing again before a new fix arrives — carries the same key
  /// and the server can collapse it.
  static String _locationPushKey(int recordedAtMs, double lat, double lng) =>
      '$recordedAtMs:${lat.toStringAsFixed(6)}:${lng.toStringAsFixed(6)}';

  // ─── Rides ─────────────────────────────────────────────────────────────────

  /// Reads the rides the dispatcher is currently offering this driver.
  ///
  /// Every ride comes back carrying a resolved `category` — see [_asRides].
  Future<List<Map<String, dynamic>>> getAvailableRides(String token) async {
    final body = await _get(
      url: Env.baseUrl + Env.getAvailableRides,
      token: token,
    );

    return _asRides(body["data"]);
  }

  Future<List<Map<String, dynamic>>> getActiveRide(String token) async {
    final body = await _get(url: Env.baseUrl + Env.getActiveRide, token: token);

    return _asRides(body["data"]);
  }

  /// Turns a `data` node into ride maps, with the ride's `category` guaranteed
  /// to be present and spelled the way the app reads it.
  ///
  /// A driver deciding on an offer needs to know whether it is a city trip, an
  /// intercity run or a parcel before anything else, and a build of the backend
  /// that omits `category` would otherwise leave every screen guessing. The
  /// value is only ever filled in when it is missing — a category the server
  /// did send is passed through untouched, unknown spellings included.
  static List<Map<String, dynamic>> _asRides(Object? data) {
    if (data is! List) return [];

    return data.whereType<Map>().map((entry) {
      final ride = Map<String, dynamic>.from(entry);
      final raw = ride['category']?.toString().trim() ?? '';
      if (raw.isEmpty) {
        final inferred = RideTypeInfo.categoryOf(ride);
        ride['category'] = inferred.name.toUpperCase();
        debugPrint(
          '[ApiService] Ride ${ride['rideId'] ?? ride['_id']} arrived without '
          'a category — treating it as ${ride['category']}',
        );
      }
      return ride;
    }).toList();
  }

  Future<List<Map<String, dynamic>>> getRideHistory(String token) async {
    final body = await _get(
      url: Env.baseUrl + Env.getRideHistory,
      token: token,
    );

    final data = body["data"];

    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }

    return [];
  }

  Future<List<Map<String, dynamic>>> getRideDetails(
    String token,
    String rideId,
  ) async {
    final body = await _get(
      url: Env.baseUrl + Env.getRideDetails.replaceFirst("{id}", rideId),
      token: token,
    );

    final data = body["data"];

    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }

    return [];
  }

  /// The finished trip, as the trip-completed screen shows it: `data[0]` of
  /// GET /api/drivers/ride-summary/{id}. Null when the server sends no ride.
  Future<Map<String, dynamic>?> getRideSummary(
    String token,
    String rideId,
  ) async {
    final body = await _get(
      url: Env.baseUrl + Env.getRideSummary.replaceFirst("{id}", rideId),
      token: token,
    );

    return _firstData(
      _requireSuccess(
        body,
        failureMessage: 'Could not load the trip summary. Please try again.',
      ),
    );
  }

  Future<Map<String, dynamic>?> getEarnings(String token) async {
    return await _get(url: Env.baseUrl + Env.getEarnings, token: token);
  }

  /// `data` of /earnings/daily — { date, summary, trips }.
  Future<Map<String, dynamic>?> getDailyEarnings(String token) async {
    final body = await _get(
      url: Env.baseUrl + Env.getDailyEarnings,
      token: token,
    );
    return _firstData(body);
  }

  /// `data` of /earnings/weekly — { weekStart, weekEnd, summary, comparison,
  /// dailyBreakdown }.
  Future<Map<String, dynamic>?> getWeeklyEarnings(String token) async {
    final body = await _get(
      url: Env.baseUrl + Env.getWeeklyEarnings,
      token: token,
    );
    return _firstData(body);
  }

  Future<Map<String, dynamic>?> getWallet(String token) async {
    final body = await _get(url: Env.baseUrl + Env.getWallet, token: token);

    return _firstData(body);
  }

  Future<List<Map<String, dynamic>>> getWalletTransactions(String token) async {
    final body = await _get(
      url: Env.baseUrl + Env.getWalletTransactions,
      token: token,
    );

    final data = body["data"];

    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }

    return [];
  }

  Future<void> arriveAtPickup({
    required String token,
    required String rideId,
  }) async {
    await _rideAction(
      token: token,
      path: Env.arriveAtPickup,
      body: {'rideId': rideId},
      failureMessage: 'Could not confirm your arrival. Please try again.',
    );
  }

  Future<void> acceptRide({
    required String token,
    required String rideId,
  }) async {
    await _rideAction(
      token: token,
      path: Env.acceptRide,
      body: {'rideId': rideId},
      failureMessage: 'Could not accept this ride. It may have been taken.',
    );
  }

  Future<void> rejectRide({
    required String token,
    required String rideId,
  }) async {
    await _rideAction(
      token: token,
      path: Env.rejectRide,
      body: {'rideId': rideId},
      failureMessage: 'Could not decline this ride. Please try again.',
    );
  }

  /// Cancels an accepted ride before the trip starts.
  ///
  /// [reason] is free text; see `DriverCancelReasons`. Returns the ride the
  /// server echoes back, or null when it reports success without one.
  ///
  /// A `success: true` that echoes any status other than CANCELLED is treated
  /// as a failure: the ride is still live, and sending the driver home would
  /// leave the rider waiting at the pickup.
  Future<Map<String, dynamic>?> cancelRide({
    required String token,
    required String rideId,
    required String reason,
  }) async {
    const failureMessage = 'Could not cancel this ride. Please try again.';
    final body = await _rideAction(
      token: token,
      path: Env.cancelRide,
      body: {'rideId': rideId, 'reason': reason},
      failureMessage: failureMessage,
    );

    final ride = _firstData(body);
    final status = ride?['status']?.toString().trim().toUpperCase() ?? '';
    if (status.isNotEmpty && status != 'CANCELLED') {
      throw const RequestFailedException(failureMessage);
    }
    return ride;
  }

  Future<void> startRide({
    required String token,
    required String rideId,
    required String otp,
  }) async {
    await _rideAction(
      token: token,
      path: Env.startRide,
      body: {'rideId': rideId, 'otp': otp},
      failureMessage: 'Could not start this ride. Please try again.',
    );
  }

  /// Ends the trip.
  ///
  /// Returns the completed ride the server echoes back, or null when it
  /// reports success without echoing one. A null here now means "ended, but
  /// nothing to render from" — never "failed", which [_rideAction] raises.
  Future<Map<String, dynamic>?> endRide({
    required String token,
    required String rideId,
  }) async {
    final body = await _rideAction(
      token: token,
      path: Env.completeRide,
      body: {"rideId": rideId},
      failureMessage: 'Could not end this ride. Please try again.',
    );

    return _firstData(body);
  }

  /// The single gate every ride-lifecycle action passes through.
  ///
  /// The backend answers a refused action with HTTP 200 and `success: false`,
  /// which `ApiResponseHandler` passes through untouched — so without this
  /// check each of the six callers above returned normally on failure and the
  /// screen advanced as if the trip had moved on. Modelled on [toggleOnline],
  /// which already validated its response this way.
  Future<Map<String, dynamic>> _rideAction({
    required String token,
    required String path,
    required Map<String, dynamic> body,
    required String failureMessage,
  }) async {
    final response = await _post(url: Env.baseUrl + path, token: token, body: body);

    // A 401 is turned into an empty body upstream, after the session-expired
    // dialog has already taken over the UI. Treating that as a completed
    // action is how a revoked session still marked a ride as started.
    if (response.isEmpty) {
      throw const SessionExpiredException();
    }

    if (response['success'] == false) {
      // The server's own wording first — it knows why it refused ("Ride
      // already assigned", "OTP does not match") far better than we can guess.
      throw RequestFailedException(
        response['message']?.toString().trim().isNotEmpty == true
            ? response['message'].toString().trim()
            : failureMessage,
      );
    }

    return response;
  }

  // ─── Subscriptions ─────────────────────────────────────────────────────────

  /// GET /api/drivers/subscription-packages — the plans on sale. A plan the
  /// backend marks inactive is left out.
  Future<List<SubscriptionPackage>> getSubscriptionPackages(
    String token,
  ) async {
    final body = _requireSuccess(
      await _get(url: Env.baseUrl + Env.subscriptionPackages, token: token),
      failureMessage: 'Could not load the plans. Please try again.',
    );
    return [
      for (final item in _maps(body['data']))
        SubscriptionPackage.fromJson(item),
    ].where((plan) => plan.id.isNotEmpty && plan.isActive).toList();
  }

  /// GET /api/drivers/subscription — the driver's current plan, or null when
  /// they have none.
  Future<DriverSubscription?> getActiveSubscription(String token) async {
    final body = _requireSuccess(
      await _get(url: Env.baseUrl + Env.activeSubscription, token: token),
      failureMessage: 'Could not load your plan. Please try again.',
    );
    final data = _firstData(body);
    return data == null ? null : DriverSubscription.fromJson(data);
  }

  /// GET /api/drivers/subscriptions/history — past and current plans.
  Future<List<DriverSubscription>> getSubscriptionHistory(String token) async {
    final body = _requireSuccess(
      await _get(url: Env.baseUrl + Env.subscriptionHistory, token: token),
      failureMessage: 'Could not load your plan history. Please try again.',
    );
    return [
      for (final item in _maps(body['data']))
        DriverSubscription.fromJson(item),
    ];
  }

  /// POST /api/drivers/subscriptions/subscribe. Wallet is the only payment
  /// method until online payment is integrated.
  Future<DriverSubscription?> subscribe({
    required String token,
    required String packageId,
    String paymentMethod = 'WALLET',
  }) async {
    final body = _requireSuccess(
      await _post(
        url: Env.baseUrl + Env.subscribe,
        token: token,
        body: {'packageId': packageId, 'paymentMethod': paymentMethod},
      ),
      failureMessage: 'Could not activate the plan. Please try again.',
    );
    final data = _firstData(body);
    return data == null ? null : DriverSubscription.fromJson(data);
  }

  /// POST /api/drivers/subscriptions/cancel — ends the current plan.
  Future<DriverSubscription?> cancelSubscription({
    required String token,
    required String reason,
  }) async {
    final body = _requireSuccess(
      await _post(
        url: Env.baseUrl + Env.cancelSubscription,
        token: token,
        body: {'reason': reason},
      ),
      failureMessage: 'Could not cancel the plan. Please try again.',
    );
    final data = _firstData(body);
    return data == null ? null : DriverSubscription.fromJson(data);
  }

  /// The maps in a `data` list; anything else in it is skipped.
  List<Map<String, dynamic>> _maps(Object? data) => data is List
      ? [
          for (final item in data)
            if (item is Map) Map<String, dynamic>.from(item),
        ]
      : const [];

  // ─── Payment ───────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> getPaymentQr({
    required String token,
    required String rideId,
  }) {
    return _get(
      url: Env.baseUrl + Env.getPaymentQr.replaceFirst("{id}", rideId),
      token: token,
    );
  }

  Future<void> updatePayment({
    required String token,
    required String rideId,
  }) async {
    await _put(
      url: Env.baseUrl + Env.updatePayment.replaceFirst("{id}", rideId),
      token: token,
      body: const {},
    );
  }

  // ─── Support tickets ───────────────────────────────────────────────────────
  // The driver is identified by the bearer token on every call — no driver id
  // is ever sent from the app.

  /// GET /api/drivers/support-categories
  Future<List<SupportCategory>> getSupportCategories(String token) async {
    final body = _supportBody(
      await _getWithStatus(
        url: '${Env.baseUrl}${Env.supportCategories}?userType=DRIVER',
        token: token,
      ),
    );

    final data = body['data'];
    if (data is! List) return [];

    return data
        .whereType<Map>()
        .map(
          (item) => SupportCategory.fromJson(Map<String, dynamic>.from(item)),
        )
        .where((category) => category.code.isNotEmpty && category.isActive)
        .toList();
  }

  /// POST /api/drivers/support-tickets
  Future<SupportTicket> createSupportTicket({
    required String token,
    required String category,
    required String subject,
    required String description,
    String? rideId,
  }) async {
    final trimmedRide = rideId?.trim() ?? '';

    final body = _supportBody(
      await _postWithStatus(
        url: Env.baseUrl + Env.supportTickets,
        token: token,
        body: {
          'subject': subject,
          'description': description,
          'category': category,
          if (trimmedRide.isNotEmpty) 'rideId': trimmedRide,
        },
      ),
    );

    final data = _firstData(body);
    if (data == null) {
      throw const RequestFailedException(
        'Your ticket could not be created. Please try again.',
      );
    }

    return SupportTicket.fromJson(data);
  }

  /// GET /api/drivers/support-tickets
  ///
  /// [status] filters server-side when the backend supports it; the caller
  /// filters again on what comes back, so an ignored parameter is harmless.
  Future<SupportTicketPage> getSupportTickets({
    required String token,
    int page = 1,
    int limit = 10,
    String? status,
  }) async {
    final query = <String, String>{
      'page': '$page',
      'limit': '$limit',
      if (status != null && status.isNotEmpty) 'status': status,
    };

    final body = _supportBody(
      await _getWithStatus(
        url: Uri.parse(
          Env.baseUrl + Env.supportTickets,
        ).replace(queryParameters: query).toString(),
        token: token,
      ),
    );

    return SupportTicketPage.fromJson(body, requestedPage: page);
  }

  /// GET /api/drivers/support-tickets/:ticketId
  Future<SupportTicket> getSupportTicket({
    required String token,
    required String ticketId,
  }) async {
    final body = _supportBody(
      await _getWithStatus(
        url:
            Env.baseUrl +
            Env.supportTicketDetails.replaceFirst(
              '{id}',
              Uri.encodeComponent(ticketId),
            ),
        token: token,
      ),
    );

    final data = _firstData(body);
    if (data == null) {
      throw const RequestFailedException('This support ticket is no longer available.');
    }

    return SupportTicket.fromJson(data);
  }

  /// POST /api/drivers/support-tickets/:ticketId/messages
  Future<void> addSupportTicketMessage({
    required String token,
    required String ticketId,
    required String message,
  }) async {
    _supportBody(
      await _postWithStatus(
        url:
            Env.baseUrl +
            Env.supportTicketMessages.replaceFirst(
              '{id}',
              Uri.encodeComponent(ticketId),
            ),
        token: token,
        body: {'message': message},
      ),
    );
  }

  // ─── Help & support ────────────────────────────────────────────────────────

  /// GET /api/driver/help-support
  ///
  /// Contact channels and the FAQ list. The token is sent when the driver is
  /// logged in, but the endpoint is not per-driver — nothing here depends on
  /// who is asking.
  Future<HelpSupportInfo> getHelpSupport({String? token}) async {
    final body = _supportBody(
      await _getWithStatus(url: Env.baseUrl + Env.helpSupport, token: token),
      forbidden: 'Help & support is not available for this account.',
      notFound: 'Help & support details are not available right now.',
    );

    final data = _firstData(body);
    if (data == null) {
      throw const RequestFailedException(
        'Help & support details are not available right now.',
      );
    }

    return HelpSupportInfo.fromJson(data);
  }

  Future<ApiResult> _getWithStatus({required String url, String? token}) {
    return ApiResponseHandler.handleWithStatus(
      http.get(Uri.parse(url), headers: headers(token)),
    );
  }

  Future<ApiResult> _postWithStatus({
    required String url,
    required Map<String, dynamic> body,
    String? token,
  }) {
    return ApiResponseHandler.handleWithStatus(
      http.post(
        Uri.parse(url),
        headers: headers(token),
        body: jsonEncode(body),
      ),
    );
  }

  /// Unwraps a support response, turning every failure into an [ApiException]
  /// carrying copy a driver can act on — never a status code or a stack trace.
  ///
  /// [forbidden] and [notFound] let a caller that is not fetching a ticket —
  /// help & support, for one — swap in wording that fits what it asked for.
  Map<String, dynamic> _supportBody(
    ApiResult result, {
    String forbidden = "You don't have access to this support ticket.",
    String notFound = 'This support ticket is no longer available.',
  }) {
    final body = result.body;
    final code = result.statusCode;
    final isHttpOk = code >= 200 && code < 300;

    if (isHttpOk && body['success'] != false) return body;

    final serverMessage = (body['message'] ?? body['error'])?.toString().trim();

    switch (code) {
      case 400:
      case 422:
        // Validation: the server's own wording is the useful one.
        throw RequestFailedException(
          serverMessage?.isNotEmpty == true
              ? serverMessage!
              : 'Please check the details and try again.',
        );
      case 401:
        throw const RequestFailedException(
          'Your session has expired. Please log in again.',
        );
      case 403:
        throw RequestFailedException(forbidden);
      case 404:
        throw RequestFailedException(notFound);
    }

    if (code >= 500) {
      throw const RequestFailedException(
        'Support is temporarily unavailable. Please try again in a moment.',
      );
    }

    throw RequestFailedException(
      serverMessage?.isNotEmpty == true
          ? serverMessage!
          : 'Something went wrong. Please try again.',
    );
  }

  // ─── Private helpers ───────────────────────────────────────────────────────

  List<Map<String, dynamic>> _dataList(http.Response response) {
    final body = _decode(response);
    _throwIfFailed(response, body);

    final data = body['data'];
    if (data is List) {
      return data
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    return [];
  }

  /// ✅ Safely decodes response body.
  /// Handles: Map response, List response (wraps in {data: [...]})
  Map<String, dynamic> _decode(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);

      // Normal case: API returns a Map
      if (decoded is Map<String, dynamic>) return decoded;

      // Edge case: API returns a bare List at root
      if (decoded is List) return {'data': decoded, 'success': true};

      // Unexpected type
      throw RequestFailedException(
        'Unexpected response format (${response.statusCode})',
      );
    } on RequestFailedException {
      rethrow;
    } on FormatException {
      // HTML error pages, plain text, etc.
      final text = response.body
          .replaceAll(RegExp(r'<[^>]*>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final preview = text.isEmpty
          ? 'Unexpected response'
          : text.length > 120
          ? '${text.substring(0, 120)}...'
          : text;
      throw RequestFailedException('Request failed (${response.statusCode}): $preview');
    }
  }

  /// ✅ Extracts first data item from List or Map response
  Map<String, dynamic>? _firstData(Map<String, dynamic> body) {
    final data = body['data'];

    if (data is List && data.isNotEmpty) {
      final first = data.first;
      if (first is Map<String, dynamic>) return first;
      if (first is Map) return Map<String, dynamic>.from(first);
    }

    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);

    return null;
  }

  void _throwIfFailed(http.Response response, Map<String, dynamic> body) {
    final isHttpOk = response.statusCode >= 200 && response.statusCode < 300;
    final isSuccess = body['success'] == true;

    if (isHttpOk && isSuccess) return;

    final message =
        body['message']?.toString() ??
        body['error']?.toString() ??
        'Request failed (${response.statusCode})';

    throw RequestFailedException(message);
  }

  MediaType _contentTypeFor(String fileName) {
    final ext = fileName.toLowerCase().split('.').last;
    switch (ext) {
      case 'jpg':
      case 'jpeg':
        return MediaType('image', 'jpeg');
      case 'png':
        return MediaType('image', 'png');
      case 'pdf':
        return MediaType('application', 'pdf');
      default:
        return MediaType('application', 'octet-stream');
    }
  }
}
