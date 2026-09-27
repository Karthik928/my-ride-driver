import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../models/support_models.dart';
import '../services/api_service.dart';
import '../widgets/support_ui.dart';
import '../widgets/ui.dart';

/// Frequently asked questions, from GET /api/driver/help-support.
///
/// Reached from the Help & Support screen, which usually already holds the
/// answer to that call and passes it in as [initialInfo] so the list renders
/// straight away. Opened on its own — from the `/faqs` route — it fetches for
/// itself. Nothing on this screen is hardcoded.
class FaqsScreen extends StatefulWidget {
  const FaqsScreen({super.key, this.initialInfo});

  /// Already-fetched help & support payload. When given, the screen shows it
  /// immediately; pull-to-refresh still goes back to the API.
  final HelpSupportInfo? initialInfo;

  @override
  State<FaqsScreen> createState() => _FaqsScreenState();
}

class _FaqsScreenState extends State<FaqsScreen> {
  final ApiService _apiService = ApiService();
  final TextEditingController _search = TextEditingController();

  HelpSupportInfo? _info;
  bool _isLoading = false;
  String? _error;

  /// null = "All"; otherwise a category code from the payload.
  String? _category;

  /// Id of the open FAQ — only one answer is expanded at a time, so long
  /// answers never push the rest of the list out of reach.
  String _expandedId = '';

  @override
  void initState() {
    super.initState();

    final initial = widget.initialInfo;
    if (initial != null) {
      _info = initial;
      // The first FAQ starts open: an accordion where everything is closed
      // reads as an empty screen on first glance.
      _expandedId = initial.faqs.isNotEmpty ? initial.faqs.first.id : '';
      return;
    }

    _isLoading = true;
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final info = await _apiService.getHelpSupport(
        token: ApiService.authToken,
      );

      if (!mounted) return;
      setState(() {
        _info = info;
        _isLoading = false;

        // A category that no longer exists would filter everything away.
        if (_category != null && !info.categories.contains(_category)) {
          _category = null;
        }
        if (_expandedId.isEmpty && info.faqs.isNotEmpty) {
          _expandedId = info.faqs.first.id;
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = readableSupportError(error);
        _isLoading = false;
      });
    }
  }

  /// FAQs left after the category chip and the search box.
  List<SupportFaq> get _visibleFaqs {
    final faqs = _info?.faqs ?? const <SupportFaq>[];
    final query = _search.text;
    final category = _category;

    return faqs
        .where((faq) => category == null || faq.category == category)
        .where((faq) => faq.matches(query))
        .toList();
  }

  void _toggle(SupportFaq faq) {
    setState(() => _expandedId = _expandedId == faq.id ? '' : faq.id);
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final hasFaqs = info != null && info.faqs.isNotEmpty;

    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: const DriverAppBar(title: 'FAQs', showBack: true),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasFaqs) ...[
              _SearchField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                onClear: () {
                  _search.clear();
                  setState(() {});
                },
              ),
              _CategoryFilterBar(
                categories: info.categories,
                selected: _category,
                onSelected: (value) => setState(() => _category = value),
              ),
            ],

            // Refreshing over a list that is already on screen.
            if (_isLoading && hasFaqs)
              const LinearProgressIndicator(
                minHeight: 2,
                color: AppColors.primary,
                backgroundColor: AppColors.line,
              ),

            Expanded(
              child: RefreshIndicator(
                color: AppColors.primary,
                onRefresh: _load,
                child: _body(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    final info = _info;

    if (_isLoading && info == null) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }

    if (_error != null && info == null) {
      return StateMessageView(
        icon: Icons.wifi_off_rounded,
        title: 'Could not load FAQs',
        message: _error!,
        onRetry: _load,
      );
    }

    if (info == null || info.faqs.isEmpty) {
      return StateMessageView(
        icon: Icons.help_center_rounded,
        title: 'No FAQs yet',
        message:
            'Answers to common questions will show up here. '
            'In the meantime, our support team is one message away.',
        onRetry: _load,
      );
    }

    final faqs = _visibleFaqs;

    if (faqs.isEmpty) {
      final query = _search.text.trim();

      return StateMessageView(
        icon: Icons.search_off_rounded,
        title: query.isEmpty ? 'Nothing in this topic' : 'No matching answers',
        message: query.isEmpty
            ? 'Pick another topic to see the rest of the questions.'
            : 'We could not find an answer for "$query". Try a different word, '
                  'or raise a ticket and our team will help you out.',
      );
    }

    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      itemCount: faqs.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        if (index == faqs.length) return _StillStuckCard(info: info);

        final faq = faqs[index];
        return _FaqCard(
          faq: faq,
          isExpanded: faq.id == _expandedId,
          onTap: () => _toggle(faq),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Search
// ─────────────────────────────────────────────────────────────────────────────

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final hasText = controller.text.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: AppColors.grey,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.line),
        ),
        child: Row(
          children: [
            const Icon(Icons.search_rounded, size: 20, color: AppColors.hint),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: controller,
                onChanged: onChanged,
                textInputAction: TextInputAction.search,
                style: const TextStyle(
                  color: AppColors.dark,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                ),
                decoration: const InputDecoration(
                  isDense: true,
                  filled: false,
                  hintText: 'Search for an answer',
                  hintStyle: TextStyle(
                    color: AppColors.hint,
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                  contentPadding: EdgeInsets.symmetric(vertical: 13),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
              ),
            ),
            if (hasText)
              InkWell(
                onTap: onClear,
                borderRadius: BorderRadius.circular(20),
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: AppColors.muted,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Category chips
// ─────────────────────────────────────────────────────────────────────────────

class _CategoryFilterBar extends StatelessWidget {
  const _CategoryFilterBar({
    required this.categories,
    required this.selected,
    required this.onSelected,
  });

  final List<String> categories;
  final String? selected;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    // One category is no choice at all.
    if (categories.length < 2) return const SizedBox(height: 8);

    return SizedBox(
      height: 56,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
        children: [
          _chip(label: 'All', value: null),
          for (final category in categories)
            _chip(label: supportCodeLabel(category), value: category),
        ],
      ),
    );
  }

  Widget _chip({required String label, required String? value}) {
    final isSelected = selected == value;

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => onSelected(value),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? AppColors.navy : AppColors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isSelected ? AppColors.navy : AppColors.line,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: isSelected ? AppColors.white : AppColors.muted,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// FAQ card
// ─────────────────────────────────────────────────────────────────────────────

class _FaqCard extends StatelessWidget {
  const _FaqCard({
    required this.faq,
    required this.isExpanded,
    required this.onTap,
  });

  final SupportFaq faq;
  final bool isExpanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        color: isExpanded ? AppColors.primaryLight : AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isExpanded ? AppColors.primary : AppColors.line,
          width: isExpanded ? 1.4 : 1,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      height: 38,
                      width: 38,
                      decoration: BoxDecoration(
                        color: isExpanded
                            ? AppColors.primary.withValues(alpha: .22)
                            : AppColors.green.withValues(alpha: .12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        supportFaqCategoryIcon(faq.category),
                        size: 19,
                        color: isExpanded
                            ? AppColors.primaryDark
                            : AppColors.green,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          faq.question,
                          style: const TextStyle(
                            color: AppColors.dark,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnimatedRotation(
                      duration: const Duration(milliseconds: 180),
                      turns: isExpanded ? .5 : 0,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 22,
                        color: isExpanded
                            ? AppColors.primaryDark
                            : AppColors.muted,
                      ),
                    ),
                  ],
                ),

                // The answer is built only while open, so a long list of FAQs
                // costs nothing for the ones nobody has tapped.
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  alignment: Alignment.topCenter,
                  child: !isExpanded
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(top: 12, left: 50),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                height: 1,
                                color: AppColors.primary.withValues(alpha: .3),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                faq.answer,
                                style: const TextStyle(
                                  color: AppColors.ink,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w400,
                                  height: 1.55,
                                ),
                              ),
                              if (faq.category.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                SupportPill(
                                  label: faq.categoryLabel,
                                  color: AppColors.navyLight,
                                  icon: Icons.sell_rounded,
                                ),
                              ],
                            ],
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

// ─────────────────────────────────────────────────────────────────────────────
// Footer
// ─────────────────────────────────────────────────────────────────────────────

/// Closing card: the answer was not on this screen, so hand over the contact
/// channels the same payload carried.
class _StillStuckCard extends StatelessWidget {
  const _StillStuckCard({required this.info});

  final HelpSupportInfo info;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
      decoration: BoxDecoration(
        color: AppColors.navy,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Still need help?',
            style: TextStyle(
              color: AppColors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            info.hasAnyContact
                ? 'Reach the ${info.platformName} support team directly.'
                : 'Raise a ticket from the Help & Support screen and our team '
                      'will get back to you.',
            style: TextStyle(
              color: AppColors.white.withValues(alpha: .72),
              fontSize: 13,
              fontWeight: FontWeight.w400,
              height: 1.4,
            ),
          ),
          if (info.hasAnyContact) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (info.hasPhone)
                  _ContactChip(
                    icon: Icons.call_rounded,
                    label: 'Call',
                    onTap: () => launchSupportUri(
                      context,
                      supportCallUri(info.supportPhone),
                      failureMessage: 'No dialler app found on this device.',
                    ),
                  ),
                if (info.hasWhatsApp)
                  _ContactChip(
                    icon: Icons.chat_rounded,
                    label: 'WhatsApp',
                    onTap: () => launchSupportUri(
                      context,
                      supportWhatsAppUri(
                        info.whatsAppNumber,
                        message:
                            'Hi ${info.platformName} Support, I need help with ',
                      ),
                      failureMessage: 'Could not open WhatsApp on this device.',
                    ),
                  ),
                if (info.hasEmail)
                  _ContactChip(
                    icon: Icons.email_rounded,
                    label: 'Email',
                    onTap: () => launchSupportUri(
                      context,
                      supportEmailUri(info.supportEmail),
                      failureMessage: 'No email app found on this device.',
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ContactChip extends StatelessWidget {
  const _ContactChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: .18)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: AppColors.primary),
            const SizedBox(width: 7),
            Text(
              label,
              style: const TextStyle(
                color: AppColors.white,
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
