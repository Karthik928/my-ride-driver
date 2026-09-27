import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../constants/app_colors.dart';
import '../constants/app_routes.dart';
import '../services/storage_service.dart';
import '../widgets/onboarding_ui.dart';

class LanguageOption {
  final String code;
  final String nativeName;
  final String englishName;

  const LanguageOption({
    required this.code,
    required this.nativeName,
    required this.englishName,
  });
}

/// The languages the app offers, shared with the Profile screen's picker.
const List<LanguageOption> appLanguages = [
  LanguageOption(code: 'en', nativeName: 'English', englishName: 'English'),
  LanguageOption(code: 'te', nativeName: 'తెలుగు', englishName: 'Telugu'),
  LanguageOption(code: 'hi', nativeName: 'हिंदी', englishName: 'Hindi'),
];

/// Shown once, right after the splash, before login.
/// The choice is persisted via [StorageService.saveLanguage].
class LanguageScreen extends StatefulWidget {
  const LanguageScreen({super.key});

  @override
  State<LanguageScreen> createState() => _LanguageScreenState();
}

class _LanguageScreenState extends State<LanguageScreen> {
  static const List<LanguageOption> languages = appLanguages;

  String selectedCode = languages.first.code;
  bool isSaving = false;

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: AppColors.white,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(height: constraints.maxHeight * .08),

                      Center(
                        child: Image.asset(
                          'assets/icons/car_big.png',
                          width: 96,
                          height: 109,
                          fit: BoxFit.contain,
                        ),
                      ),

                      const SizedBox(height: 34),

                      const Text(
                        'Choose your language',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppColors.dark,
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),

                      const SizedBox(height: 10),

                      const Text(
                        'You can change this later in settings',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppColors.muted,
                          fontSize: 15,
                          fontWeight: FontWeight.w400,
                          height: 1.45,
                        ),
                      ),

                      const SizedBox(height: 34),

                      for (final language in languages) ...[
                        _LanguageTile(
                          language: language,
                          selected: language.code == selectedCode,
                          onTap: isSaving
                              ? null
                              : () => setState(
                                  () => selectedCode = language.code,
                                ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      const SizedBox(height: 18),

                      OnboardingPrimaryButton(
                        label: 'Continue',
                        isLoading: isSaving,
                        onPressed: _continue,
                      ),

                      const SizedBox(height: 32),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _continue() async {
    if (isSaving) return;
    setState(() => isSaving = true);

    try {
      // Never leave the driver stuck behind the spinner if storage stalls.
      await StorageService.saveLanguage(
        selectedCode,
      ).timeout(const Duration(seconds: 3));
    } catch (error) {
      debugPrint('Failed to save language: $error');
    }

    if (!mounted) return;
    Navigator.pushReplacementNamed(context, AppRoutes.login);
  }
}

class _LanguageTile extends StatelessWidget {
  const _LanguageTile({
    required this.language,
    required this.selected,
    required this.onTap,
  });

  final LanguageOption language;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        decoration: BoxDecoration(
          color: selected ? AppColors.primaryLight : AppColors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.line,
            width: selected ? 1.6 : 1.2,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    language.nativeName,
                    style: const TextStyle(
                      color: AppColors.dark,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (language.nativeName != language.englishName) ...[
                    const SizedBox(height: 2),
                    Text(
                      language.englishName,
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? AppColors.primary : AppColors.white,
                border: Border.all(
                  color: selected ? AppColors.primary : AppColors.line,
                  width: 1.6,
                ),
              ),
              child: selected
                  ? const Icon(
                      Icons.check_rounded,
                      size: 15,
                      color: AppColors.onPrimary,
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
