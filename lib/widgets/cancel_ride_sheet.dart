import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../constants/cancel_reasons.dart';
import '../core/api_exception.dart';

/// Ride statuses that mean the trip is already under way or over.
const _pastPickupStatuses = {
  'ONGOING',
  'IN_PROGRESS',
  'STARTED',
  'COMPLETED',
  'CANCELLED',
};

/// Whether [ride] is still in the window where the driver may cancel it:
/// accepted, but the rider's OTP not yet verified and the trip not started.
///
/// The ride map handed to the pre-trip screen is often the original offer,
/// whose status still reads SEARCHING after the driver accepts — so this rules
/// out the statuses that are too late rather than listing the ones in time.
bool canDriverCancelRide(Map<String, dynamic>? ride) {
  if (ride == null) return false;
  final status = ride['status']?.toString().trim().toUpperCase() ?? '';
  if (_pastPickupStatuses.contains(status)) return false;
  final pickupStatus =
      ride['pickupStatus']?.toString().trim().toUpperCase() ?? '';
  if (pickupStatus == 'PICKED_UP') return false;
  final startedAt = ride['startedAt']?.toString().trim() ?? '';
  return startedAt.isEmpty || startedAt == 'null';
}

/// Asks the driver why they are cancelling, then cancels.
///
/// [onConfirm] sends the cancellation with the chosen reason and throws an
/// [ApiException] when it fails. The sheet then stays open with the reason
/// still selected and the server's message shown, so the driver can retry.
///
/// Resolves to true once [onConfirm] has succeeded, and false when the driver
/// backs out.
Future<bool> showCancelRideSheet(
  BuildContext context, {
  required Future<void> Function(String reason) onConfirm,
}) async {
  final cancelled = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => CancelRideSheet(onConfirm: onConfirm),
  );
  return cancelled ?? false;
}

class CancelRideSheet extends StatefulWidget {
  final Future<void> Function(String reason) onConfirm;

  const CancelRideSheet({super.key, required this.onConfirm});

  @override
  State<CancelRideSheet> createState() => _CancelRideSheetState();
}

class _CancelRideSheetState extends State<CancelRideSheet> {
  final TextEditingController _otherController = TextEditingController();

  String? _selected;
  bool _submitting = false;
  String? _error;

  bool get _isOther => _selected == DriverCancelReasons.other;

  /// What goes to the server: the preset as written, or the driver's own
  /// words for "Other".
  String get _reason =>
      _isOther ? _otherController.text.trim() : (_selected ?? '');

  bool get _canConfirm => !_submitting && _reason.isNotEmpty;

  @override
  void dispose() {
    _otherController.dispose();
    super.dispose();
  }

  void _select(String option) {
    if (_submitting) return;
    setState(() {
      _selected = option;
      _error = null;
    });
  }

  Future<void> _confirm() async {
    if (!_canConfirm) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      await widget.onConfirm(_reason);
      if (!mounted) return;
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.message;
      });
    } catch (e) {
      // Everything the API layer fails with is an ApiException, handled above
      // with its own driver-facing copy. Only a genuine defect lands here.
      debugPrint('Ride cancellation failed: $e');
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = 'Could not cancel this ride. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Held open while the request is in flight: back and a tap outside are
    // refused, and a drag is claimed here before the sheet can act on it
    // (the sheet's own drag-to-close ignores PopScope). Otherwise a success
    // could land with nothing left to report it, or an error with nowhere to
    // show it.
    return PopScope(
      canPop: !_submitting,
      child: GestureDetector(
        onVerticalDragStart: _submitting ? (_) {} : null,
        child: Container(
          decoration: const BoxDecoration(
            color: AppColors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 12),
                height: 4,
                width: 40,
                decoration: BoxDecoration(
                  color: AppColors.line,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _header(),
                      const SizedBox(height: 18),
                      for (final option in DriverCancelReasons.all) ...[
                        _ReasonTile(
                          label: option,
                          selected: option == _selected,
                          enabled: !_submitting,
                          onTap: () => _select(option),
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (_isOther) ...[
                        const SizedBox(height: 2),
                        _otherField(),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 10),
                        _ErrorBanner(message: _error!),
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  24,
                  8,
                  24,
                  MediaQuery.paddingOf(context).bottom + 16,
                ),
                child: _actions(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Column(
      children: [
        Container(
          height: 64,
          width: 64,
          decoration: BoxDecoration(
            color: AppColors.red.withValues(alpha: .10),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.cancel_rounded,
            color: AppColors.red,
            size: 32,
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Cancel this ride?',
          style: TextStyle(
            fontWeight: FontWeight.w900,
            fontSize: 20,
            color: Color(0xFF1A1A1A),
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          "Tell us why you're cancelling.",
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.muted, fontSize: 14, height: 1.5),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: AppColors.primaryLight,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: AppColors.primary.withValues(alpha: .35),
            ),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 14,
                color: AppColors.primaryDark,
              ),
              SizedBox(width: 6),
              Flexible(
                child: Text(
                  'Frequent cancellations may affect your account',
                  style: TextStyle(
                    color: AppColors.primaryDark,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _otherField() {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: AppColors.line),
    );

    return TextField(
      controller: _otherController,
      autofocus: true,
      enabled: !_submitting,
      minLines: 2,
      maxLines: 4,
      maxLength: DriverCancelReasons.otherMaxLength,
      textCapitalization: TextCapitalization.sentences,
      // Rebuilds so Cancel Ride enables as soon as there is text.
      onChanged: (_) => setState(() => _error = null),
      style: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: Color(0xFF1A1A1A),
      ),
      decoration: InputDecoration(
        hintText: 'Tell us what happened',
        hintStyle: const TextStyle(color: AppColors.hint, fontSize: 14),
        filled: true,
        fillColor: AppColors.white,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: border,
        enabledBorder: border,
        disabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: const BorderSide(color: AppColors.red, width: 1.5),
        ),
      ),
    );
  }

  Widget _actions() {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              side: const BorderSide(color: AppColors.line),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            onPressed: _submitting ? null : () => Navigator.pop(context, false),
            child: const Text(
              'Keep Ride',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.muted,
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.red,
              foregroundColor: AppColors.white,
              disabledBackgroundColor: AppColors.red.withValues(alpha: .35),
              disabledForegroundColor: AppColors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            onPressed: _canConfirm ? _confirm : null,
            child: _submitting
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.white,
                    ),
                  )
                : const Text(
                    'Cancel Ride',
                    style: TextStyle(fontWeight: FontWeight.w900),
                  ),
          ),
        ),
      ],
    );
  }
}

class _ReasonTile extends StatelessWidget {
  const _ReasonTile({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      button: true,
      child: Material(
        color: selected
            ? AppColors.red.withValues(alpha: .06)
            : AppColors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? AppColors.red : AppColors.line,
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 20,
                  color: selected ? AppColors.red : AppColors.hint,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: const Color(0xFF1A1A1A),
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.red.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: AppColors.red,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: AppColors.red,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
