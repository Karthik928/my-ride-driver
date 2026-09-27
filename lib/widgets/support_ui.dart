import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants/app_colors.dart';
import '../models/support_models.dart';

/// Shared pieces of the driver support-ticket screens: the status and priority
/// pills, and the ticket-reference label that both the list and the detail
/// screen show.

/// Strips the `Exception: ` / `ApiException: ` prefix Dart adds, so a driver
/// never sees a type name. Mirrors the ride-history detail screen.
String readableSupportError(Object error) {
  final text = error.toString();
  final colon = text.indexOf(': ');
  if (colon > 0 && colon < 24) return text.substring(colon + 2);
  return text.isEmpty ? 'Something went wrong. Please try again.' : text;
}

Color supportStatusColor(String status) {
  switch (status.toUpperCase()) {
    case SupportTicketStatus.open:
      return AppColors.primaryDark;
    case SupportTicketStatus.inProgress:
      return AppColors.navyLight;
    case SupportTicketStatus.resolved:
      return AppColors.green;
    case SupportTicketStatus.closed:
      return AppColors.muted;
    default:
      return AppColors.muted;
  }
}

Color supportPriorityColor(String priority) {
  switch (priority.toUpperCase()) {
    case SupportTicketPriority.urgent:
    case SupportTicketPriority.high:
      return AppColors.red;
    case SupportTicketPriority.medium:
      return AppColors.primaryDark;
    default:
      return AppColors.muted;
  }
}

/// Small filled pill. Used for both status and priority so the two always read
/// as the same kind of label.
class SupportPill extends StatelessWidget {
  const SupportPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class SupportStatusPill extends StatelessWidget {
  const SupportStatusPill({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    return SupportPill(
      label: SupportTicketStatus.label(status),
      color: supportStatusColor(status),
    );
  }
}

class SupportPriorityPill extends StatelessWidget {
  const SupportPriorityPill({super.key, required this.priority});

  final String priority;

  @override
  Widget build(BuildContext context) {
    if (priority.trim().isEmpty) return const SizedBox.shrink();

    return SupportPill(
      label: SupportTicketPriority.label(priority),
      color: supportPriorityColor(priority),
      icon: Icons.flag_rounded,
    );
  }
}

/// `SUP-ABC123` in the monospace-ish treatment used wherever a ticket is
/// referenced.
class SupportTicketReference extends StatelessWidget {
  const SupportTicketReference({
    super.key,
    required this.reference,
    this.color = AppColors.muted,
  });

  final String reference;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (reference.isEmpty) return const SizedBox.shrink();

    return Text(
      reference,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: color,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: .3,
      ),
    );
  }
}

/// Date + time in the format the rest of the driver app uses for records
/// ("16 Sep 2026, 10:00 AM"). Falls back to an em dash when unknown.
String supportDateTimeLabel(DateTime? date) {
  if (date == null) return '—';

  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  final hour = date.hour > 12
      ? date.hour - 12
      : (date.hour == 0 ? 12 : date.hour);
  final minute = date.minute.toString().padLeft(2, '0');
  final period = date.hour >= 12 ? 'PM' : 'AM';

  return '${date.day} ${months[date.month - 1]} ${date.year}, '
      '$hour:$minute $period';
}

/// Relative label for list rows — "2h ago" reads faster than a full date when
/// scanning a list of tickets.
String supportRelativeLabel(DateTime? date) {
  if (date == null) return '—';

  final diff = DateTime.now().difference(date);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';

  return supportDateTimeLabel(date).split(',').first;
}

// ─────────────────────────────────────────────────────────────────────────────
// Contact channels
// ─────────────────────────────────────────────────────────────────────────────

/// Digits of an Indian support number with the country code in front, the
/// shape `tel:` and `wa.me` both want.
///
/// The backend sends bare 10-digit numbers ("9000000000"), but it is free to
/// send `+91…`, `0…` or an already-prefixed number instead, so each of those
/// is normalised rather than assumed away.
String supportDialDigits(String raw) {
  var digits = raw.replaceAll(RegExp(r'\D'), '');
  if (digits.isEmpty) return '';

  // Trunk prefix: 09000000000 → 9000000000.
  if (digits.length == 11 && digits.startsWith('0')) {
    digits = digits.substring(1);
  }

  if (digits.length == 10) return '91$digits';

  return digits;
}

/// `+91 90000 00000` — how a support number is shown to the driver.
String supportPhoneLabel(String raw) {
  final digits = supportDialDigits(raw);
  if (digits.isEmpty) return raw.trim();

  if (digits.length == 12 && digits.startsWith('91')) {
    final local = digits.substring(2);
    return '+91 ${local.substring(0, 5)} ${local.substring(5)}';
  }

  return '+$digits';
}

Uri supportCallUri(String phone) =>
    Uri(scheme: 'tel', path: '+${supportDialDigits(phone)}');

Uri supportEmailUri(String email, {String subject = 'MyRide Driver Support'}) {
  return Uri(
    scheme: 'mailto',
    path: email,
    query: 'subject=${Uri.encodeComponent(subject)}',
  );
}

/// WhatsApp deep link. `wa.me` is used rather than the `whatsapp://` scheme so
/// the link still resolves — in a browser — on a device without the app.
Uri supportWhatsAppUri(String number, {String message = ''}) {
  final text = message.trim();

  return Uri.https(
    'wa.me',
    '/${supportDialDigits(number)}',
    // An empty map still renders a trailing `?`; null leaves the URL clean.
    text.isEmpty ? null : {'text': text},
  );
}

/// Hands [uri] to the OS, showing [failureMessage] when nothing can open it —
/// a device with no dialler, no mail client or no WhatsApp.
Future<void> launchSupportUri(
  BuildContext context,
  Uri uri, {
  required String failureMessage,
}) async {
  var launched = false;
  try {
    launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (error) {
    debugPrint('Support launch failed ($uri): $error');
  }

  if (launched || !context.mounted) return;
  showSupportSnack(context, failureMessage);
}

/// The support screens' snack bar — floating, navy, rounded.
void showSupportSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        backgroundColor: AppColors.navy,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
}

/// Best-effort icon for a FAQ category code. The backend can add categories at
/// any time, so an unknown one falls back to a neutral icon.
IconData supportFaqCategoryIcon(String category) {
  switch (category.toUpperCase()) {
    case 'ONBOARDING':
      return Icons.how_to_reg_rounded;
    case 'DOCUMENTS':
      return Icons.description_rounded;
    case 'EARNINGS':
      return Icons.payments_rounded;
    case 'SUBSCRIPTIONS':
      return Icons.workspace_premium_rounded;
    case 'RIDES':
      return Icons.local_taxi_rounded;
    case 'SUPPORT':
      return Icons.support_agent_rounded;
    case 'SAFETY':
      return Icons.shield_rounded;
    case 'PAYMENTS':
      return Icons.account_balance_wallet_rounded;
    case 'ACCOUNT':
      return Icons.person_rounded;
    default:
      return Icons.help_center_rounded;
  }
}
