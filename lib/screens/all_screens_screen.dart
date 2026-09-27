import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../widgets/ui.dart';
import 'daily_earnings_screen.dart';
import 'bottom_nav_screen.dart';
import 'driver_documents_screen.dart';
import 'edit_profile_screen.dart';
import 'faqs_screen.dart';
import 'language_screen.dart';
import 'navigation_screen.dart';
import 'notifications_screen.dart';
import 'profile_basic_screen.dart';
import 'profile_screen.dart';
import 'ratings_reviews_screen.dart';
import 'review_submit_screen.dart';
import 'self_verification_screen.dart';
import 'ride_details_screen.dart';
//import 'ride_history_details_screen.dart';
import 'ride_request_screen.dart';
import 'rides_screen.dart';
import 'settings_screen.dart';
import 'support_screen.dart';
import 'support_tickets_screen.dart';
import 'trip_accepted_screen.dart';
import 'trip_completed_screen.dart';
import 'upload_documents_screen.dart';
import 'vehicle_details_screen.dart';
import 'verification_pending_screen.dart';
import 'wallet_screen.dart';
import 'weekly_earnings_screen.dart';
import 'withdraw_money_screen.dart';

class AllScreensScreen extends StatelessWidget {
  const AllScreensScreen({super.key});

  static final Map<String, dynamic> sampleRide = {
    '_id': 'demo-ride',
    'city': 'hyderabad',
    'distance': 19.2,
    'duration': 26.3,
    'estimatedFare': 486,
    'finalFare': 486,
    'paymentMethod': 'CASH',
    'status': 'COMPLETED',
    'otp': '4926',
    'createdAt': DateTime.now().toIso8601String(),
    'pickup': {
      'location': {
        'coordinates': [78.4967, 17.395],
      },
    },
    'drop': {
      'location': {
        'coordinates': [78.36, 17.46],
      },
    },
  };

  @override
  Widget build(BuildContext context) {
    final items = <_ScreenItem>[
      _ScreenItem(
        'Dashboard',
        Icons.dashboard_rounded,
        const BottomNavScreen(),
      ),
      _ScreenItem(
        'Earnings',
        Icons.bar_chart_rounded,
        const DailyEarningsScreen(),
      ),
      _ScreenItem(
        'Weekly Earnings',
        Icons.trending_up_rounded,
        const WeeklyEarningsScreen(),
      ),
      _ScreenItem('My Rides', Icons.local_taxi_rounded, const RidesScreen()),
      _ScreenItem(
        'Ride Request',
        Icons.notification_important_rounded,
        const RideRequestScreen(),
      ),
      _ScreenItem(
        'Ride Details',
        Icons.receipt_long_rounded,
        RideDetailsScreen(ride: sampleRide),
      ),
      // _ScreenItem(
      //   'Ride History Details',
      //   Icons.history_rounded,
      //   RideHistoryDetailsScreen(),
      // ),
      _ScreenItem(
        'Trip Accepted',
        Icons.check_circle_rounded,
        TripAcceptedScreen(ride: sampleRide),
      ),
      _ScreenItem(
        'Start Ride',
        Icons.play_circle_rounded,
        RideDetailsScreen(ride: sampleRide, initialPhase: RidePhase.atPickup),
      ),
      _ScreenItem(
        'Navigation',
        Icons.navigation_rounded,
        NavigationScreen(ride: sampleRide),
      ),
      _ScreenItem(
        'Trip Completed',
        Icons.flag_circle_rounded,
        TripCompletedScreen(ride: sampleRide, previewSummary: sampleRide),
      ),
      _ScreenItem(
        'Wallet',
        Icons.account_balance_wallet_rounded,
        const WalletScreen(),
      ),
      _ScreenItem(
        'Withdraw Money',
        Icons.payments_rounded,
        const WithdrawMoneyScreen(),
      ),
      _ScreenItem('Profile', Icons.person_rounded, const ProfileScreen()),
      _ScreenItem(
        'Edit Profile',
        Icons.edit_rounded,
        const EditProfileScreen(),
      ),
      _ScreenItem(
        'Driver Documents',
        Icons.description_rounded,
        const DriverDocumentsScreen(),
      ),
      _ScreenItem(
        'Basic Profile',
        Icons.badge_rounded,
        const ProfileBasicScreen(),
      ),
      _ScreenItem(
        'Upload Documents',
        Icons.upload_file_rounded,
        const UploadDocumentsScreen(),
      ),
      _ScreenItem(
        'Vehicle Details',
        Icons.directions_car_rounded,
        const VehicleDetailsScreen(),
      ),
      _ScreenItem(
        'Self Verification',
        Icons.face_retouching_natural_rounded,
        const SelfVerificationScreen(),
      ),
      _ScreenItem('Language', Icons.translate_rounded, const LanguageScreen()),
      _ScreenItem(
        'Review Submit',
        Icons.fact_check_rounded,
        const ReviewSubmitScreen(),
      ),
      _ScreenItem(
        'Verification Pending',
        Icons.verified_user_rounded,
        const VerificationPendingScreen(),
      ),
      _ScreenItem(
        'Notifications',
        Icons.notifications_rounded,
        const NotificationsScreen(),
      ),
      _ScreenItem(
        'Ratings Reviews',
        Icons.star_rounded,
        const RatingsReviewsScreen(),
      ),
      _ScreenItem('Settings', Icons.settings_rounded, const SettingsScreen()),
      _ScreenItem('Support', Icons.help_rounded, const SupportScreen()),
      _ScreenItem('FAQs', Icons.help_center_rounded, const FaqsScreen()),
      _ScreenItem(
        'Support Tickets',
        Icons.confirmation_number_rounded,
        const SupportTicketsScreen(),
      ),
    ];

    return Scaffold(
      backgroundColor: AppColors.surfaceAlt,
      appBar: const DriverAppBar(title: "All Screens", showBack: true),
      body: SafeArea(
        child: ListView.separated(
          padding: const EdgeInsets.all(18),
          itemCount: items.length,
          separatorBuilder: (context, index) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final item = items[index];
            return InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => _open(context, item.screen),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFFE5E7EB)),
                ),
                child: Row(
                  children: [
                    Icon(item.icon, color: AppColors.primary),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        item.title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF111827),
                        ),
                      ),
                    ),
                    const Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 16,
                      color: Color(0xFF9CA3AF),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  void _open(BuildContext context, Widget screen) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }
}

class _ScreenItem {
  final String title;
  final IconData icon;
  final Widget screen;

  const _ScreenItem(this.title, this.icon, this.screen);
}
