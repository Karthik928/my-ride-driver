import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:my_ride_driver/services/storage_service.dart';
import 'package:image_picker/image_picker.dart';

import '../core/api_exception.dart';
import '../core/auth_service.dart';
import '../constants/app_colors.dart';
import '../constants/app_routes.dart';
import '../models/onboarding_status.dart';
import '../models/picked_file.dart';
import '../services/api_service.dart';
import '../widgets/onboarding_ui.dart';

class VerificationPendingScreen extends StatefulWidget {
  /// True when opened from Profile (the driver has a live session and can go
  /// back); false on the onboarding route, where this screen is the only stop.
  final bool showBack;

  const VerificationPendingScreen({super.key, this.showBack = false});

  @override
  State<VerificationPendingScreen> createState() =>
      _VerificationPendingScreenState();
}

class _VerificationPendingScreenState extends State<VerificationPendingScreen>
    with SingleTickerProviderStateMixin {
  final ApiService apiService = ApiService();
  final ImagePicker _picker = ImagePicker();

  bool isChecking = false;
  bool didInitialCheck = false;
  bool _hasError = false;
  String statusText = "UNDER_REVIEW";
  DateTime? _lastCheckedAt;

  /// Full checklist from the status endpoint — drives the re-upload section.
  OnboardingStatus? _onboarding;

  /// Replacement images the driver picked, keyed by documentType.
  final Map<String, List<PickedFileInfo>> _reuploads = {};
  bool _isReuploading = false;

  Timer? _autoRefreshTimer;
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    _pulseAnimation = Tween<double>(begin: 1.0, end: 1.08).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    // Auto-poll status every 60s so the driver doesn't have to tap manually.
    _autoRefreshTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _checkStatus(showMessage: false),
    );
  }

  @override
  void dispose() {
    _autoRefreshTimer?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final args = ModalRoute.of(context)?.settings.arguments as Map?;
    final token = args?['token']?.toString();
    if (token != null && token.isNotEmpty) ApiService.authToken = token;
    if (!didInitialCheck) {
      didInitialCheck = true;
      _checkStatus(showMessage: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final meta = _statusMeta(statusText);
    final onboarding = _onboarding;
    final rejectedDocuments =
        onboarding?.rejectedDocuments ?? const <OnboardingDocument>[];
    final isSelfieRejected = onboarding?.isSelfieRejected ?? false;

    return OnboardingScaffold(
      title: 'Verification Status',
      subtitle: meta.headerSubtitle,
      showBack: widget.showBack,
      // No progress dots to carry here, and the status card below is what the
      // driver came to read — the tall header only pushed it off the screen.
      compact: true,
      onRefresh: () => _checkStatus(showMessage: false),
      children: [
        const SizedBox(height: 8),

        Center(
          child: ScaleTransition(
            scale: meta.isFinal
                ? const AlwaysStoppedAnimation(1.0)
                : _pulseAnimation,
            child: Container(
              padding: const EdgeInsets.all(26),
              decoration: BoxDecoration(
                color: meta.color.withValues(alpha: .12),
                shape: BoxShape.circle,
              ),
              child: Icon(meta.icon, size: 64, color: meta.color),
            ),
          ),
        ),

        const SizedBox(height: 26),

        Text(
          meta.title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: AppColors.dark,
          ),
        ),

        const SizedBox(height: 10),

        Text(
          meta.description,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: AppColors.muted,
            fontSize: 14.5,
            height: 1.55,
            fontWeight: FontWeight.w400,
          ),
        ),

        const SizedBox(height: 26),

        _StatusCard(meta: meta, lastCheckedAt: _lastCheckedAt),

        const SizedBox(height: 14),

        _VerificationTimeline(status: statusText),

        if (_hasError) ...[
          const SizedBox(height: 14),
          _NoticeCard(
            icon: Icons.wifi_off_rounded,
            color: AppColors.red,
            message: 'Could not refresh status. Check your connection.',
            actionLabel: 'Retry',
            onAction: () => _checkStatus(),
          ),
        ],

        if (meta.key == 'UNDER_REVIEW' || meta.key == 'PENDING') ...[
          const SizedBox(height: 14),
          const _NoticeCard(
            icon: Icons.notifications_active_rounded,
            color: AppColors.primary,
            message:
                "We check your status automatically every 60 seconds. You'll also get a notification once a decision is made.",
          ),
        ],

        // Only the rejected documents are offered for re-upload — everything
        // already approved stays as it is.
        if (rejectedDocuments.isNotEmpty) ...[
          const SizedBox(height: 14),
          _RejectedDocumentsCard(
            documents: rejectedDocuments,
            picked: _reuploads,
            isUploading: _isReuploading,
            onPick: _pickForDocument,
            onRemove: _removePick,
            onSubmit: () => _submitReuploads(rejectedDocuments),
          ),
        ],

        if (isSelfieRejected) ...[
          const SizedBox(height: 14),
          _NoticeCard(
            icon: Icons.face_retouching_natural_rounded,
            color: AppColors.red,
            message:
                'Your selfie was rejected too. Capture a new one so we can finish your verification.',
            actionLabel: 'Retake',
            onAction: _retakeSelfie,
          ),
        ],

        // Rejected with nothing specific to fix — point at support instead.
        if (meta.key == 'REJECTED' &&
            rejectedDocuments.isEmpty &&
            !isSelfieRejected) ...[
          const SizedBox(height: 14),
          const _NoticeCard(
            icon: Icons.support_agent_rounded,
            color: AppColors.red,
            message:
                'Contact support or check your email for rejection details, then resubmit your documents from your profile.',
          ),
        ],

        const SizedBox(height: 30),

        OnboardingPrimaryButton(
          label: isChecking ? 'Checking status...' : 'Check Status Now',
          isLoading: isChecking,
          onPressed: () => _checkStatus(),
        ),

        // Only an onboarding driver is stuck here; from Profile they already
        // have a session and can simply go back.
        if (!widget.showBack) ...[
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              onPressed: _backToLogin,
              style: TextButton.styleFrom(foregroundColor: AppColors.muted),
              child: const Text(
                'Back to Login',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _backToLogin() async {
    _autoRefreshTimer?.cancel();
    // Routed through AuthService so every session-ending path performs the same
    // full teardown, including the native credential store.
    await AuthService.logout(reason: LogoutReason.manual);
  }

  // ─── Status metadata ───────────────────────────────────────────────────────

  _StatusMeta _statusMeta(String status) {
    switch (status.toUpperCase()) {
      case 'ACTIVE':
      case 'APPROVED':
        return const _StatusMeta(
          key: 'ACTIVE',
          title: 'You\'re Verified!',
          headerSubtitle: 'Your account has been approved',
          description:
              'Your account has been approved. You can now start accepting rides.',
          icon: Icons.check_circle_rounded,
          color: AppColors.green,
          accent: AppColors.green,
          label: 'Approved',
          isFinal: true,
        );
      case 'REJECTED':
      case 'DECLINED':
        return const _StatusMeta(
          key: 'REJECTED',
          title: 'Verification Rejected',
          headerSubtitle: 'We could not verify your documents',
          description:
              'There was an issue with your submitted documents. Please review and resubmit.',
          icon: Icons.cancel_rounded,
          color: AppColors.red,
          accent: AppColors.red,
          label: 'Rejected',
          isFinal: true,
        );
      case 'PENDING':
        return const _StatusMeta(
          key: 'PENDING',
          title: 'Submission Pending',
          headerSubtitle: 'Your documents are queued for review',
          description:
              'Your documents have been received and are queued for review.',
          icon: Icons.hourglass_top_rounded,
          color: AppColors.primary,
          accent: AppColors.primaryDark,
          label: 'Pending Submission',
          isFinal: false,
        );
      case 'UNDER_REVIEW':
      default:
        return const _StatusMeta(
          key: 'UNDER_REVIEW',
          title: 'Verification Pending',
          headerSubtitle: 'Your documents are under review',
          description:
              'Once approved, you can start accepting rides and earning with MyRide.',
          icon: Icons.verified_user_rounded,
          color: AppColors.primary,
          accent: AppColors.primaryDark,
          label: 'Under Review',
          isFinal: false,
        );
    }
  }

  // ─── Status polling ────────────────────────────────────────────────────────

  Future<void> _checkStatus({bool showMessage = true}) async {
    final token = ApiService.authToken;
    if (token == null || token.isEmpty || isChecking) return;

    setState(() {
      isChecking = true;
      _hasError = false;
    });

    try {
      final status = await apiService.getDriverStatus(token);
      final onboarding = status == null
          ? null
          : OnboardingStatus.fromJson(status);
      final nextStatus = (onboarding?.overallStatus.isNotEmpty ?? false)
          ? onboarding!.overallStatus
          : null;

      if (!mounted) return;
      setState(() {
        _onboarding = onboarding;
        statusText = nextStatus ?? statusText;
        _lastCheckedAt = DateTime.now();

        // Drop picks for documents the admin has since cleared.
        final stillRejected =
            onboarding?.rejectedDocuments
                .map((doc) => doc.documentType)
                .toSet() ??
            const <String>{};
        _reuploads.removeWhere((type, _) => !stillRejected.contains(type));
      });

      if (nextStatus == 'ACTIVE' || nextStatus == 'APPROVED') {
        _autoRefreshTimer?.cancel();
        try {
          await StorageService.saveDriverStatus(nextStatus!);
          await StorageService.saveIsLoggedIn(true);
        } catch (error) {
          debugPrint('Failed to persist approved status: $error');
        }

        // Only the onboarding instance hands off to the dashboard. Opened
        // from Profile the driver is already inside the app, so replacing
        // the route would swallow their Profile page.
        if (widget.showBack) return;

        await Future.delayed(const Duration(milliseconds: 400));
        if (!mounted) return;
        Navigator.pushReplacementNamed(
          context,
          AppRoutes.dashboard,
          arguments: {'token': token},
        );
        return;
      }

      if (showMessage) {
        _showMessage('Status: ${_statusMeta(statusText).title}');
      }
    } on ApiException catch (error) {
      if (mounted) setState(() => _hasError = true);
      if (showMessage) _showMessage(error.message);
    } catch (_) {
      if (mounted) setState(() => _hasError = true);
      if (showMessage) {
        _showMessage('Unable to check status. Please check your connection.');
      }
    } finally {
      if (mounted) setState(() => isChecking = false);
    }
  }

  // ─── Rejected document re-upload ───────────────────────────────────────────

  Future<void> _pickForDocument(OnboardingDocument document) async {
    if (_isReuploading) return;

    final source = await showOnboardingImageSourceSheet(
      context,
      title: document.label,
    );
    if (source == null || !mounted) return;

    try {
      final image = await _picker.pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1920,
        maxHeight: 1920,
      );
      if (image == null) return;

      // Web has no usable file path, so the bytes are sent instead.
      final bytes = kIsWeb ? await image.readAsBytes() : null;
      if (!mounted) return;

      setState(() {
        final picks = _reuploads.putIfAbsent(
          document.documentType,
          () => <PickedFileInfo>[],
        );
        final pick = PickedFileInfo(
          path: image.path,
          name: image.name,
          bytes: bytes,
        );

        // A set (vehicle photos) collects images; anything else is one file.
        if (document.allowsMultipleFiles) {
          picks.add(pick);
        } else {
          picks
            ..clear()
            ..add(pick);
        }
      });
    } catch (error) {
      debugPrint('Re-upload pick failed: $error');
      _showMessage('Unable to select the image. Please try again.');
    }
  }

  void _removePick(OnboardingDocument document, int index) {
    if (_isReuploading) return;
    setState(() {
      final picks = _reuploads[document.documentType];
      if (picks == null || index >= picks.length) return;
      picks.removeAt(index);
      if (picks.isEmpty) _reuploads.remove(document.documentType);
    });
  }

  Future<void> _submitReuploads(List<OnboardingDocument> rejected) async {
    if (_isReuploading) return;

    final token = ApiService.authToken;
    if (token == null || token.isEmpty) {
      _showMessage('Session expired. Please log in again.');
      return;
    }

    for (final document in rejected) {
      if ((_reuploads[document.documentType] ?? const []).isEmpty) {
        _showMessage('Please add a new image for ${document.label}.');
        return;
      }
    }

    final filePaths = <String, List<String>>{};
    final fileBytes = <String, List<Uint8List>>{};
    _reuploads.forEach((type, picks) {
      for (final pick in picks) {
        final bytes = pick.bytes;
        if (bytes != null) {
          (fileBytes[type] ??= <Uint8List>[]).add(bytes);
        } else if (pick.path.isNotEmpty) {
          (filePaths[type] ??= <String>[]).add(pick.path);
        }
      }
    });

    setState(() => _isReuploading = true);

    try {
      await apiService.reuploadDriverDocuments(
        token: token,
        filePaths: filePaths,
        fileBytes: fileBytes,
      );

      if (!mounted) return;
      setState(() => _reuploads.clear());
      _showMessage("Documents re-uploaded. We'll review them shortly.");
      await _checkStatus(showMessage: false);
    } on ApiException catch (error) {
      _showMessage(error.message);
    } catch (error) {
      debugPrint('Document re-upload failed: $error');
      _showMessage('Re-upload failed. Please check your connection and retry.');
    } finally {
      if (mounted) setState(() => _isReuploading = false);
    }
  }

  void _retakeSelfie() {
    Navigator.pushNamed(
      context,
      AppRoutes.selfVerification,
      arguments: {'token': ApiService.authToken ?? ''},
    );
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

// ─── Status metadata model ────────────────────────────────────────────────────

class _StatusMeta {
  final String key;
  final String title;
  final String headerSubtitle;
  final String description;
  final String label;
  final IconData icon;
  final Color color;
  final Color accent;
  final bool isFinal;

  const _StatusMeta({
    required this.key,
    required this.title,
    required this.headerSubtitle,
    required this.description,
    required this.label,
    required this.icon,
    required this.color,
    required this.accent,
    required this.isFinal,
  });
}

// ─── Status card ──────────────────────────────────────────────────────────────

class _StatusCard extends StatelessWidget {
  final _StatusMeta meta;
  final DateTime? lastCheckedAt;

  const _StatusCard({required this.meta, required this.lastCheckedAt});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: meta.color.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: meta.color.withValues(alpha: .28)),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: meta.color.withValues(alpha: .16),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(_compactIcon(meta.key), color: meta.accent, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Current status: ${meta.label}',
                  style: TextStyle(
                    color: meta.accent,
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    height: 1.4,
                  ),
                ),
                if (lastCheckedAt != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    'Last checked ${_relativeTime(lastCheckedAt!)}',
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontWeight: FontWeight.w400,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  IconData _compactIcon(String key) {
    switch (key) {
      case 'ACTIVE':
        return Icons.check_circle_rounded;
      case 'REJECTED':
        return Icons.error_rounded;
      case 'PENDING':
        return Icons.hourglass_top_rounded;
      default:
        return Icons.access_time_rounded;
    }
  }

  String _relativeTime(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inSeconds < 60) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    return '${diff.inHours}h ago';
  }
}

// ─── Verification timeline ────────────────────────────────────────────────────

class _VerificationTimeline extends StatelessWidget {
  final String status;

  const _VerificationTimeline({required this.status});

  @override
  Widget build(BuildContext context) {
    final upper = status.toUpperCase();
    final isRejected = upper == 'REJECTED' || upper == 'DECLINED';
    final isApproved = upper == 'ACTIVE' || upper == 'APPROVED';
    final isUnderReview = upper == 'UNDER_REVIEW' || isApproved || isRejected;

    final steps = [
      const _TimelineStep(
        label: 'Documents Submitted',
        isDone: true,
        isActive: false,
      ),
      _TimelineStep(
        label: 'Under Review',
        isDone: isUnderReview,
        isActive: upper == 'PENDING' || upper == 'UNDER_REVIEW',
      ),
      _TimelineStep(
        label: isRejected ? 'Rejected' : 'Approved',
        isDone: isApproved || isRejected,
        isActive: false,
        isError: isRejected,
      ),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: List.generate(steps.length * 2 - 1, (i) {
          if (i.isOdd) {
            final leftDone = steps[i ~/ 2].isDone;
            return Expanded(
              child: Container(
                height: 2.5,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                color: leftDone ? AppColors.primary : AppColors.line,
              ),
            );
          }
          return _TimelineDot(step: steps[i ~/ 2]);
        }),
      ),
    );
  }
}

class _TimelineStep {
  final String label;
  final bool isDone;
  final bool isActive;
  final bool isError;

  const _TimelineStep({
    required this.label,
    required this.isDone,
    required this.isActive,
    this.isError = false,
  });
}

class _TimelineDot extends StatelessWidget {
  final _TimelineStep step;

  const _TimelineDot({required this.step});

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color iconColor;
    IconData icon;

    if (step.isError) {
      bg = AppColors.red.withValues(alpha: .12);
      iconColor = AppColors.red;
      icon = Icons.close_rounded;
    } else if (step.isDone) {
      bg = AppColors.primary.withValues(alpha: .16);
      iconColor = AppColors.primaryDark;
      icon = Icons.check_rounded;
    } else if (step.isActive) {
      bg = AppColors.primaryLight;
      iconColor = AppColors.primaryDark;
      icon = Icons.hourglass_top_rounded;
    } else {
      bg = AppColors.grey;
      iconColor = AppColors.hint;
      icon = Icons.circle;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
          child: Icon(icon, size: 15, color: iconColor),
        ),
        const SizedBox(height: 6),
        SizedBox(
          width: 68,
          child: Text(
            step.label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: step.isDone || step.isActive
                  ? AppColors.dark
                  : AppColors.hint,
              height: 1.3,
            ),
          ),
        ),
      ],
    );
  }
}

// ─── Notice card ──────────────────────────────────────────────────────────────

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.icon,
    required this.color,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final Color color;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: .22)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: AppColors.dark,
                fontWeight: FontWeight.w500,
                fontSize: 12.5,
                height: 1.5,
              ),
            ),
          ),
          if (actionLabel != null && onAction != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onAction,
              child: Padding(
                padding: const EdgeInsets.only(left: 10),
                child: Text(
                  actionLabel!,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ─── Rejected documents ───────────────────────────────────────────────────────

/// Lists only the documents an admin rejected, each with its own re-upload
/// slot, plus one button that sends the replacements back for review.
class _RejectedDocumentsCard extends StatelessWidget {
  const _RejectedDocumentsCard({
    required this.documents,
    required this.picked,
    required this.isUploading,
    required this.onPick,
    required this.onRemove,
    required this.onSubmit,
  });

  final List<OnboardingDocument> documents;
  final Map<String, List<PickedFileInfo>> picked;
  final bool isUploading;
  final ValueChanged<OnboardingDocument> onPick;
  final void Function(OnboardingDocument document, int index) onRemove;
  final VoidCallback onSubmit;

  bool get _isReady => documents.every(
    (doc) => (picked[doc.documentType] ?? const []).isNotEmpty,
  );

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.red.withValues(alpha: .28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.red.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.upload_file_rounded,
                  size: 19,
                  color: AppColors.red,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Re-upload rejected documents',
                  style: TextStyle(
                    color: AppColors.dark,
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 8),

          Text(
            documents.length == 1
                ? 'Only this document was rejected. Everything else you submitted stays as it is.'
                : 'Only these ${documents.length} documents were rejected. Everything else you submitted stays as it is.',
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 12.5,
              height: 1.5,
              fontWeight: FontWeight.w400,
            ),
          ),

          const SizedBox(height: 14),

          for (final doc in documents) ...[
            _RejectedDocumentRow(
              document: doc,
              picks: picked[doc.documentType] ?? const [],
              onTap: isUploading ? null : () => onPick(doc),
              onRemove: isUploading ? null : (index) => onRemove(doc, index),
            ),
            const SizedBox(height: 12),
          ],

          const SizedBox(height: 2),

          OnboardingPrimaryButton(
            label: 'Submit for Review',
            isLoading: isUploading,
            onPressed: _isReady ? onSubmit : null,
          ),
        ],
      ),
    );
  }
}

class _RejectedDocumentRow extends StatelessWidget {
  const _RejectedDocumentRow({
    required this.document,
    required this.picks,
    required this.onTap,
    required this.onRemove,
  });

  final OnboardingDocument document;
  final List<PickedFileInfo> picks;
  final VoidCallback? onTap;
  final void Function(int index)? onRemove;

  @override
  Widget build(BuildContext context) {
    final hasPicks = picks.isNotEmpty;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: onboardingBoxDecoration(hasError: !hasPicks),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    document.label,
                    style: const TextStyle(
                      color: AppColors.dark,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: hasPicks
                        ? AppColors.green.withValues(alpha: .10)
                        : AppColors.red.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    hasPicks ? 'Ready to send' : 'Rejected',
                    style: TextStyle(
                      color: hasPicks ? AppColors.green : AppColors.red,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),

            if (document.remarks.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                document.remarks,
                style: const TextStyle(
                  color: AppColors.red,
                  fontSize: 12,
                  height: 1.4,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],

            const SizedBox(height: 8),

            if (!hasPicks)
              Row(
                children: [
                  const Icon(
                    Icons.add_photo_alternate_outlined,
                    size: 18,
                    color: AppColors.muted,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    document.allowsMultipleFiles
                        ? 'Tap to add new photos'
                        : 'Tap to upload a new image',
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < picks.length; i++)
                    _PickChip(
                      name: picks[i].name,
                      onRemove: onRemove == null ? null : () => onRemove!(i),
                    ),
                  if (document.allowsMultipleFiles)
                    InkWell(
                      onTap: onTap,
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.grey,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          '+ Add photo',
                          style: TextStyle(
                            color: AppColors.dark,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _PickChip extends StatelessWidget {
  const _PickChip({required this.name, required this.onRemove});

  final String name;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 5, 6, 5),
      decoration: BoxDecoration(
        color: AppColors.green.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.green,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (onRemove != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onRemove,
              child: const Padding(
                padding: EdgeInsets.only(left: 4),
                child: Icon(
                  Icons.close_rounded,
                  size: 15,
                  color: AppColors.green,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
