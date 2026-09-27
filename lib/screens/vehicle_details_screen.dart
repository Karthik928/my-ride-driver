import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../constants/app_colors.dart';
import '../constants/app_routes.dart';
import '../models/auth_models.dart';
import '../core/api_exception.dart';
import '../services/api_service.dart';
import '../widgets/onboarding_ui.dart';

/// Registration step 3 — vehicle type, number, model, colour, the services the
/// driver accepts and which passengers they carry.
///
/// The vehicle type is picked from GET /api/drivers/vehicles so the draft can
/// carry the `vehicleTypeId` that POST /api/drivers/register expects.
class VehicleDetailsScreen extends StatefulWidget {
  const VehicleDetailsScreen({super.key});

  @override
  State<VehicleDetailsScreen> createState() => _VehicleDetailsScreenState();
}

class _VehicleDetailsScreenState extends State<VehicleDetailsScreen> {
  static const List<String> _colors = [
    'White',
    'Black',
    'Silver',
    'Grey',
    'Blue',
    'Red',
    'Green',
    'Yellow',
    'Yellow-Black',
    'Yellow-Green',
    'Brown',
    'Orange',
  ];

  static const List<({String value, String label})> _passengerPreferences = [
    (value: 'BOTH', label: 'All passengers'),
    (value: 'MALE', label: 'Male passengers only'),
    (value: 'FEMALE', label: 'Female passengers only'),
  ];

  /// Indian plates, without separators: TS09EA1234, MH12AB1234, DL1CAB1234.
  static final RegExp _plateRegex = RegExp(
    r'^([A-Z]{2})([0-9]{1,2})([A-Z]{1,3})([0-9]{4})$',
  );

  final ApiService apiService = ApiService();

  final vehicleNumberController = TextEditingController();
  final modelNameController = TextEditingController();

  VehicleType? selectedType;
  String? selectedColor;
  String? passengerPreference;

  List<VehicleType> vehicleTypes = const [];
  bool isLoadingTypes = false;
  String? typesError;

  /// Asked only for two/three wheelers.
  bool? parcelDelivery;

  /// Asked only for four wheelers.
  bool? intercity;

  String? _typeError;
  String? _numberError;
  String? _modelError;
  String? _colorError;
  String? _serviceError;
  String? _passengerError;

  bool _restoredDraft = false;

  DriverRegistrationDraft _draft = const DriverRegistrationDraft();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_restoredDraft) return;
    _restoredDraft = true;

    final args = ModalRoute.of(context)?.settings.arguments as Map?;
    final existing = args?['draft'] ?? DriverRegistrationSession.draft;
    if (existing is DriverRegistrationDraft) {
      _draft = existing;
      vehicleNumberController.text = _draft.vehicleNumber;
      modelNameController.text = _draft.modelName;
      selectedColor = _draft.modelColor.isEmpty ? null : _draft.modelColor;
      passengerPreference = _draft.passengerPreference.isEmpty
          ? null
          : _draft.passengerPreference;
    }

    _loadVehicleTypes();
  }

  @override
  void dispose() {
    vehicleNumberController.dispose();
    modelNameController.dispose();
    super.dispose();
  }

  String get _token =>
      _draft.token.isNotEmpty ? _draft.token : (ApiService.authToken ?? '');

  @override
  Widget build(BuildContext context) {
    return OnboardingScaffold(
      title: 'Verification Details',
      subtitle: 'Enter your vehicle information',
      step: 3,
      children: [
        OnboardingLabeledField(
          label: 'Vehicle Type',
          error: _typeError,
          child: _buildVehicleTypeField(),
        ),

        const SizedBox(height: 22),

        OnboardingLabeledField(
          label: 'Vehicle Number',
          error: _numberError,
          child: TextField(
            controller: vehicleNumberController,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.next,
            maxLength: 15,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9 ]')),
              _UpperCaseFormatter(),
            ],
            style: onboardingInputStyle,
            decoration: onboardingInputDecoration('Enter Vehicle Number'),
            onChanged: (_) => setState(() => _numberError = null),
          ),
        ),

        const SizedBox(height: 22),

        OnboardingLabeledField(
          label: 'Vehicle Model',
          error: _modelError,
          child: TextField(
            controller: modelNameController,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            maxLength: 40,
            style: onboardingInputStyle,
            decoration: onboardingInputDecoration('Enter Vehicle Model'),
            onChanged: (_) => setState(() => _modelError = null),
          ),
        ),

        const SizedBox(height: 22),

        OnboardingLabeledField(
          label: 'Vehicle Color',
          error: _colorError,
          child: OnboardingDropdown<String>(
            value: selectedColor,
            hint: 'Select Color',
            items: _colors
                .map(
                  (color) => DropdownMenuItem<String>(
                    value: color,
                    child: Text(color),
                  ),
                )
                .toList(),
            onChanged: (value) => setState(() {
              selectedColor = value;
              _colorError = null;
            }),
          ),
        ),

        if (selectedType != null) ...[
          const SizedBox(height: 22),

          OnboardingLabeledField(
            label: _isFourWheeler ? 'Intercity Rides' : 'Parcel Delivery',
            error: _serviceError,
            child: OnboardingDropdown<bool>(
              value: _isFourWheeler ? intercity : parcelDelivery,
              hint: _isFourWheeler
                  ? 'Do you accept intercity rides?'
                  : 'Do you accept parcel deliveries?',
              items: const [
                DropdownMenuItem(value: true, child: Text('Yes')),
                DropdownMenuItem(value: false, child: Text('No')),
              ],
              onChanged: (value) => setState(() {
                if (_isFourWheeler) {
                  intercity = value;
                } else {
                  parcelDelivery = value;
                }
                _serviceError = null;
              }),
            ),
          ),
        ],

        const SizedBox(height: 22),

        OnboardingLabeledField(
          label: 'Passenger Preference',
          error: _passengerError,
          child: OnboardingDropdown<String>(
            value: passengerPreference,
            hint: 'Who would you like to drive?',
            items: _passengerPreferences
                .map(
                  (preference) => DropdownMenuItem<String>(
                    value: preference.value,
                    child: Text(preference.label),
                  ),
                )
                .toList(),
            onChanged: (value) => setState(() {
              passengerPreference = value;
              _passengerError = null;
            }),
          ),
        ),

        const SizedBox(height: 34),

        OnboardingPrimaryButton(label: 'Continue', onPressed: _continue),
      ],
    );
  }

  // ─── Vehicle type ──────────────────────────────────────────────────────────

  Widget _buildVehicleTypeField() {
    if (isLoadingTypes) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            SizedBox(
              width: 15,
              height: 15,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 10),
            Text('Loading vehicle types...', style: onboardingHintStyle),
          ],
        ),
      );
    }

    if (typesError != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                typesError!,
                style: const TextStyle(
                  color: AppColors.red,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            TextButton(
              onPressed: _loadVehicleTypes,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.navyLight,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    return OnboardingDropdown<VehicleType>(
      value: selectedType,
      hint: 'Select Vehicle type',
      items: vehicleTypes
          .map(
            (type) => DropdownMenuItem<VehicleType>(
              value: type,
              child: Text(type.name),
            ),
          )
          .toList(),
      onChanged: (value) => setState(() {
        selectedType = value;
        _typeError = null;
        // The follow-up question depends on the vehicle class, so drop any
        // answer that belonged to the other one.
        parcelDelivery = null;
        intercity = null;
        _serviceError = null;
      }),
    );
  }

  Future<void> _loadVehicleTypes() async {
    if (isLoadingTypes) return;

    final token = _token;
    if (token.isEmpty) {
      setState(() => typesError = 'Session expired. Please log in again.');
      return;
    }

    setState(() {
      isLoadingTypes = true;
      typesError = null;
    });

    try {
      final result = await apiService.getVehicles(token);
      if (!mounted) return;

      setState(() {
        vehicleTypes = result;
        // Dropdown values are matched by identity, so a type kept in the draft
        // has to be resolved back to the instance in this list.
        selectedType = _draft.vehicleTypeId.isEmpty
            ? null
            : result
                  .where((type) => type.id == _draft.vehicleTypeId)
                  .firstOrNull;

        if (selectedType != null) {
          if (selectedType!.isTwoOrThreeWheeler) {
            parcelDelivery = _draft.acceptsParcel;
          } else {
            intercity = _draft.acceptsIntercity;
          }
        }

        typesError = result.isEmpty
            ? 'No vehicle types available right now.'
            : null;
      });
    } on ApiException catch (error) {
      if (mounted) setState(() => typesError = error.message);
    } catch (error) {
      debugPrint('Loading vehicle types failed: $error');
      if (mounted) setState(() => typesError = 'Could not load vehicle types.');
    } finally {
      if (mounted) setState(() => isLoadingTypes = false);
    }
  }

  /// Bikes and autos are asked about parcel delivery; everything else is asked
  /// about intercity rides.
  bool get _isFourWheeler =>
      selectedType != null && !selectedType!.isTwoOrThreeWheeler;

  /// Strips separators so the plate can be validated and re-formatted.
  String get _compactNumber => vehicleNumberController.text
      .replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')
      .toUpperCase();

  /// "TS09EA1234" -> "TS 09 EA 1234", matching the format the API expects.
  String _formattedNumber(String compact) {
    final match = _plateRegex.firstMatch(compact);
    if (match == null) return compact;
    return '${match[1]} ${match[2]} ${match[3]} ${match[4]}';
  }

  bool _validate() {
    final compact = _compactNumber;
    final model = modelNameController.text.trim();

    String? typeError;
    String? numberError;
    String? modelError;
    String? colorError;
    String? serviceError;
    String? passengerError;

    if (selectedType == null) {
      typeError = 'Please select your vehicle type';
    }

    if (compact.isEmpty) {
      numberError = 'Vehicle number is required';
    } else if (!_plateRegex.hasMatch(compact)) {
      numberError = 'Invalid format — example: TS 09 EA 1234';
    }

    if (model.isEmpty) {
      modelError = 'Vehicle model is required';
    } else if (model.length < 2) {
      modelError = 'Enter a valid vehicle model';
    }

    if (selectedColor == null) {
      colorError = 'Please select your vehicle colour';
    }

    if (selectedType != null) {
      if (_isFourWheeler && intercity == null) {
        serviceError = 'Please tell us if you accept intercity rides';
      } else if (!_isFourWheeler && parcelDelivery == null) {
        serviceError = 'Please tell us if you accept parcel deliveries';
      }
    }

    if (passengerPreference == null) {
      passengerError = 'Please select your passenger preference';
    }

    setState(() {
      _typeError = typeError;
      _numberError = numberError;
      _modelError = modelError;
      _colorError = colorError;
      _serviceError = serviceError;
      _passengerError = passengerError;
    });

    return typeError == null &&
        numberError == null &&
        modelError == null &&
        colorError == null &&
        serviceError == null &&
        passengerError == null;
  }

  void _continue() {
    FocusScope.of(context).unfocus();

    if (!_validate()) return;

    if (_token.isEmpty) {
      _showMessage('Session expired. Please log in again.');
      return;
    }

    // Only one of the two questions is asked, but the API takes both flags —
    // the one that was never put to the driver goes out as false.
    _draft = (DriverRegistrationSession.draft ?? _draft).copyWith(
      vehicleTypeId: selectedType?.id,
      vehicleTypeName: selectedType?.name,
      vehicleNumber: _formattedNumber(_compactNumber),
      modelName: modelNameController.text.trim(),
      modelColor: selectedColor,
      acceptsParcel: parcelDelivery ?? false,
      acceptsIntercity: intercity ?? false,
      passengerPreference: passengerPreference,
    );
    DriverRegistrationSession.draft = _draft;

    Navigator.pushNamed(
      context,
      AppRoutes.selfVerification,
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

/// Uppercases as the driver types, keeping the caret where it was.
class _UpperCaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final upper = newValue.text.toUpperCase();
    if (upper == newValue.text) return newValue;
    return newValue.copyWith(text: upper, selection: newValue.selection);
  }
}
