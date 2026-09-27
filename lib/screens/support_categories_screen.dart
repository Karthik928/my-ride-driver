import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../models/support_models.dart';
import '../services/api_service.dart';
import '../widgets/support_ui.dart';
import '../widgets/ui.dart';

/// Step one of raising a ticket: pick what the ticket is about.
///
/// Pops with the chosen [SupportCategory]; the create screen sends its `code`
/// to the API. The list always comes from the backend — nothing is hardcoded.
class SupportCategoriesScreen extends StatefulWidget {
  const SupportCategoriesScreen({
    super.key,
    this.selectedCode = '',
    this.previewCategories,
  });

  /// Code of the category already chosen, so re-opening the picker shows it
  /// as selected.
  final String selectedCode;

  /// Categories to render instead of calling the API. Used by widget tests
  /// and the screen gallery; null in the real app.
  @visibleForTesting
  final List<SupportCategory>? previewCategories;

  @override
  State<SupportCategoriesScreen> createState() =>
      _SupportCategoriesScreenState();
}

class _SupportCategoriesScreenState extends State<SupportCategoriesScreen> {
  final ApiService _apiService = ApiService();

  List<SupportCategory> _categories = const [];
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    final preview = widget.previewCategories;
    if (preview != null) {
      _categories = preview;
      _isLoading = false;
      return;
    }
    _load();
  }

  Future<void> _load() async {
    if (widget.previewCategories != null) return;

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
      final categories = await _apiService.getSupportCategories(token);
      if (!mounted) return;
      setState(() {
        _categories = categories;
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
    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: const DriverAppBar(title: 'What is it about?', showBack: true),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: _load,
          child: _body(),
        ),
      ),
    );
  }

  Widget _body() {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }

    if (_error != null) {
      return StateMessageView(
        icon: Icons.wifi_off_rounded,
        title: 'Could not load categories',
        message: _error!,
        onRetry: _load,
      );
    }

    if (_categories.isEmpty) {
      return StateMessageView(
        icon: Icons.inbox_rounded,
        title: 'No categories available',
        message:
            'Support categories are not set up right now. '
            'Please try again later or email us instead.',
        onRetry: _load,
      );
    }

    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
      itemCount: _categories.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        if (index == 0) {
          return const Padding(
            padding: EdgeInsets.only(bottom: 2),
            child: Text(
              'Choose the topic that fits your issue best. It helps us route '
              'your ticket to the right team.',
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 13,
                fontWeight: FontWeight.w400,
                height: 1.4,
              ),
            ),
          );
        }

        final category = _categories[index - 1];
        return _CategoryTile(
          category: category,
          isSelected: category.code == widget.selectedCode,
          onTap: () => Navigator.pop(context, category),
        );
      },
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    required this.category,
    required this.isSelected,
    required this.onTap,
  });

  final SupportCategory category;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primaryLight : AppColors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? AppColors.primary : AppColors.line,
            width: isSelected ? 1.4 : 1,
          ),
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
              child: Icon(
                _iconFor(category.code),
                color: AppColors.green,
                size: 21,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    category.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.dark,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (category.description.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      category.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w400,
                        height: 1.3,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              isSelected
                  ? Icons.check_circle_rounded
                  : Icons.arrow_forward_ios_rounded,
              size: isSelected ? 20 : 15,
              color: isSelected ? AppColors.primaryDark : AppColors.muted,
            ),
          ],
        ),
      ),
    );
  }

  /// Best-effort icon for a known category code. Unknown codes — the backend
  /// can add them at any time — fall back to a neutral one.
  static IconData _iconFor(String code) {
    switch (code.toUpperCase()) {
      case 'PAYMENT':
      case 'FARE_ISSUE':
        return Icons.payments_rounded;
      case 'SAFETY':
        return Icons.shield_rounded;
      case 'ACCOUNT':
        return Icons.person_rounded;
      case 'COMPLAINT':
      case 'DRIVER_BEHAVIOR':
        return Icons.report_problem_rounded;
      case 'VEHICLE_CONDITION':
        return Icons.directions_car_rounded;
      case 'TECHNICAL_GLITCH':
        return Icons.bug_report_rounded;
      default:
        return Icons.help_center_rounded;
    }
  }
}
