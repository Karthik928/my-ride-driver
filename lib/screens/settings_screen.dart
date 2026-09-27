import 'package:flutter/material.dart';
import '../core/auth_service.dart';
import '../constants/app_colors.dart';
import '../widgets/ui.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool rideAlert = true;
  bool sound = true;
  bool location = true;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const DriverAppBar(title: "Settings", showBack: true),
      body: PremiumPage(
        child: SingleChildScrollView(
          child: Column(
            children: [
              _profileCard(),

              const SizedBox(height: 22),

              settingSwitch(
                icon: Icons.notifications_active_rounded,
                title: "Ride Alerts",
                sub: "Receive new ride notifications",
                value: rideAlert,
                onChanged: (v) => setState(() => rideAlert = v),
              ),

              settingSwitch(
                icon: Icons.volume_up_rounded,
                title: "Sound",
                sub: "Play notification sound",
                value: sound,
                onChanged: (v) => setState(() => sound = v),
              ),

              settingSwitch(
                icon: Icons.location_on_rounded,
                title: "Location",
                sub: "Allow location access",
                value: location,
                onChanged: (v) => setState(() => location = v),
              ),

              const SizedBox(height: 8),

              settingTile(Icons.lock_outline_rounded, "Change Password"),
              settingTile(Icons.language_rounded, "Language"),
              settingTile(Icons.privacy_tip_outlined, "Privacy Policy"),
              settingTile(Icons.description_outlined, "Terms & Conditions"),

              const SizedBox(height: 22),

              primaryButton(
                text: "Logout",
                icon: Icons.logout_rounded,
                color: AppColors.red,
                onTap: _logout,
              ),

              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _logout() async {
    final shouldLogout = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Logout"),
        content: const Text("Are you sure you want to logout?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.red),
            child: const Text("Logout"),
          ),
        ],
      ),
    );

    if (shouldLogout != true) return;

    // Routed through AuthService so this gets the full teardown: native
    // location service stopped, native credential store wiped, watchdog
    // cancelled, FCM token deleted. Clearing StorageService here directly
    // left the background service running under the old token.
    await AuthService.logout(reason: LogoutReason.manual);
  }

  Widget _profileCard() {
    return premiumCard(
      padding: const EdgeInsets.all(18),
      radius: 24,
      child: Row(
        children: [
          Container(
            height: 58,
            width: 58,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Icon(
              Icons.person_rounded,
              color: AppColors.primary,
              size: 34,
            ),
          ),

          const SizedBox(width: 14),

          const Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: "Driver Settings\n",
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                  ),
                  TextSpan(
                    text: "Manage your app preferences",
                    style: TextStyle(
                      color: AppColors.muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),

          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: AppColors.green.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(30),
            ),
            child: const Text(
              "Active",
              style: TextStyle(
                color: AppColors.green,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget settingSwitch({
    required IconData icon,
    required String title,
    required String sub,
    required bool value,
    required Function(bool) onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: premiumCard(
        padding: const EdgeInsets.all(16),
        radius: 22,
        child: Row(
          children: [
            _settingIcon(icon),

            const SizedBox(width: 14),

            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: "$title\n",
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF111827),
                      ),
                    ),
                    TextSpan(
                      text: sub,
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontWeight: FontWeight.w600,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            Switch(
              value: value,
              activeThumbColor: AppColors.primary,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }

  Widget settingTile(IconData icon, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: premiumCard(
        padding: const EdgeInsets.all(16),
        radius: 22,
        child: Row(
          children: [
            _settingIcon(icon),

            const SizedBox(width: 14),

            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF111827),
                ),
              ),
            ),

            const Icon(
              Icons.arrow_forward_ios_rounded,
              size: 16,
              color: AppColors.muted,
            ),
          ],
        ),
      ),
    );
  }

  Widget _settingIcon(IconData icon) {
    return Container(
      height: 48,
      width: 48,
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Icon(icon, color: AppColors.primary),
    );
  }
}
