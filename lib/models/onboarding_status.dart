/// Parsed `GET /api/drivers/onboarding/status` payload (`data[0]`).
///
/// ```
/// { overallStatus, isSetupComplete,
///   step1_profile: { isCompleted, data },
///   step2_documents: { isCompleted, documents: [ { documentType, status, files } ] },
///   step3_vehicle: { isCompleted, data },
///   step4_selfie: { isCompleted, data: { status, files } } }
/// ```
class OnboardingStatus {
  final String overallStatus;
  final bool isSetupComplete;
  final bool profileCompleted;
  final bool documentsCompleted;
  final bool vehicleCompleted;
  final List<OnboardingDocument> documents;
  final String selfieStatus;

  const OnboardingStatus({
    required this.overallStatus,
    required this.isSetupComplete,
    required this.profileCompleted,
    required this.documentsCompleted,
    required this.vehicleCompleted,
    required this.documents,
    required this.selfieStatus,
  });

  factory OnboardingStatus.fromJson(Map<String, dynamic> json) {
    final documentsStep = _mapOf(json['step2_documents']);
    final documentList = documentsStep['documents'];

    return OnboardingStatus(
      // Older builds of the API returned a flat `status`.
      overallStatus: (json['overallStatus'] ?? json['status'] ?? '')
          .toString()
          .toUpperCase(),
      isSetupComplete: json['isSetupComplete'] == true,
      profileCompleted: _mapOf(json['step1_profile'])['isCompleted'] == true,
      documentsCompleted: documentsStep['isCompleted'] == true,
      vehicleCompleted: _mapOf(json['step3_vehicle'])['isCompleted'] == true,
      documents: documentList is List
          ? documentList
                .whereType<Map>()
                .map((doc) => OnboardingDocument.fromJson(_mapOf(doc)))
                .toList()
          : const [],
      selfieStatus:
          _mapOf(
            _mapOf(json['step4_selfie'])['data'],
          )['status']?.toString().toUpperCase() ??
          '',
    );
  }

  List<OnboardingDocument> get rejectedDocuments =>
      documents.where((doc) => doc.isRejected).toList();

  bool get isSelfieRejected => selfieStatus == 'REJECTED';

  /// True when rejected documents are the only thing holding the driver back —
  /// the case where a targeted re-upload is enough to get back in review.
  bool get onlyDocumentsRejected =>
      rejectedDocuments.isNotEmpty && !isSelfieRejected;
}

class OnboardingDocument {
  /// The multipart field name the API uses: LICENSE, RC, PAN, AADHAAR,
  /// VEHICLE_FRONT_BACK.
  final String documentType;
  final String status;
  final List<String> fileUrls;

  /// Admin note explaining the rejection, when the API sends one.
  final String remarks;

  const OnboardingDocument({
    required this.documentType,
    required this.status,
    required this.fileUrls,
    required this.remarks,
  });

  factory OnboardingDocument.fromJson(Map<String, dynamic> json) {
    final files = json['files'];

    return OnboardingDocument(
      documentType: json['documentType']?.toString().toUpperCase() ?? '',
      status: json['status']?.toString().toUpperCase() ?? '',
      fileUrls: files is List
          ? files
                .whereType<Map>()
                .map((file) => file['url']?.toString() ?? '')
                .where((url) => url.isNotEmpty)
                .toList()
          : const [],
      remarks:
          (json['remarks'] ??
                  json['reason'] ??
                  json['rejectionReason'] ??
                  json['comment'] ??
                  '')
              .toString()
              .trim(),
    );
  }

  bool get isRejected => status == 'REJECTED' || status == 'DECLINED';

  bool get isApproved => status == 'APPROVED';

  /// Driver-facing name for [documentType].
  String get label {
    switch (documentType) {
      case 'LICENSE':
        return 'Driving License';
      case 'RC':
        return 'RC (Registration Certificate)';
      case 'PAN':
        return 'PAN Card';
      case 'AADHAR':
      case 'AADHAAR':
        return 'Aadhaar Card';
      case 'INSURANCE':
        return 'Vehicle Insurance';
      case 'PUC':
        return 'PUC (Pollution Certificate)';
      case 'VEHICLE_FRONT_BACK':
        return 'Vehicle Photos (Front & Back)';
      default:
        return documentType.replaceAll('_', ' ');
    }
  }

  /// Vehicle photos are a set; every other document is a single image.
  bool get allowsMultipleFiles => documentType == 'VEHICLE_FRONT_BACK';
}

Map<String, dynamic> _mapOf(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};
