import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../constants/app_colors.dart';
import '../constants/app_routes.dart';
import '../models/auth_models.dart';
import '../models/picked_file.dart';
import '../core/api_exception.dart';
import '../services/api_service.dart';
import '../widgets/onboarding_ui.dart';

/// Registration step 2 — the six documents POST /api/drivers/register expects:
/// license, aadhaar, rc, insurance, puc and vehicle_front_back.
///
/// The images are held in the draft and uploaded once, from the review screen.
/// [manageExistingDriver] is the exception: an already-registered driver
/// re-uploading documents posts them straight away and pops.
class UploadDocumentsScreen extends StatefulWidget {
  final bool manageExistingDriver;

  const UploadDocumentsScreen({super.key, this.manageExistingDriver = false});

  @override
  State<UploadDocumentsScreen> createState() => _UploadDocumentsScreenState();
}

class _UploadDocumentsScreenState extends State<UploadDocumentsScreen> {
  static const List<_DocumentSpec> documents = [
    _DocumentSpec('license', Icons.badge_outlined),
    _DocumentSpec('aadhaar', Icons.contact_page_outlined),
    _DocumentSpec('rc', Icons.article_outlined),
    _DocumentSpec('insurance', Icons.shield_outlined),
    _DocumentSpec('puc', Icons.eco_outlined),
    _DocumentSpec('vehicle_front_back', Icons.directions_car_outlined),
  ];

  final ApiService apiService = ApiService();
  final ImagePicker _picker = ImagePicker();

  final Map<String, PickedFileInfo> selectedFiles = {};

  /// Thumbnails for the rows, read once per pick so the list does not hit the
  /// disk on every rebuild.
  final Map<String, Uint8List> _previews = {};

  bool isSubmitting = false;
  bool _attemptedSubmit = false;
  bool _restoredDraft = false;

  DriverRegistrationDraft _draft = const DriverRegistrationDraft();

  bool get _allUploaded => selectedFiles.length == documents.length;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_restoredDraft) return;
    _restoredDraft = true;

    final args = ModalRoute.of(context)?.settings.arguments as Map?;
    final existing = args?['draft'] ?? DriverRegistrationSession.draft;
    if (existing is! DriverRegistrationDraft) return;

    _draft = existing;
    selectedFiles.addAll(existing.documents);
    for (final entry in existing.documents.entries) {
      _loadPreview(entry.key, entry.value);
    }
  }

  String get _token =>
      _draft.token.isNotEmpty ? _draft.token : (ApiService.authToken ?? '');

  @override
  Widget build(BuildContext context) {
    return OnboardingScaffold(
      title: 'Upload Documents',
      subtitle: 'Upload clear and valid documents',
      step: 2,
      children: [
        for (final doc in documents) ...[
          _DocumentRow(
            doc: doc,
            fileInfo: selectedFiles[doc.field],
            preview: _previews[doc.field],
            isMissing:
                _attemptedSubmit && !selectedFiles.containsKey(doc.field),
            onTap: isSubmitting ? null : () => _showPickerOptions(doc),
            onRemove: selectedFiles.containsKey(doc.field) && !isSubmitting
                ? () => setState(() {
                    selectedFiles.remove(doc.field);
                    _previews.remove(doc.field);
                  })
                : null,
          ),
          const SizedBox(height: 14),
        ],

        if (_attemptedSubmit && !_allUploaded)
          OnboardingFieldError(
            message:
                '${documents.length - selectedFiles.length} document(s) still missing',
          ),

        const SizedBox(height: 30),

        OnboardingPrimaryButton(
          label: widget.manageExistingDriver ? 'Upload Documents' : 'Continue',
          isLoading: isSubmitting,
          onPressed: _continue,
        ),
      ],
    );
  }

  // ─── Picking ───────────────────────────────────────────────────────────────

  Future<void> _showPickerOptions(_DocumentSpec document) async {
    final source = await showOnboardingImageSourceSheet(
      context,
      title: document.label,
    );
    if (source != null) await _pick(document, source);
  }

  Future<void> _pick(_DocumentSpec document, ImageSource source) async {
    try {
      final XFile? image = await _picker.pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1920,
        maxHeight: 1920,
      );
      if (image == null) return;

      final bytes = await image.readAsBytes();
      if (!mounted) return;

      setState(() {
        selectedFiles[document.field] = PickedFileInfo(
          path: image.path,
          name: image.name,
          // Web has no usable file path, so that platform sends bytes.
          bytes: kIsWeb ? bytes : null,
        );
        _previews[document.field] = bytes;
      });
    } catch (error) {
      debugPrint('Document pick failed: $error');
      _showMessage('Unable to select the image. Please try again.');
    }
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
      debugPrint('Document preview failed: $error');
    }
  }

  // ─── Hand-off ──────────────────────────────────────────────────────────────

  Future<void> _continue() async {
    if (isSubmitting) return;

    setState(() => _attemptedSubmit = true);

    if (!_allUploaded) {
      _showMessage('Please upload all ${documents.length} documents.');
      return;
    }

    if (_token.isEmpty) {
      _showMessage('Session expired. Please log in again.');
      return;
    }

    if (widget.manageExistingDriver) {
      await _uploadForExistingDriver();
      return;
    }

    _draft = (DriverRegistrationSession.draft ?? _draft).copyWith(
      documents: Map<String, PickedFileInfo>.from(selectedFiles),
    );
    DriverRegistrationSession.draft = _draft;

    if (!mounted) return;

    Navigator.pushNamed(
      context,
      AppRoutes.vehicleDetails,
      arguments: {'draft': _draft},
    );
  }

  /// Existing drivers replacing their paperwork still post to the documents
  /// endpoint — registration is the only flow that batches everything.
  Future<void> _uploadForExistingDriver() async {
    final filePaths = <String, String>{};
    final fileBytes = <String, Uint8List>{};

    selectedFiles.forEach((field, file) {
      if (file.bytes != null) {
        fileBytes[field] = file.bytes!;
      } else if (file.path.isNotEmpty) {
        filePaths[field] = file.path;
      }
    });

    setState(() => isSubmitting = true);

    try {
      await apiService.submitOnboardingDocuments(
        token: _token,
        filePaths: filePaths,
        fileBytes: fileBytes,
      );

      if (!mounted) return;
      _showMessage('Documents uploaded successfully.');
      Navigator.pop(context, true);
    } on ApiException catch (error) {
      _showMessage(error.message);
    } catch (error) {
      debugPrint('Document upload failed: $error');
      _showMessage('Upload failed. Please check your connection and retry.');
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

// ─── Document row ─────────────────────────────────────────────────────────────

class _DocumentRow extends StatelessWidget {
  const _DocumentRow({
    required this.doc,
    required this.fileInfo,
    required this.preview,
    required this.isMissing,
    required this.onTap,
    required this.onRemove,
  });

  final _DocumentSpec doc;
  final PickedFileInfo? fileInfo;
  final Uint8List? preview;
  final bool isMissing;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final uploaded = fileInfo != null;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: onboardingBoxDecoration(hasError: isMissing),
        child: Row(
          children: [
            SizedBox(
              width: 42,
              height: 42,
              child: preview != null
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(21),
                      child: Image.memory(
                        preview!,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      ),
                    )
                  : Container(
                      decoration: const BoxDecoration(
                        color: AppColors.navy,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(doc.icon, color: AppColors.white, size: 21),
                    ),
            ),

            const SizedBox(width: 14),

            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    doc.label,
                    style: const TextStyle(
                      color: AppColors.dark,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 5),
                  _StatusChip(
                    label: uploaded ? fileInfo!.name : 'Upload Image',
                    uploaded: uploaded,
                  ),
                ],
              ),
            ),

            if (uploaded && onRemove != null)
              IconButton(
                onPressed: onRemove,
                tooltip: 'Remove',
                splashRadius: 20,
                icon: const Icon(
                  Icons.close_rounded,
                  size: 20,
                  color: AppColors.muted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.uploaded});

  final String label;
  final bool uploaded;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: uploaded
            ? AppColors.green.withValues(alpha: .10)
            : const Color(0xFFEEF3FB),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: uploaded ? AppColors.green : AppColors.muted,
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

// ─── Helper classes ───────────────────────────────────────────────────────────

class _DocumentSpec {
  /// [field] is the multipart field name the API expects; the driver-facing
  /// name comes from [kRegistrationDocumentLabels] so the review screen and
  /// this one never drift apart.
  final String field;
  final IconData icon;

  const _DocumentSpec(this.field, this.icon);

  String get label => kRegistrationDocumentLabels[field] ?? field;
}
