import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../constants/app_colors.dart';

/// Shared building blocks for the four driver-onboarding steps:
/// navy header with a step indicator, white body, and the field styles
/// used across the profile / documents / vehicle / selfie screens.

const int kOnboardingSteps = 5;

class OnboardingScaffold extends StatelessWidget {
  const OnboardingScaffold({
    super.key,
    required this.title,
    required this.subtitle,
    required this.children,
    this.step = 0,
    this.totalSteps = kOnboardingSteps,
    this.showBack = true,
    this.onBack,
    this.onRefresh,
    this.compact = false,
  });

  final String title;
  final String subtitle;

  /// Body content, laid out in a scrollable column.
  final List<Widget> children;

  /// 1-based current step. 0 hides the indicator.
  final int step;
  final int totalSteps;
  final bool showBack;
  final VoidCallback? onBack;

  /// When set, the body becomes pull-to-refresh.
  final Future<void> Function()? onRefresh;

  /// Swaps the tall navy header for an ordinary [AppBar].
  ///
  /// The big header earns its space on the wizard steps, where it carries the
  /// progress dots. On a screen that only has a title to show it is a third of
  /// the phone spent on one line of text, so those screens opt out and the
  /// subtitle moves into the body.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (compact) return _buildCompactScaffold(context);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: AppColors.white,
        body: Column(
          children: [
            _OnboardingHeader(
              title: title,
              subtitle: subtitle,
              step: step,
              totalSteps: totalSteps,
              showBack: showBack,
              onBack: onBack,
            ),
            Expanded(child: SafeArea(top: false, child: _buildBody())),
          ],
        ),
      ),
    );
  }
}

extension on OnboardingScaffold {
  Widget _buildCompactScaffold(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: AppBar(
        backgroundColor: AppColors.navy,
        foregroundColor: AppColors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        automaticallyImplyLeading: false,
        leading: showBack
            ? IconButton(
                onPressed: onBack ?? () => Navigator.maybePop(context),
                splashRadius: 22,
                icon: const Icon(
                  Icons.arrow_back_ios_new_rounded,
                  color: AppColors.white,
                  size: 20,
                ),
              )
            : null,
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: AppColors.white,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        systemOverlayStyle: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
        ),
      ),
      body: SafeArea(top: false, child: _buildBody(inlineSubtitle: true)),
    );
  }

  Widget _buildBody({bool inlineSubtitle = false}) {
    final scrollView = SingleChildScrollView(
      physics: onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(24, inlineSubtitle ? 20 : 28, 24, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The header's subtitle has nowhere to live in compact mode, so it
          // leads the body instead of being dropped.
          if (inlineSubtitle && subtitle.isNotEmpty) ...[
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 14,
                fontWeight: FontWeight.w500,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 4),
          ],
          ...children,
        ],
      ),
    );

    if (onRefresh == null) return scrollView;

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: onRefresh!,
      child: scrollView,
    );
  }
}

class _OnboardingHeader extends StatelessWidget {
  const _OnboardingHeader({
    required this.title,
    required this.subtitle,
    required this.step,
    required this.totalSteps,
    required this.showBack,
    required this.onBack,
  });

  final String title;
  final String subtitle;
  final int step;
  final int totalSteps;
  final bool showBack;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: AppColors.navy,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 20, 8, 34),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 46,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 48),
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (showBack)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: IconButton(
                          onPressed:
                              onBack ?? () => Navigator.maybePop(context),
                          splashRadius: 22,
                          icon: const Icon(
                            Icons.arrow_back_ios_new_rounded,
                            color: AppColors.white,
                            size: 20,
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              if (subtitle.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Text(
                    subtitle,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.white.withValues(alpha: .78),
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                      height: 1.45,
                    ),
                  ),
                ),

              if (step > 0) ...[
                const SizedBox(height: 26),
                OnboardingStepDots(current: step, total: totalSteps),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Row of connected dots showing onboarding progress.
class OnboardingStepDots extends StatelessWidget {
  const OnboardingStepDots({
    super.key,
    required this.current,
    this.total = kOnboardingSteps,
  });

  final int current;
  final int total;

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];

    for (var i = 1; i <= total; i++) {
      final reached = i <= current;
      items.add(
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: AppColors.navy,
            border: Border.all(
              color: reached ? AppColors.primary : AppColors.white,
              width: 2,
            ),
          ),
        ),
      );

      if (i < total) {
        items.add(
          Container(
            width: 34,
            height: 2,
            color: i < current ? AppColors.primary : AppColors.white,
          ),
        );
      }
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: items,
    );
  }
}

/// Full-width gold CTA with navy text.
class OnboardingPrimaryButton extends StatelessWidget {
  const OnboardingPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: ElevatedButton(
        onPressed: isLoading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: AppColors.onPrimary,
          disabledBackgroundColor: AppColors.primary.withValues(alpha: .55),
          disabledForegroundColor: AppColors.onPrimary.withValues(alpha: .6),
          elevation: 0,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: isLoading
            ? const SizedBox(
                height: 22,
                width: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: AppColors.onPrimary,
                ),
              )
            : Text(
                label,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppColors.onPrimary,
                ),
              ),
      ),
    );
  }
}

/// Bordered box holding a leading icon, a bold label and the input below it.
/// Used on the profile step.
class OnboardingInlineField extends StatelessWidget {
  const OnboardingInlineField({
    super.key,
    required this.icon,
    required this.label,
    required this.child,
    this.error,
  });

  final IconData icon;
  final String label;
  final Widget child;
  final String? error;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: onboardingBoxDecoration(hasError: error != null),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(icon, size: 22, color: AppColors.dark),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        color: AppColors.dark,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    child,
                  ],
                ),
              ),
            ],
          ),
        ),
        if (error != null) OnboardingFieldError(message: error!),
      ],
    );
  }
}

/// Label above a bordered input box. Used on the vehicle step.
class OnboardingLabeledField extends StatelessWidget {
  const OnboardingLabeledField({
    super.key,
    required this.label,
    required this.child,
    this.error,
  });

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
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          decoration: onboardingBoxDecoration(hasError: error != null),
          child: child,
        ),
        if (error != null) OnboardingFieldError(message: error!),
      ],
    );
  }
}

class OnboardingFieldError extends StatelessWidget {
  const OnboardingFieldError({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, left: 4),
      child: Text(
        message,
        style: const TextStyle(
          color: AppColors.red,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// Dropdown styled to sit inside [OnboardingLabeledField] /
/// [OnboardingInlineField] without its own borders.
class OnboardingDropdown<T> extends StatelessWidget {
  const OnboardingDropdown({
    super.key,
    required this.value,
    required this.hint,
    required this.items,
    required this.onChanged,
  });

  final T? value;
  final String hint;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButton<T>(
      value: value,
      isExpanded: true,
      isDense: true,
      underline: const SizedBox.shrink(),
      borderRadius: BorderRadius.circular(12),
      dropdownColor: AppColors.white,
      icon: const Icon(
        Icons.keyboard_arrow_down_rounded,
        color: AppColors.dark,
        size: 24,
      ),
      hint: Text(hint, style: onboardingHintStyle),
      style: const TextStyle(
        color: AppColors.dark,
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
      items: items,
      onChanged: onChanged,
    );
  }
}

// ─── Shared styles ────────────────────────────────────────────────────────────

const TextStyle onboardingHintStyle = TextStyle(
  color: AppColors.hint,
  fontSize: 15,
  fontWeight: FontWeight.w400,
);

const TextStyle onboardingInputStyle = TextStyle(
  color: AppColors.dark,
  fontSize: 15,
  fontWeight: FontWeight.w600,
);

BoxDecoration onboardingBoxDecoration({bool hasError = false}) {
  return BoxDecoration(
    color: AppColors.white,
    borderRadius: BorderRadius.circular(12),
    border: Border.all(
      color: hasError ? AppColors.red : AppColors.line,
      width: hasError ? 1.4 : 1.2,
    ),
  );
}

/// Borderless [InputDecoration] for text inputs placed inside the boxes above.
InputDecoration onboardingInputDecoration(String hint) {
  return InputDecoration(
    hintText: hint,
    hintStyle: onboardingHintStyle,
    isDense: true,
    filled: false,
    contentPadding: const EdgeInsets.symmetric(vertical: 6),
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    errorBorder: InputBorder.none,
    focusedErrorBorder: InputBorder.none,
    counterText: '',
  );
}

// ─── Image source sheet ───────────────────────────────────────────────────────

/// Camera / gallery chooser shared by the document upload step and the
/// re-upload flow on the verification screen. Resolves to the picked source,
/// or null when the driver dismisses the sheet.
Future<ImageSource?> showOnboardingImageSourceSheet(
  BuildContext context, {
  required String title,
  String subtitle = 'JPG or PNG',
}) {
  return showModalBottomSheet<ImageSource>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => Container(
      padding: const EdgeInsets.fromLTRB(24, 10, 24, 28),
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
              margin: const EdgeInsets.only(bottom: 20),
              decoration: BoxDecoration(
                color: AppColors.line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppColors.dark,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.muted,
                fontWeight: FontWeight.w400,
              ),
            ),
            const SizedBox(height: 20),
            _ImageSourceOption(
              icon: Icons.photo_camera_outlined,
              label: 'Take Photo',
              onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
            ),
            const SizedBox(height: 10),
            _ImageSourceOption(
              icon: Icons.photo_library_outlined,
              label: 'Choose from Gallery',
              onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ImageSourceOption extends StatelessWidget {
  const _ImageSourceOption({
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
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: onboardingBoxDecoration(),
        child: Row(
          children: [
            Icon(icon, size: 22, color: AppColors.dark),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppColors.dark,
                ),
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppColors.muted,
              size: 22,
            ),
          ],
        ),
      ),
    );
  }
}
