import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../constants/app_routes.dart';
import '../models/auth_models.dart';
import '../core/api_exception.dart';
import '../services/api_service.dart';
import '../widgets/onboarding_ui.dart';

/// Registration step 1 — name, gender, email and city.
///
/// No photo is taken here. The API wants an avatar as well as a KYC selfie,
/// but asking a driver to shoot their face twice in one sign-up is a step
/// nobody understands: the selfie from step 4 is sent as both.
///
/// Nothing is sent from here either: the details are collected into a
/// [DriverRegistrationDraft] and carried through the remaining steps, which
/// the review screen submits in one POST /api/drivers/register call.
class ProfileBasicScreen extends StatefulWidget {
  const ProfileBasicScreen({super.key});

  @override
  State<ProfileBasicScreen> createState() => _ProfileBasicScreenState();
}

class _ProfileBasicScreenState extends State<ProfileBasicScreen> {
  static const List<({String value, String label})> _genders = [
    (value: 'MALE', label: 'Male'),
    (value: 'FEMALE', label: 'Female'),
    (value: 'OTHER', label: 'Other'),
  ];

  final ApiService apiService = ApiService();

  final nameController = TextEditingController();
  final emailController = TextEditingController();

  String? selectedGender;
  CityOption? selectedCity;

  List<CityOption> cities = const [];
  bool isLoadingCities = false;
  String? citiesError;

  String? _nameError;
  String? _genderError;
  String? _emailError;
  String? _cityError;

  bool _restoredDraft = false;

  DriverRegistrationDraft _draft = const DriverRegistrationDraft();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_restoredDraft) return;
    _restoredDraft = true;

    final args = ModalRoute.of(context)?.settings.arguments as Map?;
    final incoming = args?['draft'];
    final token = args?['token']?.toString() ?? ApiService.authToken ?? '';
    final session = DriverRegistrationSession.draft;

    if (incoming is DriverRegistrationDraft) {
      _draft = incoming;
    } else if (session != null && (token.isEmpty || session.token == token)) {
      // Re-entering an unfinished registration for the same driver.
      _draft = session;
    } else {
      _draft = DriverRegistrationDraft(
        phone: args?['phone']?.toString() ?? '',
        token: token,
      );
      DriverRegistrationSession.draft = _draft;
    }

    // Re-entering the flow should not wipe what the driver already typed.
    nameController.text = _draft.name;
    emailController.text = _draft.email;
    selectedGender = _draft.gender.isEmpty ? null : _draft.gender;

    _loadCities();
  }

  @override
  void dispose() {
    nameController.dispose();
    emailController.dispose();
    super.dispose();
  }

  String get _token =>
      _draft.token.isNotEmpty ? _draft.token : (ApiService.authToken ?? '');

  @override
  Widget build(BuildContext context) {
    return OnboardingScaffold(
      title: 'Let’s complete your profile',
      subtitle: 'Tell us a few details about you',
      step: 1,
      children: [
        OnboardingInlineField(
          icon: Icons.person_outline_rounded,
          label: 'Full Name',
          error: _nameError,
          child: TextField(
            controller: nameController,
            textCapitalization: TextCapitalization.words,
            keyboardType: TextInputType.name,
            textInputAction: TextInputAction.next,
            maxLength: 50,
            style: onboardingInputStyle,
            decoration: onboardingInputDecoration('Enter your full name'),
            onChanged: (_) => setState(() => _nameError = null),
          ),
        ),

        const SizedBox(height: 16),

        OnboardingInlineField(
          icon: Icons.wc_rounded,
          label: 'Gender',
          error: _genderError,
          child: OnboardingDropdown<String>(
            value: selectedGender,
            hint: 'Select your gender',
            items: _genders
                .map(
                  (g) => DropdownMenuItem<String>(
                    value: g.value,
                    child: Text(g.label),
                  ),
                )
                .toList(),
            onChanged: (value) => setState(() {
              selectedGender = value;
              _genderError = null;
            }),
          ),
        ),

        const SizedBox(height: 16),

        OnboardingInlineField(
          icon: Icons.mail_outline_rounded,
          label: 'Email (Optional)',
          error: _emailError,
          child: TextField(
            controller: emailController,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.done,
            maxLength: 80,
            style: onboardingInputStyle,
            decoration: onboardingInputDecoration('Enter your email'),
            onChanged: (_) => setState(() => _emailError = null),
          ),
        ),

        const SizedBox(height: 16),

        OnboardingInlineField(
          icon: Icons.location_on_outlined,
          label: 'City',
          error: _cityError,
          child: _buildCityField(),
        ),

        const SizedBox(height: 32),

        OnboardingPrimaryButton(label: 'Next', onPressed: _continue),
      ],
    );
  }

  // ─── City ──────────────────────────────────────────────────────────────────

  Widget _buildCityField() {
    if (isLoadingCities) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: 15,
              height: 15,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 10),
            Text('Loading cities...', style: onboardingHintStyle),
          ],
        ),
      );
    }

    if (citiesError != null) {
      return Row(
        children: [
          Expanded(
            child: Text(
              citiesError!,
              style: const TextStyle(
                color: AppColors.red,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          TextButton(
            onPressed: _loadCities,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.navyLight,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Retry'),
          ),
        ],
      );
    }

    return OnboardingDropdown<CityOption>(
      value: selectedCity,
      hint: 'Select your city',
      items: cities
          .map(
            (city) => DropdownMenuItem<CityOption>(
              value: city,
              child: Text(city.name),
            ),
          )
          .toList(),
      onChanged: (value) => setState(() {
        selectedCity = value;
        _cityError = null;
      }),
    );
  }

  Future<void> _loadCities() async {
    if (isLoadingCities) return;

    final token = _token;
    if (token.isEmpty) {
      setState(() => citiesError = 'Session expired. Please log in again.');
      return;
    }

    setState(() {
      isLoadingCities = true;
      citiesError = null;
    });

    try {
      final result = await apiService.getCities(token);
      if (!mounted) return;

      setState(() {
        cities = result;
        // Dropdown values are matched by identity, so a city kept in the draft
        // has to be resolved back to the instance in this list.
        selectedCity = _draft.cityId.isEmpty
            ? null
            : result.where((city) => city.id == _draft.cityId).firstOrNull;
        citiesError = result.isEmpty ? 'No cities available right now.' : null;
      });
    } on ApiException catch (error) {
      if (mounted) setState(() => citiesError = error.message);
    } catch (error) {
      debugPrint('Loading cities failed: $error');
      if (mounted) setState(() => citiesError = 'Could not load cities.');
    } finally {
      if (mounted) setState(() => isLoadingCities = false);
    }
  }

  // ─── Validation and hand-off ───────────────────────────────────────────────

  bool _validate() {
    final name = nameController.text.trim();
    final email = emailController.text.trim();

    String? nameError;
    String? genderError;
    String? emailError;
    String? cityError;

    if (name.isEmpty) {
      nameError = 'Full name is required';
    } else if (name.length < 3) {
      nameError = 'Name must be at least 3 characters';
    } else if (!RegExp(r"^[a-zA-Z\s'.-]+$").hasMatch(name)) {
      nameError = 'Name can only contain letters and spaces';
    }

    if (selectedGender == null) {
      genderError = 'Please select your gender';
    }

    if (email.isNotEmpty &&
        !RegExp(
          r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
        ).hasMatch(email)) {
      emailError = 'Enter a valid email address';
    }

    if (selectedCity == null) {
      cityError = 'Please select your city';
    }

    setState(() {
      _nameError = nameError;
      _genderError = genderError;
      _emailError = emailError;
      _cityError = cityError;
    });

    return nameError == null &&
        genderError == null &&
        emailError == null &&
        cityError == null;
  }

  void _continue() {
    FocusScope.of(context).unfocus();

    if (!_validate()) return;

    if (_token.isEmpty) {
      _showMessage('Session expired. Please log in again.');
      return;
    }

    // Merge onto the live draft: stepping back here must not drop the
    // documents and vehicle details the later screens already collected.
    _draft = (DriverRegistrationSession.draft ?? _draft).copyWith(
      token: _token,
      name: nameController.text.trim(),
      gender: selectedGender,
      email: emailController.text.trim(),
      cityId: selectedCity?.id,
      cityName: selectedCity?.name,
    );
    DriverRegistrationSession.draft = _draft;

    Navigator.pushNamed(
      context,
      AppRoutes.uploadDocuments,
      arguments: {'draft': _draft},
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
