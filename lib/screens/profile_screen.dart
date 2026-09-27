import 'package:flutter/material.dart';

import '../core/api_exception.dart';
import '../core/auth_service.dart';
import '../constants/app_colors.dart';
import '../models/subscription_models.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../widgets/ui.dart';
import 'driver_documents_screen.dart';
import 'edit_profile_screen.dart';
import 'language_screen.dart';
import 'ratings_reviews_screen.dart';
import 'subscriptions_screen.dart';
import 'support_screen.dart';
import 'vehicle_information_screen.dart';
import 'wallet_screen.dart';

class ProfileScreen extends StatefulWidget {
  final bool showAppBar;

  const ProfileScreen({super.key, this.showAppBar = true});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final ApiService apiService = ApiService();
  late Future<Map<String, dynamic>?> profileFuture;

  String languageCode = 'en';

  /// Keeps the ride-preference switch responsive while the PUT is in flight;
  /// cleared once a fresh profile comes back.
  bool? _preferenceOverride;
  bool _savingPreference = false;

  @override
  void initState() {
    super.initState();
    _loadProfile();
    _loadLanguage();
  }

  void _loadProfile() {
    final token = ApiService.authToken;
    profileFuture = token == null
        ? Future.value(null)
        : apiService.getDriverProfile(token);
  }

  Future<void> _loadLanguage() async {
    try {
      final code = await StorageService.getLanguage();
      if (!mounted || code.isEmpty) return;
      setState(() => languageCode = code);
    } catch (error) {
      debugPrint('Failed to read language: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: widget.showAppBar
          ? const DriverAppBar(title: "Profile", showBack: true)
          : null,
      body: SafeArea(
        top: false,
        child: FutureBuilder<Map<String, dynamic>?>(
          future: profileFuture,
          builder: (context, snapshot) {
            final profile = snapshot.data;

            final name = profile?['name']?.toString() ?? 'Driver';
            final phone = profile?['phone']?.toString() ?? '';
            final city = _nestedString(profile, 'city', 'name');
            final rating = _rating(profile);
            final rides = profile?['totalRides']?.toString() ?? '0';
            final imageUrl = ApiService.uploadedFileUrl(
              profile?['profileImage'],
            );
            final ridePreference = _ridePreferenceFor(profile);
            // Switched on per driver by the admin; off until the profile
            // says otherwise.
            final features = DriverFeatures.fromProfile(profile);

            return RefreshIndicator(
              color: AppColors.primary,
              onRefresh: () async {
                final future = _reloadProfile();
                await future;
              },
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                children: [
                  if (snapshot.connectionState == ConnectionState.waiting)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: LinearProgressIndicator(
                        minHeight: 2,
                        color: AppColors.primary,
                        backgroundColor: AppColors.line,
                      ),
                    ),

                  _profileCard(
                    profile: profile,
                    name: name,
                    phone: phone,
                    city: city,
                    rating: rating,
                    rides: rides,
                    imageUrl: imageUrl,
                  ),

                  const SizedBox(height: 26),

                  _sectionTitle('Account'),
                  _section([
                    _ProfileRow(
                      icon: Icons.directions_car_filled_rounded,
                      title: 'Vehicle Information',
                      subtitle: 'Manage your Vehicle Details',
                      onTap: () =>
                          _open(VehicleInformationScreen(profile: profile)),
                    ),
                    _ProfileRow(
                      icon: Icons.description_rounded,
                      title: 'Documents',
                      subtitle: 'View and manage your documents',
                      onTap: () =>
                          _open(DriverDocumentsScreen(profile: profile)),
                    ),
                  ]),

                  if (features.wallet || features.subscriptions) ...[
                    const SizedBox(height: 26),

                    _sectionTitle('Wallet & Plans'),
                    _section([
                      if (features.wallet)
                        _ProfileRow(
                          icon: Icons.account_balance_wallet_rounded,
                          title: 'Wallet',
                          subtitle: 'Balance, earnings and transactions',
                          onTap: () => _open(const WalletScreen()),
                        ),
                      if (features.subscriptions)
                        _ProfileRow(
                          icon: Icons.workspace_premium_rounded,
                          title: 'Subscriptions',
                          subtitle: features.hasActiveSubscription
                              ? 'Your plan is active'
                              : 'Save on commission with a plan',
                          trailingLabel: features.hasActiveSubscription
                              ? 'Active'
                              : null,
                          onTap: () => _open(const SubscriptionsScreen()),
                        ),
                    ]),
                  ],

                  const SizedBox(height: 26),

                  _sectionTitle('Preferences'),
                  _section([
                    // Parcel delivery for two/three wheelers, intercity for
                    // four wheelers — never both, never for an unknown type.
                    if (ridePreference != null)
                      _ProfileRow(
                        icon: ridePreference.icon,
                        title: ridePreference.title,
                        subtitle: ridePreference.subtitle,
                        trailing: _savingPreference
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: AppColors.primary,
                                ),
                              )
                            : Switch(
                                value: ridePreference.value,
                                activeThumbColor: AppColors.white,
                                activeTrackColor: AppColors.green,
                                inactiveThumbColor: AppColors.white,
                                inactiveTrackColor: AppColors.line,
                                trackOutlineColor: WidgetStateProperty.all(
                                  Colors.transparent,
                                ),
                                onChanged: (next) =>
                                    _setRidePreference(ridePreference, next),
                              ),
                        onTap: _savingPreference
                            ? null
                            : () => _setRidePreference(
                                ridePreference,
                                !ridePreference.value,
                              ),
                      ),
                    _ProfileRow(
                      icon: Icons.language_rounded,
                      title: 'Language',
                      subtitle: 'Choose your preferred language',
                      trailingLabel: _languageLabel(languageCode),
                      onTap: _pickLanguage,
                    ),
                    // _ProfileRow(
                    //   icon: Icons.dark_mode_rounded,
                    //   title: 'Dark Mode',
                    //   subtitle: 'Adjust app appearence',
                    //   trailing: Switch(
                    //     value: false,
                    //     activeThumbColor: AppColors.white,
                    //     activeTrackColor: AppColors.green,
                    //     inactiveThumbColor: AppColors.white,
                    //     inactiveTrackColor: AppColors.line,
                    //     trackOutlineColor: WidgetStateProperty.all(
                    //       Colors.transparent,
                    //     ),
                    //     onChanged: (_) => _showMessage(
                    //       'Dark mode is coming soon.',
                    //     ),
                    //   ),
                    // ),
                  ]),

                  const SizedBox(height: 26),

                  _sectionTitle('Support & More'),
                  _section([
                    // _ProfileRow(
                    //   icon: Icons.star_rounded,
                    //   title: 'Ratings & Reviews',
                    //   subtitle: 'View passenger feedback',
                    //   onTap: () => _open(const RatingsReviewsScreen()),
                    // ),
                    _ProfileRow(
                      icon: Icons.help_rounded,
                      title: 'Help & Support',
                      subtitle: 'Get help and contact support',
                      onTap: () => _open(const SupportScreen()),
                    ),
                    _ProfileRow(
                      icon: Icons.logout_rounded,
                      title: 'Logout',
                      subtitle: 'Log out from your account',
                      color: AppColors.red,
                      onTap: _logout,
                    ),
                  ]),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  // ─── Header card ───────────────────────────────────────────────────────────

  Widget _profileCard({
    required Map<String, dynamic>? profile,
    required String name,
    required String phone,
    required String city,
    required String rating,
    required String rides,
    required String imageUrl,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
      decoration: BoxDecoration(
        color: AppColors.navy,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _avatar(profile, imageUrl),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 10),

                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.white,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.star_rounded,
                            color: AppColors.navy,
                            size: 15,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            rating,
                            style: const TextStyle(
                              color: AppColors.navy,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '($rides Rides)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 10),
                _infoLine(
                  Icons.call_rounded,
                  phone.isEmpty ? '-' : '+91 $phone',
                ),
                const SizedBox(height: 8),
                _infoLine(Icons.location_on_rounded, city),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _avatar(Map<String, dynamic>? profile, String imageUrl) {
    const size = 82.0;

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
              child: imageUrl.isEmpty
                  ? _avatarPlaceholder()
                  : Image.network(
                      imageUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => _avatarPlaceholder(),
                    ),
            ),
          ),
          Positioned(
            right: 0,
            bottom: 2,
            child: GestureDetector(
              onTap: () => _open(EditProfileScreen(profile: profile)),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: AppColors.navy,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.white, width: 2),
                ),
                child: const Icon(
                  Icons.photo_camera_rounded,
                  color: AppColors.white,
                  size: 14,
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
      child: const Icon(Icons.person_rounded, size: 42, color: AppColors.navy),
    );
  }

  Widget _infoLine(IconData icon, String text) {
    return Row(
      children: [
        Icon(icon, color: AppColors.white, size: 16),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.white,
              fontSize: 14.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }

  // ─── Sections ──────────────────────────────────────────────────────────────

  Widget _sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        title,
        style: const TextStyle(
          color: AppColors.dark,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  /// Draws the separators itself, so commenting a row in or out never leaves
  /// a stray divider against the card edge.
  Widget _section(List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const _RowDivider(),
            children[i],
          ],
        ],
      ),
    );
  }

  // ─── Actions ───────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>?> _reloadProfile() {
    final token = ApiService.authToken;
    final future = token == null
        ? Future<Map<String, dynamic>?>.value(null)
        : apiService.getDriverProfile(token);
    setState(() {
      profileFuture = future;
      // The refreshed profile is the source of truth again.
      _preferenceOverride = null;
    });
    return future;
  }

  // ─── Ride preference (parcel delivery / intercity) ─────────────────────────

  /// The single preference this driver is asked about — parcel delivery on a
  /// two or three wheeler, intercity on a four wheeler. Null (no row) while
  /// the profile is loading or when the vehicle class can't be determined.
  ({String field, String title, String subtitle, IconData icon, bool value})?
  _ridePreferenceFor(Map<String, dynamic>? profile) {
    final isFourWheeler = _isFourWheeler(profile);
    if (profile == null || isFourWheeler == null) return null;

    final field = isFourWheeler ? 'acceptsIntercity' : 'acceptsParcel';
    final value = _preferenceOverride ?? _asBool(profile[field]);

    return isFourWheeler
        ? (
            field: field,
            title: 'Intercity Rides',
            subtitle: 'Accept rides going to other cities',
            icon: Icons.alt_route_rounded,
            value: value,
          )
        : (
            field: field,
            title: 'Parcel Delivery',
            subtitle: 'Accept parcel delivery jobs',
            icon: Icons.local_shipping_rounded,
            value: value,
          );
  }

  /// True for cars, false for bikes / scooties / autos, null when the payload
  /// doesn't say enough to tell.
  bool? _isFourWheeler(Map<String, dynamic>? profile) {
    final type = profile?['vehicleType'];
    final raw =
        (type is Map ? (type['vehicleType'] ?? type['name']) : type)
            ?.toString()
            .toUpperCase() ??
        '';

    if (raw.contains('FOUR') || raw.contains('CAR') || raw.contains('SUV')) {
      return true;
    }
    if (raw.contains('TWO') ||
        raw.contains('THREE') ||
        raw.contains('BIKE') ||
        raw.contains('SCOOT') ||
        raw.contains('AUTO')) {
      return false;
    }

    // Older payloads only carry the seat count.
    final capacity = type is Map ? type['capacity'] : null;
    if (capacity is num) return capacity > 3;

    return null;
  }

  /// The API defaults both flags to on (`acceptsParcel !== false`), so a
  /// missing key reads as enabled here too.
  bool _asBool(Object? value) {
    if (value == null) return true;
    if (value is bool) return value;
    return value.toString().toLowerCase() != 'false';
  }

  Future<void> _setRidePreference(
    ({String field, String title, String subtitle, IconData icon, bool value})
    preference,
    bool value,
  ) async {
    if (_savingPreference) return;

    final token = ApiService.authToken;
    if (token == null || token.isEmpty) {
      _showMessage('Session expired. Please log in again.');
      return;
    }

    setState(() {
      _preferenceOverride = value;
      _savingPreference = true;
    });

    try {
      await apiService.updateRidePreferences(
        token: token,
        acceptsParcel: preference.field == 'acceptsParcel' ? value : null,
        acceptsIntercity: preference.field == 'acceptsIntercity' ? value : null,
      );

      if (!mounted) return;
      _showMessage(
        value
            ? '${preference.title} turned on.'
            : '${preference.title} turned off.',
      );
      await _reloadProfile();
    } on ApiException catch (error) {
      if (mounted) setState(() => _preferenceOverride = null);
      _showMessage(error.message);
    } catch (error) {
      debugPrint('Failed to update ${preference.field}: $error');
      if (mounted) setState(() => _preferenceOverride = null);
      _showMessage('Could not update your preference. Please try again.');
    } finally {
      if (mounted) setState(() => _savingPreference = false);
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    if (!mounted) return;
    await _reloadProfile();
    await _loadLanguage();
  }

  String _languageLabel(String code) {
    switch (code) {
      case 'te':
        return 'తెలుగు';
      case 'hi':
        return 'हिंदी';
      default:
        return 'English';
    }
  }

  Future<void> _pickLanguage() async {
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        backgroundColor: AppColors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Choose your language',
          style: TextStyle(
            color: AppColors.dark,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        children: [
          for (final language in appLanguages)
            RadioGroup<String>(
              groupValue: languageCode,
              onChanged: (value) => Navigator.pop(dialogContext, value),
              child: RadioListTile<String>(
                value: language.code,
                title: Text(
                  language.nativeName,
                  style: const TextStyle(
                    color: AppColors.dark,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: language.nativeName == language.englishName
                    ? null
                    : Text(
                        language.englishName,
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 12.5,
                        ),
                      ),
                activeColor: AppColors.primary,
              ),
            ),
        ],
      ),
    );

    if (selected == null || selected == languageCode) return;

    setState(() => languageCode = selected);
    try {
      await StorageService.saveLanguage(
        selected,
      ).timeout(const Duration(seconds: 3));
    } catch (error) {
      debugPrint('Failed to save language: $error');
    }
  }

  Future<void> _logout() async {
    final shouldLogout = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          "Logout",
          style: TextStyle(
            color: AppColors.dark,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: const Text(
          "Are you sure you want to logout?",
          style: TextStyle(color: AppColors.muted, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            style: TextButton.styleFrom(foregroundColor: AppColors.muted),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.red),
            child: const Text(
              "Logout",
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (shouldLogout != true) return;

    // Routed through AuthService so this gets the full teardown: native
    // location service stopped, native credential store wiped, watchdog
    // cancelled, FCM token deleted.
    await AuthService.logout(reason: LogoutReason.manual);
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

  String _rating(Map<String, dynamic>? p) {
    final raw = p?['rating'];
    if (raw is num && raw > 0) return raw.toStringAsFixed(1);
    if (raw is String && raw.trim().isNotEmpty) return raw.trim();
    return '-';
  }

  String _nestedString(
    Map<String, dynamic>? profile,
    String parent,
    String key,
  ) {
    final val = profile?[parent];
    if (val is Map && val[key] != null) {
      final text = val[key].toString().trim();
      if (text.isNotEmpty) return text;
    }
    final direct = profile?[parent];
    if (direct is String && direct.trim().isNotEmpty) return direct.trim();
    return '-';
  }
}

// ─── Row ──────────────────────────────────────────────────────────────────────

class _RowDivider extends StatelessWidget {
  const _RowDivider();

  @override
  Widget build(BuildContext context) {
    return Container(height: 1, color: AppColors.line);
  }
}

class _ProfileRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final String? trailingLabel;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _ProfileRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.color = AppColors.green,
    this.trailingLabel,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: color.withValues(alpha: .12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 20),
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
                    style: TextStyle(
                      color: color == AppColors.red
                          ? AppColors.red
                          : AppColors.dark,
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
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
            if (trailingLabel != null) ...[
              Text(
                trailingLabel!,
                style: const TextStyle(
                  color: AppColors.green,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 6),
            ],
            if (trailing != null)
              trailing!
            else
              const Icon(
                Icons.arrow_forward_ios_rounded,
                color: AppColors.muted,
                size: 15,
              ),
          ],
        ),
      ),
    );
  }
}
