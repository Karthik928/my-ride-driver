import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../constants/app_colors.dart';
import '../core/api_exception.dart';
import '../services/api_service.dart';
import '../widgets/onboarding_ui.dart';
import '../widgets/ui.dart';

class EditProfileScreen extends StatefulWidget {
  final Map<String, dynamic>? profile;

  const EditProfileScreen({super.key, this.profile});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final ApiService apiService = ApiService();
  final ImagePicker imagePicker = ImagePicker();

  late final TextEditingController name;
  late final TextEditingController phone;
  late final TextEditingController city;
  late final TextEditingController vehicleNumber;

  String? profileImagePath;
  List<int>? profileImageBytes;
  String? profileImageName;
  bool isLoading = false;

  String? _nameError;
  String? _vehicleError;

  @override
  void initState() {
    super.initState();
    name = TextEditingController(
      text: widget.profile?['name']?.toString() ?? '',
    );
    phone = TextEditingController(
      text: widget.profile?['phone']?.toString() ?? '',
    );
    city = TextEditingController(text: _profileCity());
    vehicleNumber = TextEditingController(
      text: widget.profile?['vehicleNumber']?.toString() ?? '',
    );
  }

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    city.dispose();
    vehicleNumber.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: const DriverAppBar(title: "Edit Profile", showBack: true),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Center(child: _avatar()),

            const SizedBox(height: 12),

            Center(
              child: TextButton.icon(
                onPressed: _pickPhoto,
                icon: const Icon(Icons.photo_camera_outlined, size: 18),
                label: const Text("Change Photo"),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.green,
                  textStyle: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
            ),

            const SizedBox(height: 26),

            OnboardingLabeledField(
              label: 'Full Name',
              error: _nameError,
              child: TextField(
                controller: name,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                style: onboardingInputStyle,
                decoration: onboardingInputDecoration('Enter your full name'),
                onChanged: (_) => setState(() => _nameError = null),
              ),
            ),

            const SizedBox(height: 20),

            _readOnlyField(
              label: 'Phone Number',
              value: phone.text.isEmpty ? '-' : '+91 ${phone.text}',
              icon: Icons.call_rounded,
            ),

            const SizedBox(height: 20),

            _readOnlyField(
              label: 'City',
              value: city.text.isEmpty ? '-' : city.text,
              icon: Icons.location_on_rounded,
            ),

            const SizedBox(height: 20),

            OnboardingLabeledField(
              label: 'Vehicle Number',
              error: _vehicleError,
              child: TextField(
                controller: vehicleNumber,
                textCapitalization: TextCapitalization.characters,
                textInputAction: TextInputAction.done,
                style: onboardingInputStyle,
                decoration: onboardingInputDecoration('Enter Vehicle Number'),
                onChanged: (_) => setState(() => _vehicleError = null),
              ),
            ),

            const SizedBox(height: 34),

            OnboardingPrimaryButton(
              label: isLoading ? 'Saving...' : 'Save Changes',
              isLoading: isLoading,
              onPressed: _save,
            ),
          ],
        ),
      ),
    );
  }

  Widget _avatar() {
    const size = 116.0;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ClipOval(
            child: SizedBox(
              width: size,
              height: size,
              child: profileImageBytes != null && profileImageBytes!.isNotEmpty
                  ? Image.memory(
                      Uint8List.fromList(profileImageBytes!),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    )
                  : _existingProfileImage(),
            ),
          ),
          Positioned(
            right: 2,
            bottom: 4,
            child: GestureDetector(
              onTap: _pickPhoto,
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.navy,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.white, width: 2.5),
                ),
                child: const Icon(
                  Icons.photo_camera_rounded,
                  color: AppColors.white,
                  size: 16,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _avatarPlaceholder() {
    return Container(
      color: AppColors.primaryLight,
      child: const Icon(Icons.person_rounded, size: 58, color: AppColors.navy),
    );
  }

  Widget _existingProfileImage() {
    final imageUrl = ApiService.uploadedFileUrl(
      widget.profile?['profileImage'],
    );
    if (imageUrl.isEmpty) return _avatarPlaceholder();

    return Image.network(
      imageUrl,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => _avatarPlaceholder(),
    );
  }

  /// Fields the driver can't edit here — shown in the same shape as the
  /// editable ones, but visibly inert.
  Widget _readOnlyField({
    required String label,
    required String value,
    required IconData icon,
  }) {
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
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          decoration: BoxDecoration(
            color: AppColors.grey,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.line, width: 1.2),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: AppColors.muted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Icon(
                Icons.lock_outline_rounded,
                size: 15,
                color: AppColors.hint,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _pickPhoto() async {
    try {
      final image = await imagePicker.pickImage(source: ImageSource.camera);
      if (image == null) return;
      final bytes = await image.readAsBytes();
      if (!mounted) return;
      setState(() {
        profileImagePath = image.path;
        profileImageBytes = bytes;
        profileImageName = image.name;
      });
    } catch (_) {
      if (mounted) _showMessage("Unable to capture profile image.");
    }
  }

  String _profileCity() {
    final cityData = widget.profile?['city'];
    if (cityData is Map && cityData['name'] != null) {
      return cityData['name'].toString();
    }
    return '';
  }

  Future<void> _save() async {
    if (isLoading) return;
    FocusScope.of(context).unfocus();

    final nameValue = name.text.trim();
    final vehicleValue = vehicleNumber.text.trim();

    setState(() {
      _nameError = nameValue.isEmpty ? 'Full name is required' : null;
      _vehicleError = vehicleValue.isEmpty
          ? 'Vehicle number is required'
          : null;
    });
    if (_nameError != null || _vehicleError != null) return;

    final token = ApiService.authToken;
    if (token == null || token.isEmpty) {
      _showMessage("Session expired. Please log in again.");
      return;
    }

    setState(() => isLoading = true);

    try {
      await apiService.updateDriverProfile(
        token: token,
        name: nameValue,
        vehicleNumber: vehicleValue,
        profileImagePath: profileImagePath,
        profileImageBytes: profileImageBytes,
        profileImageName: profileImageName,
      );

      if (!mounted) return;

      _showMessage("Profile updated successfully");
      Navigator.pop(context, true);
    } on ApiException catch (error) {
      _showMessage(error.message);
    } catch (error) {
      debugPrint('Profile update failed: $error');
      _showMessage("Could not update your profile. Please try again.");
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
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
