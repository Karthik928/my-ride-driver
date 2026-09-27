import 'picked_file.dart';

class AuthResult {
  final String id;
  final Map<String, dynamic> user;
  final String token;
  final bool isNewUser;
  final Map<String, dynamic>? driver;

  AuthResult({
    required this.id,
    required this.user,
    required this.token,
    required this.isNewUser,
    required this.driver,
  });

  factory AuthResult.fromJson(Map<String, dynamic> json) {
    return AuthResult(
      id: json['id']?.toString() ?? '',
      user: Map<String, dynamic>.from(json['user'] as Map? ?? {}),
      token: json['token']?.toString() ?? '',
      isNewUser: json['isNewUser'] == true,
      driver: json['driver'] is Map
          ? Map<String, dynamic>.from(json['driver'] as Map)
          : null,
    );
  }
}

/// Everything the driver fills in across the onboarding screens.
///
/// Registration is a single call now — POST /api/drivers/register — so each
/// screen only collects its part and hands the draft to the next one. The
/// review screen is what finally sends it.
class DriverRegistrationDraft {
  final String phone;
  final String token;

  // ── Step 1 — profile ──
  final String name;
  final String gender;
  final String email;
  final String cityId;
  final String cityName;

  // ── Step 2 — documents ──
  /// Keyed by the multipart field the API expects: license, aadhaar, rc,
  /// insurance, puc, vehicle_front_back.
  final Map<String, PickedFileInfo> documents;

  // ── Step 3 — vehicle ──
  final String vehicleTypeId;
  final String vehicleTypeName;
  final String vehicleNumber;
  final String modelName;
  final String modelColor;
  final bool acceptsParcel;
  final bool acceptsIntercity;

  /// MALE, FEMALE or BOTH.
  final String passengerPreference;

  // ── Step 4 — selfie ──
  final PickedFileInfo? selfie;

  const DriverRegistrationDraft({
    this.phone = '',
    this.token = '',
    this.name = '',
    this.gender = '',
    this.email = '',
    this.cityId = '',
    this.cityName = '',
    this.documents = const {},
    this.vehicleTypeId = '',
    this.vehicleTypeName = '',
    this.vehicleNumber = '',
    this.modelName = '',
    this.modelColor = '',
    this.acceptsParcel = false,
    this.acceptsIntercity = false,
    this.passengerPreference = '',
    this.selfie,
  });

  DriverRegistrationDraft copyWith({
    String? phone,
    String? token,
    String? name,
    String? gender,
    String? email,
    String? cityId,
    String? cityName,
    Map<String, PickedFileInfo>? documents,
    String? vehicleTypeId,
    String? vehicleTypeName,
    String? vehicleNumber,
    String? modelName,
    String? modelColor,
    bool? acceptsParcel,
    bool? acceptsIntercity,
    String? passengerPreference,
    PickedFileInfo? selfie,
  }) {
    return DriverRegistrationDraft(
      phone: phone ?? this.phone,
      token: token ?? this.token,
      name: name ?? this.name,
      gender: gender ?? this.gender,
      email: email ?? this.email,
      cityId: cityId ?? this.cityId,
      cityName: cityName ?? this.cityName,
      documents: documents ?? this.documents,
      vehicleTypeId: vehicleTypeId ?? this.vehicleTypeId,
      vehicleTypeName: vehicleTypeName ?? this.vehicleTypeName,
      vehicleNumber: vehicleNumber ?? this.vehicleNumber,
      modelName: modelName ?? this.modelName,
      modelColor: modelColor ?? this.modelColor,
      acceptsParcel: acceptsParcel ?? this.acceptsParcel,
      acceptsIntercity: acceptsIntercity ?? this.acceptsIntercity,
      passengerPreference: passengerPreference ?? this.passengerPreference,
      selfie: selfie ?? this.selfie,
    );
  }

  /// Every image the request carries, keyed by its multipart field name.
  ///
  /// The API takes the KYC selfie and the public avatar as two fields, but the
  /// driver is only asked to pose once: the same capture is sent as both. The
  /// selfie is the one that has to be taken live on the front camera, so it is
  /// the source — deriving it from a gallery-picked avatar would let a driver
  /// verify their identity with any photo on their phone. The avatar alone can
  /// be changed later from Edit Profile.
  Map<String, PickedFileInfo> get allFiles => {
    ...documents,
    'selfie': ?selfie,
    'profileImage': ?selfie,
  };

  /// Field names of everything still missing, in the order the driver
  /// filled the screens — used by the review screen to warn before submit.
  List<String> get missingFields => [
    if (name.isEmpty) 'full name',
    if (gender.isEmpty) 'gender',
    if (cityId.isEmpty) 'city',
    for (final field in kRegistrationDocumentFields)
      if (!documents.containsKey(field)) kRegistrationDocumentLabels[field]!,
    if (vehicleTypeId.isEmpty) 'vehicle type',
    if (vehicleNumber.isEmpty) 'vehicle number',
    if (modelName.isEmpty) 'vehicle model',
    if (modelColor.isEmpty) 'vehicle colour',
    if (passengerPreference.isEmpty) 'passenger preference',
    if (selfie == null) 'selfie',
  ];

  bool get isComplete => missingFields.isEmpty;
}

/// The document uploads POST /api/drivers/register expects, in the order
/// they are shown on the upload screen.
const List<String> kRegistrationDocumentFields = [
  'license',
  'aadhaar',
  'rc',
  'insurance',
  'puc',
  'vehicle_front_back',
];

const Map<String, String> kRegistrationDocumentLabels = {
  'license': 'Driving License',
  'aadhaar': 'Aadhaar Card',
  'rc': 'RC (Registration Certificate)',
  'insurance': 'Vehicle Insurance',
  'puc': 'PUC (Pollution Certificate)',
  'vehicle_front_back': 'Vehicle Photo (Front & Back)',
  // Not uploaded on the documents step, but named here so every multipart
  // field the registration call sends has one driver-facing label.
  'selfie': 'Selfie',
  'profileImage': 'Profile Photo',
};

class VehicleType {
  final String id;
  final String name;
  final int? capacity;

  const VehicleType({required this.id, required this.name, this.capacity});

  factory VehicleType.fromJson(Map<String, dynamic> json) {
    return VehicleType(
      id: json['_id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      capacity: json['capacity'] is int ? json['capacity'] as int : null,
    );
  }

  /// Bikes and autos are asked about parcel delivery; everything else is
  /// treated as a four wheeler and asked about intercity rides instead.
  /// The API only sends a display name, so the class is read off that.
  bool get isTwoOrThreeWheeler {
    final value = name.toLowerCase();
    return value.contains('bike') ||
        value.contains('auto') ||
        value.contains('scooter') ||
        value.contains('moto') ||
        value.contains('rickshaw') ||
        (capacity != null && capacity! <= 3);
  }
}

class CityOption {
  final String id;
  final String name;

  const CityOption({required this.id, required this.name});

  factory CityOption.fromJson(Map<String, dynamic> json) {
    return CityOption(
      id: json['_id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
    );
  }
}

/// The registration currently in progress.
///
/// The wizard screens hand the draft forward through route arguments, but a
/// driver who steps back to an earlier screen and walks forward again would
/// otherwise carry a stale copy and lose everything the later screens had
/// collected. Each screen merges onto this holder before saving its own part.
class DriverRegistrationSession {
  DriverRegistrationSession._();

  static DriverRegistrationDraft? draft;

  static void clear() => draft = null;
}
