import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../constants/app_routes.dart';
import '../models/support_models.dart';
import '../services/api_service.dart';
import '../widgets/support_ui.dart';
import '../widgets/ui.dart';
import 'create_support_ticket_screen.dart';
import 'faqs_screen.dart';
import 'support_categories_screen.dart';

/// Help & Support hub.
///
/// The contact channels and the FAQ count come from
/// GET /api/driver/help-support — nothing on this screen is hardcoded. The
/// ticket section does not wait for that call: raising a complaint has to work
/// even when the contact details fail to load.
class SupportScreen extends StatefulWidget {
  const SupportScreen({super.key});

  @override
  State<SupportScreen> createState() => _SupportScreenState();
}

class _SupportScreenState extends State<SupportScreen> {
  final ApiService _apiService = ApiService();

  HelpSupportInfo? _info;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final info = await _apiService.getHelpSupport(
        token: ApiService.authToken,
      );

      if (!mounted) return;
      setState(() {
        _info = info;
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
    final info = _info;

    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: const DriverAppBar(title: "Help & Support", showBack: true),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              // ── Hero ─────────────────────────────────────────
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(20, 26, 20, 28),
                decoration: BoxDecoration(
                  color: AppColors.navy,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.support_agent_rounded,
                        color: AppColors.primary,
                        size: 34,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      "How can we help you?",
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      info == null
                          ? "Our support team is available 24/7"
                          : "${info.platformName} support is available 24/7",
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.white.withValues(alpha: .72),
                        fontSize: 14,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 26),

              const _SectionTitle("Support tickets"),

              const SizedBox(height: 12),

              _SupportTile(
                icon: Icons.confirmation_number_rounded,
                title: "My Support Tickets",
                subtitle: "Track your tickets and replies",
                onTap: () =>
                    Navigator.pushNamed(context, AppRoutes.supportTickets),
              ),
              const SizedBox(height: 12),
              _SupportTile(
                icon: Icons.report_problem_rounded,
                title: "Raise a Complaint",
                subtitle: "Payment, safety, account or ride issues",
                onTap: () => _startTicket(context),
              ),

              const SizedBox(height: 26),

              const _SectionTitle("Contact us"),

              const SizedBox(height: 12),

              ..._contactSection(info),

              const SizedBox(height: 26),

              const _SectionTitle("Questions"),

              const SizedBox(height: 12),

              _SupportTile(
                icon: Icons.help_rounded,
                title: "FAQs",
                subtitle: _faqSubtitle(info),
                // Waiting for the payload keeps the FAQ screen from opening
                // only to start the very same call over again.
                onTap: _isLoading && info == null ? null : () => _openFaqs(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _faqSubtitle(HelpSupportInfo? info) {
    if (info == null) {
      return _isLoading ? "Loading…" : "Frequently asked questions";
    }

    final count = info.faqs.length;
    if (count == 0) return "Frequently asked questions";

    return "$count frequently asked question${count == 1 ? '' : 's'}";
  }

  /// Contact rows, or the placeholder that stands in for them while the call
  /// is in flight or after it failed.
  List<Widget> _contactSection(HelpSupportInfo? info) {
    if (info == null) {
      if (_isLoading) return const [_ContactPlaceholder()];

      return [
        _ContactErrorCard(
          message: _error ?? 'Could not load contact details.',
          onRetry: _load,
        ),
      ];
    }

    if (!info.hasAnyContact) {
      return [
        _ContactErrorCard(
          message:
              'No contact channels are published right now. '
              'Raise a ticket and our team will reach out to you.',
          onRetry: _load,
        ),
      ];
    }

    return [
      // if (info.hasPhone) ...[
      //   _SupportTile(
      //     icon: Icons.call_rounded,
      //     title: "Call Support",
      //     subtitle: supportPhoneLabel(info.supportPhone),
      //     onTap: () => launchSupportUri(
      //       context,
      //       supportCallUri(info.supportPhone),
      //       failureMessage: 'No dialler app found on this device.',
      //     ),
      //   ),
      //   const SizedBox(height: 12),
      // ],
      if (info.hasWhatsApp) ...[
        _SupportTile(
          icon: Icons.chat_rounded,
          title: "WhatsApp Support",
          subtitle: supportPhoneLabel(info.whatsAppNumber),
          onTap: () => launchSupportUri(
            context,
            supportWhatsAppUri(
              info.whatsAppNumber,
              message: 'Hi ${info.platformName} Support, I need help with ',
            ),
            failureMessage: 'Could not open WhatsApp on this device.',
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (info.hasEmail)
        _SupportTile(
          icon: Icons.email_rounded,
          title: "Email Support",
          subtitle: info.supportEmail,
          onTap: () => launchSupportUri(
            context,
            supportEmailUri(
              info.supportEmail,
              subject: '${info.platformName} Driver Support',
            ),
            failureMessage: 'No email app found on this device.',
          ),
        ),
    ];
  }

  /// Hands the already-loaded payload to the FAQ screen so it renders without
  /// a second round trip.
  Future<void> _openFaqs() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => FaqsScreen(initialInfo: _info)),
    );
  }

  /// Complaint flow: choose a category, then fill in the ticket. Landing on
  /// the category picker first means the driver never has to know which of the
  /// backend's category codes their problem maps to.
  static Future<void> _startTicket(BuildContext context) async {
    final category = await Navigator.push<SupportCategory>(
      context,
      MaterialPageRoute(builder: (_) => const SupportCategoriesScreen()),
    );

    if (category == null || !context.mounted) return;

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CreateSupportTicketScreen(category: category),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: AppColors.dark,
        fontSize: 17,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

/// Skeleton rows shown while the contact details load, so the section keeps
/// its height instead of the list jumping when they arrive.
class _ContactPlaceholder extends StatelessWidget {
  const _ContactPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: List.generate(
        3,
        (index) => Container(
          height: 70,
          margin: EdgeInsets.only(bottom: index == 2 ? 0 : 12),
          decoration: BoxDecoration(
            color: AppColors.grey,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.line),
          ),
        ),
      ),
    );
  }
}

class _ContactErrorCard extends StatelessWidget {
  const _ContactErrorCard({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.grey,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 42,
            width: 42,
            decoration: BoxDecoration(
              color: AppColors.red.withValues(alpha: .12),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.wifi_off_rounded,
              color: AppColors.red,
              size: 20,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "Contact details unavailable",
                  style: TextStyle(
                    color: AppColors.dark,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  message,
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 6),
                InkWell(
                  onTap: onRetry,
                  borderRadius: BorderRadius.circular(6),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.refresh_rounded,
                          size: 16,
                          color: AppColors.primaryDark,
                        ),
                        SizedBox(width: 5),
                        Text(
                          "Try again",
                          style: TextStyle(
                            color: AppColors.primaryDark,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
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

class _SupportTile extends StatelessWidget {
  const _SupportTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.line),
        ),
        child: Row(
          children: [
            Container(
              height: 42,
              width: 42,
              decoration: BoxDecoration(
                color: AppColors.green.withValues(alpha: .12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: AppColors.green, size: 21),
            ),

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
                    style: const TextStyle(
                      color: AppColors.dark,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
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

            // Only actionable rows get an affordance.
            if (onTap != null)
              const Icon(
                Icons.arrow_forward_ios_rounded,
                size: 15,
                color: AppColors.muted,
              ),
          ],
        ),
      ),
    );
  }
}
