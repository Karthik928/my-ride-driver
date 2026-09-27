import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../constants/app_colors.dart';
import '../constants/app_routes.dart';
import '../models/auth_models.dart';
import '../models/picked_file.dart';
import '../core/api_exception.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../widgets/onboarding_ui.dart';

/// Registration step 4 — the selfie.
///
/// During registration the photo is only held in the draft; the review screen
/// sends it with everything else. Reached without a draft — the "retake
/// selfie" action on the verification screen — it still posts the selfie on
/// its own to /api/drivers/onboarding/submit.
class SelfVerificationScreen extends StatefulWidget {
  const SelfVerificationScreen({super.key});

  @override
  State<SelfVerificationScreen> createState() => _SelfVerificationScreenState();
}

class _SelfVerificationScreenState extends State<SelfVerificationScreen> {
  final ApiService apiService = ApiService();
  final ImagePicker _picker = ImagePicker();

  String? _selfiePath;
  String? _selfieName;
  Uint8List? _selfieBytes;

  bool isCapturing = false;
  bool isSubmitting = false;
  bool _restoredDraft = false;

  /// Null when the screen was opened for a standalone selfie retake.
  DriverRegistrationDraft? _draft;

  bool get _hasSelfie => _selfieBytes != null;

  bool get _isRegistration => _draft != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_restoredDraft) return;
    _restoredDraft = true;

    final args = ModalRoute.of(context)?.settings.arguments as Map?;
    final incoming = args?['draft'];

    // A selfie retake is opened from the verification screen with nothing but
    // a token; registration always hands over a draft.
    final existing = incoming is DriverRegistrationDraft
        ? incoming
        : (args?.containsKey('token') == true
              ? null
              : DriverRegistrationSession.draft);

    if (existing is! DriverRegistrationDraft) return;

    _draft = existing;

    final selfie = existing.selfie;
    if (selfie != null) {
      _selfiePath = selfie.path;
      _selfieName = selfie.name;
      _loadPreview(selfie);
    }
  }

  String get _token =>
      _draft?.token.isNotEmpty == true
      ? _draft!.token
      : ((ModalRoute.of(context)?.settings.arguments as Map?)?['token']
                ?.toString() ??
            ApiService.authToken ??
            '');

  @override
  Widget build(BuildContext context) {
    return OnboardingScaffold(
      title: 'Self Verification',
      subtitle: 'Take a selfie to verify\nit’s really you',
      step: _isRegistration ? 4 : 0,
      children: [
        const SizedBox(height: 40),

        Center(child: _buildPreview()),

        if (_isRegistration) ...[
          const SizedBox(height: 18),
          const Text(
            'This photo is also used as your profile picture.\nYou can change that later from your profile.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 13,
              fontWeight: FontWeight.w500,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 30),
        ] else
          const SizedBox(height: 48),

        OnboardingPrimaryButton(
          label: _hasSelfie
              ? (_isRegistration ? 'Review Details' : 'Submit for Verification')
              : 'Capture Selfie',
          isLoading: isCapturing || isSubmitting,
          onPressed: _hasSelfie ? _continue : _captureSelfie,
        ),

        const SizedBox(height: 12),

        SizedBox(
          height: 44,
          child: _hasSelfie
              ? TextButton(
                  onPressed: isSubmitting ? null : _captureSelfie,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.navyLight,
                    textStyle: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: const Text('Retake'),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  Widget _buildPreview() {
    const size = 132.0;

    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: _hasSelfie ? AppColors.green : AppColors.line,
          width: 2.5,
        ),
      ),
      child: ClipOval(
        child: _hasSelfie
            ? Image.memory(
                _selfieBytes!,
                width: size,
                height: size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
              )
            : Container(
                color: AppColors.grey,
                child: const Icon(
                  Icons.person_rounded,
                  size: 62,
                  color: AppColors.hint,
                ),
              ),
      ),
    );
  }

  Future<void> _captureSelfie() async {
    if (isCapturing || isSubmitting) return;
    setState(() => isCapturing = true);

    try {
      final XFile? photo = await _picker.pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.front,
        imageQuality: 85,
        maxWidth: 1280,
        maxHeight: 1280,
      );
      if (photo == null) return;

      final bytes = await photo.readAsBytes();
      if (!mounted) return;

      setState(() {
        _selfiePath = photo.path;
        _selfieName = photo.name;
        _selfieBytes = bytes;
      });
    } catch (error) {
      debugPrint('Selfie capture failed: $error');
      _showMessage('Unable to open the camera. Please try again.');
    } finally {
      if (mounted) setState(() => isCapturing = false);
    }
  }

  /// Rebuilds the preview for a selfie restored from the draft.
  ///
  /// Runs from [didChangeDependencies], before the first build, so bytes
  /// already in hand are assigned without a setState the framework would
  /// reject at that point.
  void _loadPreview(PickedFileInfo file) {
    final bytes = file.bytes;
    if (bytes != null) {
      _selfieBytes = bytes;
      return;
    }
    if (kIsWeb || file.path.isEmpty) return;

    _readPreview(file.path);
  }

  Future<void> _readPreview(String path) async {
    try {
      final loaded = await XFile(path).readAsBytes();
      if (!mounted) return;
      setState(() => _selfieBytes = loaded);
    } catch (error) {
      debugPrint('Selfie preview failed: $error');
    }
  }

  Future<void> _continue() async {
    if (isSubmitting || !_hasSelfie) return;

    final token = _token;
    if (token.isEmpty) {
      _showMessage('Session expired. Please log in again.');
      return;
    }

    final draft = _draft;
    if (draft == null) {
      await _submitSelfieOnly(token);
      return;
    }

    final updated = (DriverRegistrationSession.draft ?? draft).copyWith(
      token: token,
      selfie: PickedFileInfo(
        path: _selfiePath ?? '',
        name: _selfieName ?? 'selfie.jpg',
        // Web has no usable file path, so that platform sends bytes.
        bytes: kIsWeb ? _selfieBytes : null,
      ),
    );

    setState(() => _draft = updated);
    DriverRegistrationSession.draft = updated;

    Navigator.pushNamed(
      context,
      AppRoutes.reviewSubmit,
      arguments: {'draft': updated},
    );
  }

  /// The retake path: an already-registered driver replacing a rejected selfie.
  Future<void> _submitSelfieOnly(String token) async {
    setState(() => isSubmitting = true);

    try {
      await apiService.submitOnboarding(
        token: token,
        selfiePath: _selfiePath,
        selfieBytes: kIsWeb ? _selfieBytes : null,
      );

      // Storage failures must not block the hand-off to the pending screen.
      try {
        await Future.wait([
          StorageService.saveIsProfileComplete(true),
          StorageService.saveIsLoggedIn(false),
          StorageService.saveDriverStatus('PENDING'),
        ]).timeout(const Duration(seconds: 3));
      } catch (error) {
        debugPrint('Failed to persist onboarding state: $error');
      }

      if (!mounted) return;

      Navigator.pushNamedAndRemoveUntil(
        context,
        AppRoutes.verificationPending,
        (route) => false,
        arguments: {'token': token},
      );
    } on ApiException catch (error) {
      _showMessage(error.message);
    } catch (error) {
      debugPrint('Selfie submit failed: $error');
      _showMessage('Could not submit for verification. Please try again.');
    } finally {
      if (mounted) setState(() => isSubmitting = false);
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
          backgroundColor: AppColors.navy,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
  }
}
