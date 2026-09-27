import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../constants/app_colors.dart';
import '../constants/app_routes.dart';
import '../models/auth_models.dart';
import '../models/picked_file.dart';
import '../core/api_exception.dart';
import '../core/route_history_observer.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';

/// Registration step 5 — everything the driver entered, shown once before it
/// is sent.
///
/// This is the only screen that talks to the registration API: one
/// POST /api/drivers/register carrying the profile, the vehicle, the six
/// documents and the selfie.
class ReviewSubmitScreen extends StatefulWidget {
  const ReviewSubmitScreen({super.key});

  @override
  State<ReviewSubmitScreen> createState() => _ReviewSubmitScreenState();
}

class _ReviewSubmitScreenState extends State<ReviewSubmitScreen> {
  final ApiService apiService = ApiService();

  bool isLoading = false;
  bool agreed = false;
  bool _agreeTouched = false;
  bool _restoredDraft = false;

  DriverRegistrationDraft? draft;

  /// Thumbnails for every picked image, keyed by its multipart field.
  final Map<String, Uint8List> _previews = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_restoredDraft) return;
    _restoredDraft = true;

    final args = ModalRoute.of(context)?.settings.arguments as Map?;
    final incoming = args?['draft'] ?? DriverRegistrationSession.draft;
    if (incoming is! DriverRegistrationDraft) return;

    draft = incoming;
    incoming.allFiles.forEach(_loadPreview);
  }

  /// Called from [didChangeDependencies], before the first build — bytes
  /// already in hand are assigned directly, without a setState the framework
  /// would reject at that point.
  void _loadPreview(String field, PickedFileInfo file) {
    final bytes = file.bytes;
    if (bytes != null) {
      _previews[field] = bytes;
      return;
    }
    if (kIsWeb || file.path.isEmpty) return;

    _readPreview(field, file.path);
  }

  Future<void> _readPreview(String field, String path) async {
    try {
      final loaded = await XFile(path).readAsBytes();
      if (!mounted) return;
      setState(() => _previews[field] = loaded);
    } catch (error) {
      debugPrint('Preview failed for $field: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = this.draft;
    final missing = draft?.missingFields ?? const ['every detail'];

    return Scaffold(
      backgroundColor: const Color(0xFFF5F6FA),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
          color: const Color(0xFF111827),
          onPressed: isLoading ? null : () => Navigator.pop(context),
        ),
        title: const Text(
          'Review & Submit',
          style: TextStyle(
            color: Color(0xFF111827),
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        centerTitle: true,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(color: const Color(0xFFE5E7EB), height: 1),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 24,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Step indicator (final step, all done) ──
                    const _StepIndicator(current: 5, total: 5),
                    const SizedBox(height: 24),

                    const Text(
                      'Review & Submit',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF111827),
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Double-check everything before sending for verification',
                      style: TextStyle(
                        color: Color(0xFF6B7280),
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),

                    const SizedBox(height: 20),

                    _ProfileSummaryCard(
                      draft: draft,
                      photo: _previews['profileImage'],
                    ),

                    const SizedBox(height: 18),

                    if (missing.isNotEmpty) ...[
                      _IncompleteWarningBanner(missing: missing),
                      const SizedBox(height: 18),
                    ],

                    // ── Personal details ──
                    _SectionHeader(
                      icon: Icons.person_outline_rounded,
                      label: 'Personal Details',
                      onEdit: isLoading
                          ? null
                          : () => _editStep(AppRoutes.profileBasic),
                    ),
                    const SizedBox(height: 10),
                    _DetailsCard(
                      fields: [
                        _ReviewField(
                          label: 'Full Name',
                          value: _orDash(draft?.name),
                        ),
                        _ReviewField(
                          label: 'Mobile Number',
                          value: draft?.phone.isNotEmpty == true
                              ? '+91 ${draft!.phone}'
                              : '-',
                        ),
                        _ReviewField(
                          label: 'Gender',
                          value: _titleCase(draft?.gender),
                        ),
                        _ReviewField(
                          label: 'City',
                          value: _orDash(draft?.cityName),
                        ),
                        // An address-length value of its own: pairing it into a
                        // half-width cell is what forced the ellipsis.
                        _ReviewField(
                          label: 'Email',
                          value: draft?.email.isNotEmpty == true
                              ? draft!.email
                              : 'Not provided',
                          isMuted: draft?.email.isEmpty ?? true,
                          fullWidth: true,
                        ),
                      ],
                    ),

                    const SizedBox(height: 20),

                    // ── Vehicle details ──
                    _SectionHeader(
                      icon: Icons.directions_car_rounded,
                      label: 'Vehicle Details',
                      onEdit: isLoading
                          ? null
                          : () => _editStep(AppRoutes.vehicleDetails),
                    ),
                    const SizedBox(height: 10),
                    _DetailsCard(
                      fields: [
                        _ReviewField(
                          label: 'Vehicle Type',
                          value: _orDash(draft?.vehicleTypeName),
                        ),
                        _ReviewField(
                          label: 'Registration Number',
                          value: _orDash(draft?.vehicleNumber),
                          isMono: true,
                        ),
                        _ReviewField(
                          label: 'Vehicle Model',
                          value: _orDash(draft?.modelName),
                        ),
                        _ReviewField(
                          label: 'Vehicle Color',
                          value: _orDash(draft?.modelColor),
                          colorDot: draft?.modelColor,
                        ),
                        _ReviewField(
                          label: 'Parcel Delivery',
                          value: draft?.acceptsParcel == true ? 'Yes' : 'No',
                        ),
                        _ReviewField(
                          label: 'Intercity Rides',
                          value: draft?.acceptsIntercity == true ? 'Yes' : 'No',
                        ),
                        _ReviewField(
                          label: 'Passenger Preference',
                          value: _passengerLabel(draft?.passengerPreference),
                          fullWidth: true,
                        ),
                      ],
                    ),

                    const SizedBox(height: 20),

                    // ── Documents ──
                    _SectionHeader(
                      icon: Icons.folder_outlined,
                      label: 'Documents',
                      onEdit: isLoading
                          ? null
                          : () => _editStep(AppRoutes.uploadDocuments),
                    ),
                    const SizedBox(height: 10),
                    _DocumentsSummaryCard(draft: draft, previews: _previews),

                    const SizedBox(height: 20),

                    // ── Selfie ──
                    _SectionHeader(
                      icon: Icons.face_retouching_natural_rounded,
                      label: 'Self Verification',
                      onEdit: isLoading
                          ? null
                          : () => _editStep(AppRoutes.selfVerification),
                    ),
                    const SizedBox(height: 10),
                    _SelfieCard(
                      selfie: draft?.selfie,
                      preview: _previews['selfie'],
                    ),

                    const SizedBox(height: 20),

                    _TermsCard(
                      agreed: agreed,
                      showError: _agreeTouched && !agreed,
                      onChanged: (v) => setState(() => agreed = v),
                      onViewTerms: _showTermsAndConditions,
                    ),

                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),

            // ── Sticky submit button ──
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              decoration: BoxDecoration(
                color: Colors.white,
                border: const Border(top: BorderSide(color: Color(0xFFE5E7EB))),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: .06),
                    blurRadius: 16,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isLoading)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 10),
                      child: Column(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.all(Radius.circular(4)),
                            child: LinearProgressIndicator(
                              backgroundColor: Color(0xFFE5E7EB),
                              valueColor: AlwaysStoppedAnimation<Color>(
                                AppColors.primary,
                              ),
                              minHeight: 5,
                            ),
                          ),
                          SizedBox(height: 6),
                          Text(
                            'Uploading your details and documents...',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFF6B7280),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  SizedBox(
                    width: double.infinity,
                    height: 56,
                    child: ElevatedButton(
                      onPressed: isLoading ? null : _submit,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: AppColors.primary.withValues(
                          alpha: .5,
                        ),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      // Scales the label down on a narrow phone rather than
                      // letting the icon and text overrun the button.
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: isLoading
                            ? const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  ),
                                  SizedBox(width: 12),
                                  Text(
                                    'Submitting...',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              )
                            : const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.verified_user_rounded, size: 18),
                                  SizedBox(width: 8),
                                  Text(
                                    'Submit for Verification',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Helpers ───────────────────────────────────────────────────────────────

  /// Opens one of the wizard screens so the driver can change what they
  /// entered. Every screen re-reads the live draft, so nothing is lost either
  /// way.
  ///
  /// On the registration path all four steps are still behind this one, so it
  /// steps back to the target. The stack is checked first because it is not
  /// guaranteed: this screen is a named route, so nothing stops it being
  /// reached from somewhere shallower, and popUntil given a name that is not
  /// on the stack pops every route hunting for it — the last one included,
  /// which leaves the app on an empty navigator.
  void _editStep(String routeName) {
    if (RouteHistoryObserver.instance.contains(routeName)) {
      Navigator.popUntil(context, ModalRoute.withName(routeName));
      return;
    }

    // Not behind us: open it on top, leaving this screen underneath so Back
    // comes straight back to the review.
    final draft = this.draft;
    Navigator.pushNamed(
      context,
      routeName,
      arguments: draft == null ? null : {'draft': draft},
    );
  }

  String _orDash(String? value) =>
      (value == null || value.trim().isEmpty) ? '-' : value;

  String _titleCase(String? value) {
    if (value == null || value.isEmpty) return '-';
    final lower = value.toLowerCase();
    return '${lower[0].toUpperCase()}${lower.substring(1)}';
  }

  String _passengerLabel(String? value) {
    switch (value) {
      case 'BOTH':
        return 'All passengers';
      case 'MALE':
        return 'Male only';
      case 'FEMALE':
        return 'Female only';
      default:
        return '-';
    }
  }

  Future<void> _showTermsAndConditions() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (context) {
        return SafeArea(
          child: FractionallySizedBox(
            heightFactor: .83,
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  height: 4,
                  width: 46,
                  decoration: BoxDecoration(
                    color: const Color(0xFFD1D5DB),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 20, 22, 14),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.description_rounded,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          "Driver Terms & Conditions",
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF111827),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _termsSection(
                          "1. Driver Eligibility",
                          "You confirm that you hold a valid driving licence, "
                              "own or are authorised to use the registered "
                              "vehicle, and provide complete and accurate "
                              "profile and document information.",
                        ),
                        _termsSection(
                          "2. Document Verification",
                          "Your profile, vehicle and submitted documents may "
                              "be reviewed before activation. False, expired "
                              "or misleading documents may result in rejection "
                              "or suspension of your account.",
                        ),
                        _termsSection(
                          "3. Ride Conduct & Safety",
                          "You agree to follow traffic laws, maintain a safe "
                              "vehicle, treat riders respectfully, and never "
                              "drive under the influence or while unsafe to "
                              "operate a vehicle.",
                        ),
                        _termsSection(
                          "4. Fares, Earnings & Wallet",
                          "Ride fares and applicable commission or adjustments "
                              "are shown in the app. Your wallet and earnings "
                              "records are based on completed ride and payment "
                              "transactions.",
                        ),
                        _termsSection(
                          "5. Location & Personal Data",
                          "The app may use your profile details, uploaded "
                              "documents and location while providing driver "
                              "services, including matching, ride tracking, "
                              "safety and support.",
                        ),
                        _termsSection(
                          "6. Account Action",
                          "Your access may be restricted or suspended for "
                              "fraud, unsafe conduct, invalid documents, rider "
                              "abuse or violation of these terms.",
                        ),
                        const Text(
                          "By selecting I Agree, you confirm that you have "
                          "read and accepted these Driver Terms & Conditions.",
                          style: TextStyle(
                            color: Color(0xFF374151),
                            fontWeight: FontWeight.w700,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
                  child: SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: ElevatedButton(
                      onPressed: () {
                        setState(() {
                          agreed = true;
                          _agreeTouched = true;
                        });
                        Navigator.pop(context);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: const Text(
                        "I Agree",
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _termsSection(String title, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Color(0xFF111827),
              fontWeight: FontWeight.w900,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            text,
            style: const TextStyle(
              color: Color(0xFF4B5563),
              height: 1.45,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  // ─── Submit ────────────────────────────────────────────────────────────────

  Future<void> _submit() async {
    if (isLoading) return;

    final draft = this.draft;
    if (draft == null) {
      _showMessage('Your details are missing. Please start again.');
      return;
    }

    setState(() => _agreeTouched = true);

    final missing = draft.missingFields;
    if (missing.isNotEmpty) {
      _showMessage(
        'Missing: ${missing.join(", ")}. Please go back and complete these steps.',
      );
      return;
    }

    if (!agreed) {
      _showMessage('Please accept the terms & conditions to continue.');
      return;
    }

    final token = draft.token.isNotEmpty
        ? draft.token
        : (ApiService.authToken ?? '');
    if (token.isEmpty) {
      _showMessage('Session expired. Please log in again.');
      return;
    }

    setState(() => isLoading = true);

    try {
      await apiService.registerDriver(
        token: token,
        name: draft.name,
        gender: draft.gender,
        email: draft.email,
        cityId: draft.cityId,
        vehicleTypeId: draft.vehicleTypeId,
        vehicleNumber: draft.vehicleNumber,
        modelName: draft.modelName,
        modelColor: draft.modelColor,
        acceptsParcel: draft.acceptsParcel,
        acceptsIntercity: draft.acceptsIntercity,
        passengerPreference: draft.passengerPreference,
        submitForReview: true,
        files: draft.allFiles,
      );

      // Registration is done but the driver still needs approval. Storage
      // failures must not block the hand-off to the pending screen.
      try {
        await Future.wait([
          StorageService.saveIsProfileComplete(true),
          StorageService.saveIsLoggedIn(false),
          StorageService.saveDriverStatus('PENDING'),
        ]).timeout(const Duration(seconds: 3));
      } catch (error) {
        debugPrint('Failed to persist registration state: $error');
      }

      DriverRegistrationSession.clear();

      if (!mounted) return;

      Navigator.pushNamedAndRemoveUntil(
        context,
        AppRoutes.verificationPending,
        (route) => false,
        arguments: {'token': token},
      );
    } on ApiException catch (error) {
      _showMessage(error.message);
    } catch (error, stackTrace) {
      debugPrint('Driver registration failed: $error\n$stackTrace');
      _showMessage('Submission failed. Please check your connection and retry.');
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
  }
}

// ─── Profile summary card with avatar ─────────────────────────────────────────

class _ProfileSummaryCard extends StatelessWidget {
  final DriverRegistrationDraft? draft;
  final Uint8List? photo;

  const _ProfileSummaryCard({required this.draft, required this.photo});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.primary, AppColors.primary.withValues(alpha: .82)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: .25),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: .15),
              border: Border.all(
                color: Colors.white.withValues(alpha: .6),
                width: 2,
              ),
            ),
            child: ClipOval(
              child: photo != null
                  ? Image.memory(photo!, fit: BoxFit.cover)
                  : const Icon(
                      Icons.person_rounded,
                      color: Colors.white,
                      size: 32,
                    ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  draft?.name.isNotEmpty == true ? draft!.name : 'Your Name',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                    fontSize: 17,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Text(
                  'Ready for final review',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: .9),
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
          const Icon(
            Icons.verified_user_rounded,
            color: Colors.white,
            size: 30,
          ),
        ],
      ),
    );
  }
}

// ─── Incomplete warning banner ─────────────────────────────────────────────────

class _IncompleteWarningBanner extends StatelessWidget {
  final List<String> missing;

  const _IncompleteWarningBanner({required this.missing});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFECACA)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: Color(0xFFEF4444),
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Still missing: ${missing.join(", ")}. Go back and finish these before submitting.',
              style: const TextStyle(
                color: Color(0xFFB91C1C),
                fontWeight: FontWeight.w600,
                fontSize: 12.5,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Documents summary card ────────────────────────────────────────────────────

class _DocumentsSummaryCard extends StatelessWidget {
  final DriverRegistrationDraft? draft;
  final Map<String, Uint8List> previews;

  const _DocumentsSummaryCard({required this.draft, required this.previews});

  @override
  Widget build(BuildContext context) {
    final documents = draft?.documents ?? const <String, PickedFileInfo>{};

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: documents.length == kRegistrationDocumentFields.length
              ? const Color(0xFFE5E7EB)
              : const Color(0xFFFECACA),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .04),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        children: [
          for (final field in kRegistrationDocumentFields) ...[
            _DocumentPreviewRow(
              label: kRegistrationDocumentLabels[field] ?? field,
              file: documents[field],
              preview: previews[field],
            ),
            if (field != kRegistrationDocumentFields.last)
              const Divider(height: 18, color: Color(0xFFF3F4F6)),
          ],
        ],
      ),
    );
  }
}

class _DocumentPreviewRow extends StatelessWidget {
  final String label;
  final PickedFileInfo? file;
  final Uint8List? preview;

  const _DocumentPreviewRow({
    required this.label,
    required this.file,
    required this.preview,
  });

  @override
  Widget build(BuildContext context) {
    final uploaded = file != null;

    return Row(
      children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: const Color(0xFFF3F4F6),
            borderRadius: BorderRadius.circular(10),
          ),
          clipBehavior: Clip.antiAlias,
          child: preview != null
              ? Image.memory(preview!, fit: BoxFit.cover)
              : Icon(
                  uploaded
                      ? Icons.image_outlined
                      : Icons.error_outline_rounded,
                  size: 20,
                  color: uploaded
                      ? const Color(0xFF9CA3AF)
                      : const Color(0xFFEF4444),
                ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF111827),
                ),
              ),
              const SizedBox(height: 2),
              // The picker hands back names like
              // "image_picker_A1B2C3D4-....jpg", which tell the driver nothing
              // and blow the row out to two lines. The thumbnail beside it is
              // the real confirmation of what was picked.
              Text(
                uploaded ? 'Ready to upload' : 'Not uploaded',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: uploaded
                      ? const Color(0xFF6B7280)
                      : const Color(0xFFB91C1C),
                ),
              ),
            ],
          ),
        ),
        Icon(
          uploaded ? Icons.check_circle_rounded : Icons.cancel_rounded,
          size: 18,
          color: uploaded ? const Color(0xFF059669) : const Color(0xFFEF4444),
        ),
      ],
    );
  }
}

// ─── Selfie card ──────────────────────────────────────────────────────────────

class _SelfieCard extends StatelessWidget {
  final PickedFileInfo? selfie;
  final Uint8List? preview;

  const _SelfieCard({required this.selfie, required this.preview});

  @override
  Widget build(BuildContext context) {
    final captured = selfie != null;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: captured ? const Color(0xFFE5E7EB) : const Color(0xFFFECACA),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .04),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: const BoxDecoration(
              color: Color(0xFFF3F4F6),
              shape: BoxShape.circle,
            ),
            clipBehavior: Clip.antiAlias,
            child: preview != null
                ? Image.memory(preview!, fit: BoxFit.cover)
                : Icon(
                    captured ? Icons.person_rounded : Icons.no_photography_outlined,
                    size: 24,
                    color: captured
                        ? const Color(0xFF9CA3AF)
                        : const Color(0xFFEF4444),
                  ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              captured
                  ? 'Selfie captured — also used as your profile photo'
                  : 'No selfie captured yet',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: captured
                    ? const Color(0xFF374151)
                    : const Color(0xFFB91C1C),
              ),
            ),
          ),
          Icon(
            captured ? Icons.check_circle_rounded : Icons.cancel_rounded,
            size: 18,
            color: captured ? const Color(0xFF059669) : const Color(0xFFEF4444),
          ),
        ],
      ),
    );
  }
}

// ─── Terms & conditions card ───────────────────────────────────────────────────

class _TermsCard extends StatelessWidget {
  final bool agreed;
  final bool showError;
  final ValueChanged<bool> onChanged;
  final VoidCallback onViewTerms;

  const _TermsCard({
    required this.agreed,
    required this.showError,
    required this.onChanged,
    required this.onViewTerms,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: showError ? const Color(0xFFEF4444) : const Color(0xFFE5E7EB),
          width: showError ? 1.4 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .04),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Transform.scale(
                scale: 1.05,
                child: Checkbox(
                  value: agreed,
                  activeColor: AppColors.primary,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                  onChanged: (value) => onChanged(value == true),
                ),
              ),
              Expanded(
                child: GestureDetector(
                  onTap: () => onChanged(!agreed),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text(
                        'I agree to the ',
                        style: TextStyle(
                          color: Color(0xFF111827),
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ),
                      ),
                      InkWell(
                        onTap: onViewTerms,
                        child: const Text(
                          'terms & conditions',
                          style: TextStyle(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w800,
                            fontSize: 13.5,
                            decoration: TextDecoration.underline,
                            decorationColor: AppColors.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (showError)
            const Padding(
              padding: EdgeInsets.only(left: 12, top: 2),
              child: Row(
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    size: 13,
                    color: Color(0xFFEF4444),
                  ),
                  SizedBox(width: 4),
                  Text(
                    'You must accept the terms to continue',
                    style: TextStyle(
                      fontSize: 12,
                      color: Color(0xFFEF4444),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ─── Details card ─────────────────────────────────────────────────────────────

/// One label/value pair on a review card.
class _ReviewField {
  final String label;
  final String value;

  /// Takes a row to itself. For values that are long by nature — an email, a
  /// full preference sentence — which is what a half-width cell truncates.
  final bool fullWidth;

  final bool isMono;
  final bool isMuted;
  final String? colorDot;

  const _ReviewField({
    required this.label,
    required this.value,
    this.fullWidth = false,
    this.isMono = false,
    this.isMuted = false,
    this.colorDot,
  });
}

/// Review card laid out as a grid of stacked label/value cells.
///
/// The earlier layout put the label and value on one line with the value
/// right-aligned, which gave a value like an email address roughly a third of
/// the card to sit in: it wrapped to two lines, and every card ended up a
/// different height. Stacking the pair hands the value the full width of its
/// cell, so each one fits on a single line and every row is the same height.
class _DetailsCard extends StatelessWidget {
  final List<_ReviewField> fields;

  const _DetailsCard({required this.fields});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .04),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Two columns need roughly 130dp each to hold a value like
          // "Bajaj Compact 4S". Below that the card goes single-column rather
          // than ellipsing everything.
          final singleColumn = constraints.maxWidth < 300;
          return Column(children: _rows(singleColumn));
        },
      ),
    );
  }

  List<Widget> _rows(bool singleColumn) {
    final grouped = <List<_ReviewField>>[];
    final pending = <_ReviewField>[];

    void flush() {
      if (pending.isEmpty) return;
      grouped.add(List.of(pending));
      pending.clear();
    }

    for (final field in fields) {
      if (field.fullWidth || singleColumn) {
        flush();
        grouped.add([field]);
        continue;
      }
      pending.add(field);
      if (pending.length == 2) flush();
    }
    flush();

    final rows = <Widget>[];
    for (var i = 0; i < grouped.length; i++) {
      final pair = grouped[i];
      rows.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _ReviewCell(field: pair.first)),
              if (pair.length > 1) ...[
                const SizedBox(width: 14),
                Expanded(child: _ReviewCell(field: pair[1])),
              ] else if (!pair.first.fullWidth) ...[
                // Keeps a lone cell in the left column instead of letting it
                // stretch across and look like a different kind of row.
                const SizedBox(width: 14),
                const Expanded(child: SizedBox.shrink()),
              ],
            ],
          ),
        ),
      );

      if (i < grouped.length - 1) {
        rows.add(const Divider(height: 1, color: Color(0xFFF3F4F6)));
      }
    }

    return rows;
  }
}

class _ReviewCell extends StatelessWidget {
  final _ReviewField field;

  const _ReviewCell({required this.field});

  @override
  Widget build(BuildContext context) {
    final dot = field.colorDot == null ? null : _namedColor(field.colorDot!);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          field.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xFF6B7280),
            fontWeight: FontWeight.w600,
            fontSize: 11.5,
            letterSpacing: 0.1,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            if (dot != null) ...[
              Container(
                width: 11,
                height: 11,
                margin: const EdgeInsets.only(right: 6),
                decoration: BoxDecoration(
                  color: dot,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.black.withValues(alpha: .12),
                  ),
                ),
              ),
            ],
            Expanded(
              child: Text(
                field.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                  fontFamily: field.isMono ? 'monospace' : null,
                  letterSpacing: field.isMono ? 0.3 : 0,
                  color: field.isMuted
                      ? const Color(0xFF9CA3AF)
                      : const Color(0xFF111827),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Color? _namedColor(String name) {
    const map = {
      'white': Color(0xFFFFFFFF),
      'black': Color(0xFF000000),
      'silver': Color(0xFFC0C0C0),
      'grey': Color(0xFF808080),
      'gray': Color(0xFF808080),
      'red': Color(0xFFEF4444),
      'blue': Color(0xFF3B82F6),
      'gold': Color(0xFFFFD700),
      'yellow': Color(0xFFFBBF24),
      'yellow-black': Color(0xFFFBBF24),
      'yellow-green': Color(0xFFBEF264),
      'green': Color(0xFF22C55E),
      'orange': Color(0xFFF97316),
      'brown': Color(0xFF92400E),
      'maroon': Color(0xFF7F1D1D),
      'beige': Color(0xFFF5F5DC),
      'cream': Color(0xFFFFFDD0),
    };
    return map[name.trim().toLowerCase()];
  }
}

// ─── Step indicator ───────────────────────────────────────────────────────────

class _StepIndicator extends StatelessWidget {
  final int current;
  final int total;

  const _StepIndicator({required this.current, required this.total});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: List.generate(total, (index) {
        final stepNum = index + 1;
        final isActive = stepNum == current;
        final isDone = stepNum < current;

        return Expanded(
          child: Row(
            children: [
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  height: 4,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    color: isDone || isActive
                        ? AppColors.primary
                        : const Color(0xFFE5E7EB),
                  ),
                ),
              ),
              if (index < total - 1) const SizedBox(width: 4),
            ],
          ),
        );
      }),
    );
  }
}

// ─── Section header ───────────────────────────────────────────────────────────

class _SectionHeader extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onEdit;

  const _SectionHeader({
    required this.icon,
    required this.label,
    this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: AppColors.primary),
        const SizedBox(width: 7),
        // Expanded rather than a Spacer: the label has to be the part that
        // gives way when a long section name meets the Edit button.
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: Color(0xFF374151),
              letterSpacing: 0.1,
            ),
          ),
        ),
        if (onEdit != null)
          TextButton.icon(
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined, size: 14),
            label: const Text('Edit'),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.navyLight,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    );
  }
}
