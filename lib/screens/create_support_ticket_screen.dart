import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../models/support_models.dart';
import '../core/api_exception.dart';
import '../services/api_service.dart';
import '../widgets/onboarding_ui.dart';
import '../widgets/support_ui.dart';
import '../widgets/ui.dart';
import 'support_categories_screen.dart';
import 'support_ticket_details_screen.dart';

/// Raise a new support ticket.
///
/// The driver is identified by the bearer token — there is no driver-id field
/// on this form by design.
class CreateSupportTicketScreen extends StatefulWidget {
  const CreateSupportTicketScreen({
    super.key,
    this.category,
    this.rideId,
    this.rideLabel = '',
  });

  /// Pre-selected category, normally chosen on [SupportCategoriesScreen]
  /// before this screen opens.
  final SupportCategory? category;

  /// Pre-attached ride, when the ticket was started from a ride.
  final String? rideId;
  final String rideLabel;

  @override
  State<CreateSupportTicketScreen> createState() =>
      _CreateSupportTicketScreenState();
}

class _CreateSupportTicketScreenState extends State<CreateSupportTicketScreen> {
  static const _maxSubject = 120;
  static const _maxDescription = 1000;

  final ApiService _apiService = ApiService();
  final TextEditingController _subject = TextEditingController();
  final TextEditingController _description = TextEditingController();

  SupportCategory? _category;
  String _rideId = '';
  String _rideLabel = '';

  bool _isSubmitting = false;
  String? _categoryError;
  String? _subjectError;
  String? _descriptionError;

  @override
  void initState() {
    super.initState();
    _category = widget.category;
    _rideId = widget.rideId?.trim() ?? '';
    _rideLabel = widget.rideLabel;
  }

  @override
  void dispose() {
    _subject.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final category = _category;

    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: const DriverAppBar(title: 'New Support Ticket', showBack: true),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            // ── Category ────────────────────────────────────
            _FieldLabel(
              label: 'Category',
              error: _categoryError,
              child: _SelectorBox(
                hasError: _categoryError != null,
                icon: Icons.category_rounded,
                title: category?.name ?? 'Select a category',
                subtitle: category?.description ?? '',
                isPlaceholder: category == null,
                trailingLabel: category == null ? 'Choose' : 'Change',
                onTap: _isSubmitting ? null : _pickCategory,
              ),
            ),

            const SizedBox(height: 20),

            // ── Subject ─────────────────────────────────────
            OnboardingLabeledField(
              label: 'Subject',
              error: _subjectError,
              child: TextField(
                controller: _subject,
                enabled: !_isSubmitting,
                maxLength: _maxSubject,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.next,
                style: onboardingInputStyle,
                decoration: onboardingInputDecoration(
                  'Briefly, what went wrong?',
                ),
                onChanged: (_) {
                  if (_subjectError != null) {
                    setState(() => _subjectError = null);
                  }
                },
              ),
            ),

            const SizedBox(height: 20),

            // ── Description ─────────────────────────────────
            OnboardingLabeledField(
              label: 'Description',
              error: _descriptionError,
              child: TextField(
                controller: _description,
                enabled: !_isSubmitting,
                maxLines: 6,
                minLines: 4,
                maxLength: _maxDescription,
                textCapitalization: TextCapitalization.sentences,
                style: onboardingInputStyle,
                decoration: onboardingInputDecoration(
                  'Tell us what happened, with dates and amounts if any.',
                ),
                onChanged: (_) {
                  if (_descriptionError != null) {
                    setState(() => _descriptionError = null);
                  }
                },
              ),
            ),

            const SizedBox(height: 4),

            // ── Related ride (optional) ─────────────────────
            _FieldLabel(
              label: 'Related ride (optional)',
              child: _SelectorBox(
                icon: Icons.local_taxi_rounded,
                title: _rideId.isEmpty
                    ? 'Attach a ride'
                    : (_rideLabel.isEmpty ? _rideId : _rideLabel),
                subtitle: _rideId.isEmpty
                    ? 'Helps support check the trip faster'
                    : '',
                isPlaceholder: _rideId.isEmpty,
                trailingLabel: _rideId.isEmpty ? 'Choose' : 'Remove',
                onTap: _isSubmitting
                    ? null
                    : (_rideId.isEmpty ? _pickRide : _clearRide),
              ),
            ),

            const SizedBox(height: 30),

            OnboardingPrimaryButton(
              label: _isSubmitting ? 'Submitting...' : 'Submit Ticket',
              isLoading: _isSubmitting,
              onPressed: _submit,
            ),

            const SizedBox(height: 14),

            const Text(
              'Our support team usually replies within 24 hours. '
              "You'll be able to follow the conversation on the ticket.",
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 12.5,
                fontWeight: FontWeight.w400,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Actions ───────────────────────────────────────────────────────────────

  Future<void> _pickCategory() async {
    final picked = await Navigator.push<SupportCategory>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            SupportCategoriesScreen(selectedCode: _category?.code ?? ''),
      ),
    );

    if (picked == null || !mounted) return;
    setState(() {
      _category = picked;
      _categoryError = null;
    });
  }

  Future<void> _pickRide() async {
    final picked = await showSupportRidePicker(context);
    if (picked == null || !mounted) return;

    setState(() {
      _rideId = picked.id;
      _rideLabel = picked.label;
    });
  }

  void _clearRide() {
    setState(() {
      _rideId = '';
      _rideLabel = '';
    });
  }

  Future<void> _submit() async {
    // Guards against a second tap landing while the first request is in
    // flight; the button is also disabled for the same reason.
    if (_isSubmitting) return;

    FocusScope.of(context).unfocus();

    final subject = _subject.text.trim();
    final description = _description.text.trim();
    final category = _category;

    setState(() {
      _categoryError = category == null ? 'Please choose a category' : null;
      _subjectError = subject.isEmpty
          ? 'Subject is required'
          : (subject.length < 5 ? 'Please add a bit more detail' : null);
      _descriptionError = description.isEmpty
          ? 'Description is required'
          : (description.length < 10
                ? 'Please describe the issue in a little more detail'
                : null);
    });

    if (_categoryError != null ||
        _subjectError != null ||
        _descriptionError != null) {
      return;
    }

    final token = ApiService.authToken;
    if (token == null || token.isEmpty) {
      _showMessage('Your session has expired. Please log in again.');
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final ticket = await _apiService.createSupportTicket(
        token: token,
        category: category!.code,
        subject: subject,
        description: description,
        rideId: _rideId.isEmpty ? null : _rideId,
      );

      if (!mounted) return;
      await _showCreated(ticket);
      if (!mounted) return;

      // Replace this form with the ticket so that backing out of the detail
      // screen returns to the ticket list, not to a filled-in form.
      await Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => SupportTicketDetailsScreen(
            ticketId: ticket.reference,
            initialTicket: ticket,
          ),
        ),
        result: true,
      );
    } on ApiException catch (error) {
      _showMessage(error.message);
    } catch (error) {
      debugPrint('Support ticket creation failed: $error');
      _showMessage(readableSupportError(error));
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _showCreated(SupportTicket ticket) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.check_circle_rounded, color: AppColors.green, size: 22),
            SizedBox(width: 10),
            Expanded(child: Text('Ticket created')),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Your ticket has been raised. Support will reply on it shortly.',
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 13.5,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.grey,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Ticket ID',
                    style: TextStyle(
                      color: AppColors.muted,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    ticket.reference,
                    style: const TextStyle(
                      color: AppColors.dark,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      letterSpacing: .4,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('View Ticket'),
          ),
        ],
      ),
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

// ─────────────────────────────────────────────────────────────────────────────
// Ride picker
// ─────────────────────────────────────────────────────────────────────────────

/// A ride the driver can attach to a ticket.
typedef SupportRideChoice = ({String id, String label});

/// Bottom sheet over the driver's own ride history — the same
/// `GET /api/drivers/my-rides` list "My Rides" renders — so no separate ride
/// lookup is introduced.
Future<SupportRideChoice?> showSupportRidePicker(BuildContext context) {
  return showModalBottomSheet<SupportRideChoice>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _RidePickerSheet(),
  );
}

class _RidePickerSheet extends StatefulWidget {
  const _RidePickerSheet();

  @override
  State<_RidePickerSheet> createState() => _RidePickerSheetState();
}

class _RidePickerSheetState extends State<_RidePickerSheet> {
  final ApiService _apiService = ApiService();

  List<Map<String, dynamic>> _rides = const [];
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final token = ApiService.authToken;
    if (token == null || token.isEmpty) {
      setState(() {
        _isLoading = false;
        _error = 'Your session has expired. Please log in again.';
      });
      return;
    }

    try {
      final rides = await _apiService.getRideHistory(token);
      if (!mounted) return;
      setState(() {
        _rides = rides;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = readableSupportError(error);
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * .72,
      ),
      decoration: const BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 14),
              child: Text(
                'Select a ride',
                style: TextStyle(
                  color: AppColors.dark,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Flexible(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
      );
    }

    if (_error != null) {
      return StateMessageView(
        icon: Icons.wifi_off_rounded,
        title: 'Could not load your rides',
        message: _error!,
        onRetry: _load,
      );
    }

    if (_rides.isEmpty) {
      return const StateMessageView(
        icon: Icons.local_taxi_rounded,
        title: 'No rides yet',
        message: 'You have no completed rides to attach to this ticket.',
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      itemCount: _rides.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final ride = _rides[index];
        // Same identity the My Rides list uses to open a ride.
        final id = ride['rideId']?.toString() ?? ride['_id']?.toString() ?? '';
        final label = ride['customRideId']?.toString().trim() ?? '';
        final when = DateTime.tryParse(
          (ride['completedAt'] ?? ride['endedAt'] ?? ride['createdAt'])
                  ?.toString() ??
              '',
        )?.toLocal();

        if (id.isEmpty) return const SizedBox.shrink();

        return InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => Navigator.pop(context, (
            id: id,
            label: label.isEmpty ? id : label,
          )),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.line),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label.isEmpty ? id : label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.dark,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [
                          supportDateTimeLabel(when),
                          if (ride['dropAddress']
                                  ?.toString()
                                  .trim()
                                  .isNotEmpty ==
                              true)
                            ride['dropAddress'].toString().trim(),
                        ].join('  •  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 15,
                  color: AppColors.muted,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Form pieces
// ─────────────────────────────────────────────────────────────────────────────

/// Bold label above a field, with the shared error treatment underneath.
/// Mirrors [OnboardingLabeledField] for fields that are not text inputs.
class _FieldLabel extends StatelessWidget {
  const _FieldLabel({required this.label, required this.child, this.error});

  final String label;
  final Widget child;
  final String? error;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: AppColors.dark,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        child,
        if (error != null) OnboardingFieldError(message: error!),
      ],
    );
  }
}

class _SelectorBox extends StatelessWidget {
  const _SelectorBox({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.isPlaceholder,
    required this.trailingLabel,
    required this.onTap,
    this.hasError = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool isPlaceholder;
  final String trailingLabel;
  final VoidCallback? onTap;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: onboardingBoxDecoration(hasError: hasError),
        child: Row(
          children: [
            Icon(icon, size: 22, color: AppColors.dark),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: isPlaceholder
                        ? onboardingHintStyle
                        : onboardingInputStyle,
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                        height: 1.3,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              trailingLabel,
              style: const TextStyle(
                color: AppColors.primaryDark,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
