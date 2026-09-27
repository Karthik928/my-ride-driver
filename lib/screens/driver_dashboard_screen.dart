import 'dart:async';

import 'package:flutter/material.dart';
import 'package:my_ride_driver/constants/env.dart';
import 'package:my_ride_driver/services/driver_location_bridge.dart';
import '../core/api_exception.dart';
import '../core/auth_service.dart';
import '../constants/app_colors.dart';
import '../models/ride_stops.dart';
import '../models/ride_type.dart';
import '../services/api_service.dart';
import '../services/location_permission_service.dart';
import '../services/location_service.dart';
import '../services/storage_service.dart';
import '../utils/app_formatters.dart';
import '../utils/driver_vehicle.dart';
import '../utils/map_utils.dart';
import '../widgets/ride_stop_widgets.dart';
import '../widgets/ride_type_widgets.dart';
import '../widgets/ui.dart';
import 'daily_earnings_screen.dart';
import 'navigation_screen.dart';
import 'ride_details_screen.dart';
import 'ride_history_details_screen.dart';
import 'rides_screen.dart';

/// Unread notification count from `GET /api/drivers/dashboard`, published so
/// the shell's app bar can badge the bell without a state-management package.
final ValueNotifier<int> dashboardUnreadNotifications = ValueNotifier<int>(0);

class DriverDashboardScreen extends StatefulWidget {
  final ValueChanged<int>? onTabSelected;
  final bool showAppBar;

  /// `data[0]` of the dashboard API to render instead of fetching. Used by
  /// tests; nothing is loaded or polled when it is set.
  final Map<String, dynamic>? previewDashboard;

  const DriverDashboardScreen({
    super.key,
    this.onTabSelected,
    this.showAppBar = true,
    this.previewDashboard,
  });
  @override
  State<DriverDashboardScreen> createState() => _DriverDashboardScreenState();
}

class _DriverDashboardScreenState extends State<DriverDashboardScreen>
    with WidgetsBindingObserver {
  final ApiService apiService = ApiService();
  bool online = false;
  String? token;
  String driverName = "Driver";
  String? profileImageUrl;
  num rating = 0;
  int totalRides = 0;
  num todayEarnings = 0;
  int todayRidesCount = 0;
  num weeklyEarnings = 0;
  int weeklyRidesCount = 0;
  String acceptanceRate = "-";

  /// The dashboard's `recentTrips`, newest first as the server sends them.
  List<Map<String, dynamic>> recentTrips = const [];
  Map<String, dynamic>? activeRide;
  Map<String, dynamic>? incomingRide;
  bool isLoadingDashboard = false;
  bool isTogglingOnline = false;
  final ValueNotifier<bool> _isRideActionRunning = ValueNotifier(false);
  bool didLoadDashboard = false;
  bool isRideDialogOpen = false;
  String? displayedRideId;
  Timer? ridePollingTimer;
  Timer? activeRideStatusTimer;
  Timer? locationUpdateTimer;
  Timer? rideRequestTimer;
  int rideRequestCountdown = 60;
  bool _nativeLocationServiceActive = false;

  /// True once the native foreground service is polling for ride offers.
  ///
  /// While it is, the Dart-side 10s poll stays off: two pollers hitting
  /// `available-ride` would double the load and race each other to raise the
  /// same request twice. The native one is the only one that also works with
  /// the app closed, so it wins.
  bool _nativeOfferPollingActive = false;

  /// Ride ids the native service already resolved. Guards the one path that
  /// double-charges a driver: closing the dialog for a ride the notification
  /// already accepted must not fire the countdown's auto-reject.
  final Set<String> _nativelyResolvedRides = <String>{};

  /// Non-null when tracking cannot run for a permission reason. Drives the
  /// actionable banner, and is what stops the UI silently showing "offline"
  /// when the real problem is fixable by the driver.
  LocationReadiness? _trackingBlocked;

  final DriverLocationBridge _locationBridge = DriverLocationBridge();
  StreamSubscription<DriverLocationEvent>? _locationEventSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final preview = widget.previewDashboard;
    if (preview != null) {
      _applyDashboard(preview);
      online = _asBool(_mapOf(preview['driver'])['isOnline']) ?? online;
      return;
    }
    final activeToken = ApiService.authToken;
    if (activeToken != null && activeToken.isNotEmpty) {
      token = activeToken;
      didLoadDashboard = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadDriver(showIncomingRide: true);
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ridePollingTimer?.cancel();
    activeRideStatusTimer?.cancel();
    locationUpdateTimer?.cancel();
    rideRequestTimer?.cancel();
    _isRideActionRunning.dispose();
    _locationBridge.dispose();
    _locationEventSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      // A notification tap is the reason the app is in front often enough that
      // it has to be drained before the refresh — otherwise the dashboard reads
      // the server, finds no offer, and clears the ride the driver just took.
      unawaited(_handleRideNotificationTap());
      // Don't show ride dialog on resume if one is already open
      _loadDriver(showIncomingRide: !isRideDialogOpen);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final args = ModalRoute.of(context)?.settings.arguments as Map?;
    final nextToken = args?['token']?.toString();
    final clearRide = args?['clearRide'] == true;
    bool needsReload = false;

    if (nextToken != null && nextToken.isNotEmpty && nextToken != token) {
      token = nextToken;
      ApiService.authToken = nextToken;
      didLoadDashboard = true;
      needsReload = true;
    }
    if (clearRide && activeRide != null) {
      setState(() => activeRide = null);
      needsReload = true;
    }
    if (needsReload) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadDriver(showIncomingRide: true);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: widget.showAppBar
          ? const DriverAppBar(title: "Dashboard", showBack: false)
          : null,
      body: SafeArea(top: false, child: _buildDashboardBody()),
    );
  }

  // ─── Layout ────────────────────────────────────────────────────────────────

  Widget _buildDashboardBody() {
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () => _loadDriver(showIncomingRide: false),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        children: [
          _driverCard(),

          if (isLoadingDashboard) ...[
            const SizedBox(height: 6),
            const LinearProgressIndicator(
              minHeight: 2,
              color: AppColors.primary,
              backgroundColor: AppColors.line,
            ),
          ],

          // A permission block is a different situation from "chose to go
          // offline" and needs different wording and a different action.
          if (_trackingBlocked != null) ...[
            const SizedBox(height: 14),
            _trackingBlockedBanner(_trackingBlocked!),
          ] else if (!online) ...[
            const SizedBox(height: 14),
            _offlineHint(),
          ],

          if (activeRide != null) ...[
            const SizedBox(height: 14),
            _activeRideCard(activeRide!),
          ],

          const SizedBox(height: 22),

          _sectionHeader(
            'Earnings',
            actionLabel: 'View All',
            onAction: _openEarnings,
          ),

          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: _earningsTile(
                  title: 'Today',
                  amount: todayEarnings,
                  trips: todayRidesCount,
                  background: AppColors.primary,
                  foreground: AppColors.dark,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _earningsTile(
                  title: 'This Week',
                  amount: weeklyEarnings,
                  trips: weeklyRidesCount,
                  background: AppColors.navy,
                  foreground: AppColors.white,
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),

          _sectionHeader('Performance'),

          const SizedBox(height: 12),

          _performanceCard(),

          const SizedBox(height: 22),

          _sectionHeader(
            'Recent Trips',
            actionLabel: recentTrips.isEmpty ? null : 'View All',
            onAction: _openRides,
          ),

          const SizedBox(height: 12),

          if (recentTrips.isEmpty)
            _noRecentTrips()
          else
            for (var i = 0; i < recentTrips.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              _recentTripTile(recentTrips[i]),
            ],
        ],
      ),
    );
  }

  Widget _driverCard() {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        color: AppColors.navy,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          _avatar(),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Hi, $driverName",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: online ? AppColors.green : AppColors.hint,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        online ? "Online · receiving rides" : "Offline",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.white.withValues(alpha: .80),
                          fontWeight: FontWeight.w500,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Switch(
            value: online,
            activeThumbColor: AppColors.white,
            activeTrackColor: AppColors.green,
            inactiveThumbColor: AppColors.white,
            inactiveTrackColor: AppColors.muted,
            trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
            onChanged: isTogglingOnline ? null : _toggleOnline,
          ),
        ],
      ),
    );
  }

  Widget _avatar() {
    final url = profileImageUrl ?? '';
    const size = 52.0;

    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: url.isEmpty
            ? _avatarPlaceholder()
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _avatarPlaceholder(),
              ),
      ),
    );
  }

  Widget _avatarPlaceholder() {
    return Container(
      color: AppColors.primaryLight,
      child: const Icon(Icons.person_rounded, color: AppColors.navy, size: 28),
    );
  }

  Widget _sectionHeader(
    String title, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.dark,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (actionLabel != null && onAction != null)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onAction,
            child: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Text(
                actionLabel,
                style: const TextStyle(
                  color: AppColors.green,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Earnings and trip count for one period, from the dashboard's `today` or
  /// `weekly` node.
  Widget _earningsTile({
    required String title,
    required num amount,
    required int trips,
    required Color background,
    required Color foreground,
  }) {
    final muted = foreground.withValues(alpha: .75);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: muted,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              _moneyLabel(amount),
              maxLines: 1,
              style: TextStyle(
                color: foreground,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            trips == 1 ? '1 trip' : '$trips trips',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: muted,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  /// Rating, acceptance rate and lifetime rides, side by side.
  Widget _performanceCard() {
    final displayRating = rating > 0 ? rating.toStringAsFixed(1) : "-";

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _performanceStat(
                Icons.star_rounded,
                displayRating,
                'Rating',
              ),
            ),
            const VerticalDivider(
              width: 1,
              thickness: 1,
              color: AppColors.line,
            ),
            Expanded(
              child: _performanceStat(
                Icons.verified_outlined,
                acceptanceRate,
                'Acceptance',
              ),
            ),
            const VerticalDivider(
              width: 1,
              thickness: 1,
              color: AppColors.line,
            ),
            Expanded(
              child: _performanceStat(
                Icons.local_taxi_rounded,
                '$totalRides',
                'Total Rides',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _performanceStat(IconData icon, String value, String label) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: AppColors.primaryDark),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.dark,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 11.5,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }

  /// One of the dashboard's `recentTrips`. Opens the full ride on tap.
  Widget _recentTripTile(Map<String, dynamic> trip) {
    final rideId = trip['rideId']?.toString() ?? trip['_id']?.toString() ?? '';
    final meta = [
      _tripTime(trip['completedAt'] ?? trip['endedAt'] ?? trip['createdAt']),
      _paymentLabel(trip['paymentMethod']),
    ].whereType<String>().join('  •  ');

    return Material(
      color: AppColors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.line),
      ),
      child: InkWell(
        onTap: rideId.isEmpty ? null : () => _openTrip(rideId),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _tripStop(
                      AppColors.green,
                      _shortPlace(trip['pickupAddress']),
                    ),
                    const SizedBox(height: 6),
                    _tripStop(AppColors.red, _shortPlace(trip['dropAddress'])),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                _moneyLabel(_asNum(trip['fare']) ?? 0),
                style: const TextStyle(
                  color: AppColors.dark,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tripStop(Color color, String place) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            place,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.dark,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  Widget _noRecentTrips() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: const Row(
        children: [
          Icon(Icons.route_rounded, color: AppColors.hint, size: 22),
          SizedBox(width: 12),
          Expanded(
            child: Text(
              'No trips yet. Your completed trips will show up here.',
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 13,
                fontWeight: FontWeight.w500,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The place a trip started or ended, short enough for one line: the first
  /// part of the address, with a leading door number kept on its street.
  static String _shortPlace(Object? address) {
    final parts = (address?.toString() ?? '')
        .split(',')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '-';
    if (parts.length > 1 && parts.first.length <= 4) {
      return '${parts[0]}, ${parts[1]}';
    }
    return parts.first;
  }

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  /// "Today, 12:54 PM", "Yesterday, 9:05 AM", or "24 Sep, 6:30 PM".
  static String? _tripTime(Object? raw) {
    final date = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
    if (date == null) return null;

    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day)
        .difference(DateTime(date.year, date.month, date.day))
        .inDays;
    final day = days == 0
        ? 'Today'
        : days == 1
        ? 'Yesterday'
        : '${date.day} ${_months[date.month - 1]}';

    final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
    final minute = date.minute.toString().padLeft(2, '0');
    final period = date.hour >= 12 ? 'PM' : 'AM';
    return '$day, $hour:$minute $period';
  }

  static String? _paymentLabel(Object? method) {
    final raw = method?.toString().trim().toUpperCase() ?? '';
    if (raw.isEmpty || raw == 'NULL') return null;
    if (raw == 'UPI') return 'UPI';
    return raw[0] + raw.substring(1).toLowerCase();
  }

  void _openTrip(String rideId) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RideHistoryDetailsScreen(
          rideId: rideId,
          token: token ?? ApiService.authToken ?? '',
        ),
      ),
    );
  }

  void _openRides() {
    if (widget.onTabSelected != null) {
      widget.onTabSelected!(2);
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const RidesScreen()),
      );
    }
  }

  /// Shown instead of [_offlineHint] when the driver is offline *because*
  /// tracking can't run. Tapping it runs the same permission flow the manual
  /// toggle uses, and on success goes back online on both device and server.
  Widget _trackingBlockedBanner(LocationReadiness readiness) {
    final String message;
    switch (readiness) {
      case LocationReadiness.serviceDisabled:
        message =
            'Location is turned off, so you cannot receive rides. '
            'Turn on GPS to go back online.';
        break;
      case LocationReadiness.deniedForever:
        message =
            'Location permission is blocked, so you cannot receive rides. '
            'Open Settings to allow it.';
        break;
      case LocationReadiness.denied:
      case LocationReadiness.ready:
        message = 'Location permission is needed before you can receive rides.';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.red.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.red.withValues(alpha: .35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              Icons.location_off_rounded,
              color: AppColors.red,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: AppColors.dark,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                height: 1.4,
              ),
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            // Same entry point as the offline hint's "Go Online": _toggleOnline
            // runs _ensureLocationReady, which owns the whole prompt flow.
            onTap: isTogglingOnline ? null : () => _toggleOnline(true),
            child: const Padding(
              padding: EdgeInsets.only(left: 8),
              child: Text(
                'Enable',
                style: TextStyle(
                  color: AppColors.red,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _offlineHint() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.primaryLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.primary.withValues(alpha: .35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              Icons.power_settings_new_rounded,
              color: AppColors.primaryDark,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              "You're offline — go online to receive ride requests.",
              style: TextStyle(
                color: AppColors.dark,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                height: 1.4,
              ),
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _toggleOnline(true),
            child: const Padding(
              padding: EdgeInsets.only(left: 8),
              child: Text(
                'Go Online',
                style: TextStyle(
                  color: AppColors.primaryDark,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openEarnings() {
    if (widget.onTabSelected != null) {
      widget.onTabSelected!(1);
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const DailyEarningsScreen()),
      );
    }
  }

  /// ₹1,23,45,678.00-style grouping — a comma every 3 digits from the
  /// right. The previous version only ever inserted a single comma, so any
  /// 7+ digit amount (₹10,00,000 and up — well within a driver's lifetime
  /// earnings) rendered as "1234,567" instead of "1,234,567".
  String _moneyLabel(num amount) {
    final negative = amount < 0;
    final parts = amount.abs().toStringAsFixed(2).split(".");
    final whole = parts.first;

    final chunks = <String>[];
    var start = whole.length;
    while (start > 3) {
      chunks.insert(0, whole.substring(start - 3, start));
      start -= 3;
    }
    chunks.insert(0, whole.substring(0, start));

    return "${negative ? '-' : ''}₹${chunks.join(',')}.${parts.last}";
  }

  Widget _activeRideCard(Map<String, dynamic> ride) {
    final type = RideTypeInfo.fromRide(ride);
    final fare = AppFormatters.money(
      ride['estimatedFare'] ?? ride['finalFare'],
    );
    final status = ride['status']?.toString().toUpperCase() ?? 'ACTIVE';
    final pickupStatus = ride['pickupStatus']?.toString().toUpperCase() ?? '';
    final displayStatus = (status == 'ONGOING' && pickupStatus == 'PICKED_UP')
        ? 'IN PROGRESS'
        : status;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.green.withValues(alpha: .08),
        border: Border.all(color: AppColors.green.withValues(alpha: .28)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(type.icon, color: AppColors.green),
          const SizedBox(width: 12),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: "$displayStatus ${type.label.toUpperCase()}\n",
                    style: const TextStyle(
                      color: AppColors.green,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  TextSpan(
                    text: "Continue current trip  |  $fare",
                    style: const TextStyle(
                      color: AppColors.dark,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          TextButton(
            onPressed: () => _openActiveRideScreen(ride),
            style: TextButton.styleFrom(foregroundColor: AppColors.green),
            child: const Text(
              "Open",
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  void _openActiveRideScreen(Map<String, dynamic> ride) {
    final status = ride['status']?.toString().toUpperCase() ?? '';

    final Widget target;

    switch (status) {
      case 'ACCEPTED':
        target = RideDetailsScreen(ride: ride);
        break;
      case 'ARRIVED':
        // Same screen as ACCEPTED, resumed at the OTP step.
        target = RideDetailsScreen(
          ride: ride,
          initialPhase: RidePhase.atPickup,
        );
        break;
      case 'ONGOING':
        // ONGOING + PICKED_UP → passenger is in the car, navigate to destination.
        // ONGOING without PICKED_UP → still driving to pickup point.
        // Both route to NavigationScreen; it uses pickupStatus internally to
        // show the correct map target.
        target = NavigationScreen(ride: ride);
        break;
      case 'IN_PROGRESS':
      case 'STARTED':
        target = NavigationScreen(ride: ride);
        break;
      default:
        target = RideDetailsScreen(ride: ride);
    }

    Navigator.push(context, MaterialPageRoute(builder: (_) => target)).then((
      _,
    ) {
      if (mounted) _loadDriver(showIncomingRide: false);
    });
  }

  // ─── Location ──────────────────────────────────────────────────────────────

  /// Driver-initiated go-online check. Prompts — prominent disclosure, then
  /// foreground permission, then the background / battery / autostart
  /// follow-ups. Only ever reached from a tap, never from a cold launch.
  ///
  /// Returns false and leaves the driver reverted to offline with an actionable
  /// banner when location can't be used.
  /// [revertServerState] tells the failure path whether the server currently
  /// believes this driver is online and therefore needs correcting.
  ///
  /// False for the go-online pre-check, which now runs *before* the server is
  /// told anything: there is nothing to revert, and issuing a go-offline call
  /// for a driver who was never marked online would at best be redundant and
  /// at worst raise a "couldn't go offline" alarm about a state they were
  /// never in. True for the auto-resume path, where the server really does
  /// have them online.
  Future<bool> _ensureLocationReady({bool revertServerState = true}) async {
    final ready = await LocationPermissionService.requestForGoingOnline(
      context,
    );

    if (ready) {
      if (mounted && _trackingBlocked != null) {
        setState(() => _trackingBlocked = null);
      }
      return true;
    }

    await _handleCannotTrack(
      await LocationPermissionService.readiness(),
      revertServerState: revertServerState,
    );
    return false;
  }

  /// Stops everything and tells the server this driver is not reachable.
  ///
  /// This is the revert half of the old `_handleLocationFailure`, extracted so
  /// the manual-toggle path and the auto-resume path revert identically. The
  /// toggle must never keep displaying "online" while nothing is running.
  /// [tellServer] false when the server was never told this driver went
  /// online — there is nothing to correct, only local state to tear down.
  Future<void> _revertToOffline({bool tellServer = true}) async {
    final activeToken = token ?? ApiService.authToken;
    var revertFailed = false;

    if (tellServer && activeToken != null && activeToken.isNotEmpty) {
      try {
        await apiService.toggleOnline(token: activeToken, isOnline: false);
      } catch (error) {
        // The driver is now in a state only the server can resolve: it still
        // believes they are online and will keep dispatching trips they cannot
        // receive. Logging that and moving on left them with a UI saying
        // offline and no idea anything was wrong.
        debugPrint('[Dashboard] Could not revert server online state: $error');
        revertFailed = true;
      }
    }

    if (_nativeLocationServiceActive) {
      await _stopNativeLocationService();
    }

    if (!mounted) return;
    setState(() => online = false);

    ridePollingTimer?.cancel();
    activeRideStatusTimer?.cancel();
    locationUpdateTimer?.cancel();

    if (revertFailed) _showGoOfflineFailed();
  }

  /// Tells the driver the server still has them online, and offers a retry.
  ///
  /// Deliberately a dialog rather than a snackbar: a snackbar is dismissable by
  /// a scroll and lasts a few seconds, and this is the one state where doing
  /// nothing means continuing to be sent trips that will go unanswered and
  /// count against them.
  void _showGoOfflineFailed() {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text("Couldn't go offline"),
        content: const Text(
          'Tracking has stopped on this phone, but we could not tell the '
          'server. You may still be sent ride requests until this succeeds.\n\n'
          'Check your connection and try again.',
          style: TextStyle(fontSize: 13.5, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Later'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              unawaited(_retryGoOffline());
            },
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  /// One more attempt at telling the server the driver is offline.
  ///
  /// Re-raises the same dialog on failure, so the driver can keep retrying as
  /// their connection comes back rather than being told once and left with it.
  Future<void> _retryGoOffline() async {
    final activeToken = token ?? ApiService.authToken;
    if (activeToken == null || activeToken.isEmpty) return;

    try {
      await apiService.toggleOnline(token: activeToken, isOnline: false);
      if (mounted) _showMessage("You're offline.");
    } catch (error) {
      debugPrint('[Dashboard] Retry of go-offline failed: $error');
      if (mounted) _showGoOfflineFailed();
    }
  }

  /// Tracking cannot run. Revert local *and* server state, then raise a banner
  /// the driver can act on rather than leaving them silently unreachable.
  ///
  /// [readiness] null (or `ready`) means the block wasn't a permission problem,
  /// so the ordinary offline hint is shown instead of a permission prompt.
  Future<void> _handleCannotTrack(
    LocationReadiness? readiness, {
    bool revertServerState = true,
  }) async {
    await _revertToOffline(tellServer: revertServerState);
    if (!mounted) return;
    setState(() {
      _trackingBlocked = readiness == LocationReadiness.ready
          ? null
          : readiness;
    });
  }

  // ─── Data ──────────────────────────────────────────────────────────────────

  Future<void> _loadDriver({bool showIncomingRide = false}) async {
    final activeToken = token ?? ApiService.authToken;
    if (activeToken == null) return;
    token = activeToken;
    if (mounted) setState(() => isLoadingDashboard = true);

    // These three reads are independent of each other, so fire them all at
    // once instead of waiting on each in turn — only `status` genuinely
    // depends on `dashboard`'s result, so it's kicked off afterwards.
    final dashboardFuture = _safeRequest(
      () => apiService.getDashboard(activeToken),
    );
    final profileFuture = _safeRequest(
      () => apiService.getDriverProfile(activeToken),
    );
    final activeRidesFuture = _safeRequest(
      () => apiService.getActiveRide(activeToken),
    );

    final dashboard = await dashboardFuture;
    // Fall back to /status when the dashboard endpoint is unavailable, so a
    // failed read never silently flips the driver offline.
    final status = dashboard == null
        ? await _safeRequest(() => apiService.getDriverStatus(activeToken))
        : null;
    final profile = await profileFuture;
    final activeRidesResult = await activeRidesFuture;
    final activeRides = activeRidesResult ?? [];
    // Only a read that succeeded can say the trip is over — a failed one also
    // comes back empty-handed, and must not wipe a trip still under way.
    if (activeRidesResult != null && activeRidesResult.isEmpty) {
      unawaited(StorageService.clearPickupProgress());
    }

    final driverNode = _mapOf(dashboard?['driver']);
    final statusDriver = _mapOf(status?['driver']);

    final onlineValue =
        driverNode['isOnline'] ??
        dashboard?['isOnline'] ??
        statusDriver['isOnline'] ??
        status?['isOnline'];
    final isOnline = _asBool(onlineValue) ?? online;
    final availableRides = isOnline
        ? await _safeRequest(() => apiService.getAvailableRides(activeToken)) ??
              []
        : <Map<String, dynamic>>[];

    if (!mounted) return;
    final requestedRide = availableRides.isEmpty ? null : availableRides.first;

    // The map marker is drawn as whatever this driver actually drives, and the
    // profile read above is the only place that fact arrives — hand it over so
    // the ride screens don't each have to ask for it again.
    DriverVehicle.remember(profile?['vehicleType']);

    setState(() {
      driverName = profile?['name']?.toString() ?? driverName;
      profileImageUrl = ApiService.uploadedFileUrl(profile?['profileImage']);
      // The dashboard's own rating, applied next, wins over the profile's.
      rating = _asNum(profile?['rating']) ?? rating;
      if (dashboard != null) _applyDashboard(dashboard);

      // A toggle in flight is the newer intent — don't let a dashboard read
      // that started before it flip the switch back under the driver.
      if (!isTogglingOnline) online = isOnline;
      activeRide = activeRides.isEmpty ? null : activeRides.first;
      incomingRide = requestedRide;
      isLoadingDashboard = false;
    });

    dashboardUnreadNotifications.value =
        _asInt(dashboard?['unreadNotifications']) ?? 0;

    if (!mounted) return;
    _configureRidePolling();
    // The server is the authority on whether this driver has a trip, so every
    // refresh is a chance to correct a service that thinks otherwise — the case
    // that matters is a ride finished on another screen, which would otherwise
    // leave offers suspended indefinitely.
    unawaited(_syncNativeTripState());
    // Same refresh is the natural moment to replay anything that missed the
    // service while nothing was bound.
    unawaited(_retryPendingNativeSync());

    if (online) {
      // The native service owns backend location pushes whenever it is
      // running; the 12s Dart timer below is the fallback for when the platform
      // channel is unavailable, and is gated on the native service being off.
      // Those are now the only two writers — the per-trip push timers that used
      // to run alongside them from the ride and navigation screens are gone.
      // If the native service isn't running yet (e.g. cold resume), re-sync it.
      if (!_nativeLocationServiceActive) {
        // H11: never resume tracking without re-reading live permission state.
        // A read, not a request — a cold launch must not fire a system dialog
        // the driver didn't ask for. Without this, a server-side isOnline:true
        // on a fresh install starts nothing, shows "online", and leaves
        // dispatch routing rides to a driver who cannot receive them.
        final readiness = await LocationPermissionService.readiness();
        if (readiness == LocationReadiness.ready) {
          await _startNativeLocationService(activeToken);
        } else {
          debugPrint('[Dashboard] Auto-resume blocked: $readiness');
          await _handleCannotTrack(readiness);
        }
      }
    } else {
      locationUpdateTimer?.cancel();
      // Banner is up but the driver fixed permission outside the app — clear it
      // on the next refresh. Status read only; still no prompting here.
      if (_trackingBlocked != null &&
          await LocationPermissionService.readiness() ==
              LocationReadiness.ready) {
        if (mounted) setState(() => _trackingBlocked = null);
      }
    }

    // Kept even when the native poller is running: coming back to the app
    // mid-offer cancels the notification, and the service only emits
    // `ride_offer` when an offer first appears — so without this the driver
    // would return to a screen showing nothing at all. The `displayedRideId`
    // check is what stops the two paths raising the same request twice.
    if (showIncomingRide &&
        activeRide == null &&
        requestedRide != null &&
        requestedRide['_id']?.toString() != displayedRideId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _presentRideRequest(requestedRide);
      });
    }
  }

  /// Confirms before going offline — drivers stop receiving requests, and it
  /// is easy to hit the switch by accident.
  Future<bool> _confirmGoOffline() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Go Offline?',
          style: TextStyle(
            color: AppColors.dark,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          activeRide != null
              ? 'You have a ride in progress. Going offline stops new ride requests.'
              : "You'll stop receiving new ride requests until you go online again.",
          style: const TextStyle(
            color: AppColors.muted,
            fontSize: 14,
            height: 1.5,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            style: TextButton.styleFrom(foregroundColor: AppColors.muted),
            child: const Text(
              'Stay Online',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.red),
            child: const Text(
              'Go Offline',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    return confirmed ?? false;
  }

  Future<void> _toggleOnline(bool value) async {
    if (isTogglingOnline) return;

    if (!value) {
      final confirmed = await _confirmGoOffline();
      if (!confirmed || !mounted) return;
    }

    final activeToken = token ?? ApiService.authToken;
    if (activeToken == null || activeToken.isEmpty) {
      _showMessage('Session expired. Please log in again.');
      return;
    }
    final previous = online;
    setState(() {
      isTogglingOnline = true;
      online = value;
    });
    try {
      // Permission is settled BEFORE the server is told anything. The old
      // order called toggleOnline(true) first and only then asked for
      // location, so a driver who declined the prompt was left marked online
      // server-side with nothing tracking — the dispatcher kept routing them
      // trips they could not receive, and the only thing standing between
      // that and a correct state was a revert call whose failure was logged
      // and otherwise ignored.
      //
      // Nothing to revert now: if this returns false the server was never
      // told the driver went online in the first place.
      if (value) {
        final ready = await _ensureLocationReady(revertServerState: false);
        if (!ready || !mounted) {
          // _ensureLocationReady has already raised the permission banner.
          // Put the switch back where it was; no server call was made.
          if (mounted) setState(() => online = previous);
          return;
        }
      }

      final updated = await apiService.toggleOnline(
        token: activeToken,
        isOnline: value,
      );
      if (!mounted) return;
      setState(() => online = updated);

      // The server can accept the call but keep the driver in the other state
      // (e.g. a ride still open). Say so instead of silently snapping back.
      if (updated != value) {
        _showMessage(
          value
              ? "Couldn't go online. Please try again in a moment."
              : "You're still online — finish or cancel your ride first.",
        );
      }

      if (updated) {
        // Suppress the Dart timer first, then start the native service.
        _nativeLocationServiceActive = true;
        locationUpdateTimer?.cancel();
        await _startNativeLocationService(activeToken);
        if (!mounted) return;
        _configureRidePolling();
        await _pollForIncomingRide();
      } else {
        await _stopNativeLocationService();
        ridePollingTimer?.cancel();
        activeRideStatusTimer?.cancel();
        locationUpdateTimer?.cancel();
        if (mounted) setState(() => incomingRide = null);
      }
    } on ApiException catch (error) {
      debugPrint('toggleOnline failed: ${error.message}');
      if (!mounted) return;
      setState(() => online = previous);
      _showMessage(error.message);
    } catch (e, st) {
      debugPrint('toggleOnline error: $e');
      debugPrint('toggleOnline stacktrace: $st');
      if (!mounted) return;
      setState(() => online = previous);
      _showMessage('Could not update your online status. Please try again.');
    } finally {
      if (mounted) setState(() => isTogglingOnline = false);
    }
  }

  void _configureLocationUpdates() {
    locationUpdateTimer?.cancel();
    if (_nativeLocationServiceActive) {
      debugPrint(
        '[Dashboard] _configureLocationUpdates: skipped — native service active',
      );
      return;
    }
    final activeToken = token ?? ApiService.authToken;
    if (activeToken == null || activeToken.isEmpty || !online) return;
    // Fresh session for the fallback path too — otherwise its speed filter
    // anchors on wherever the driver was when tracking last stopped.
    LocationService.resetFilterState();
    locationUpdateTimer = Timer.periodic(
      const Duration(seconds: 12),
      (_) => _sendLocationUpdate(),
    );
  }

  Future<void> _sendLocationUpdate() async {
    final activeToken = token ?? ApiService.authToken;
    if (activeToken == null || activeToken.isEmpty) return;
    try {
      await LocationService.updateCurrentDriverLocation(
        apiService: apiService,
        token: activeToken,
      );
    } catch (_) {
      // Location updates should not block dashboard or ride actions.
    }
  }

  Future<void> _startNativeLocationService(String activeToken) async {
    try {
      await _locationBridge.startTracking(
        token: activeToken,
        baseUrl: Env.baseUrl,
        locationEndpoint: Env.updateDriverLocation,
        offerEndpoint: Env.getAvailableRides,
        acceptEndpoint: Env.acceptRide,
        rejectEndpoint: Env.rejectRide,
      );
      _nativeLocationServiceActive = true;
      _nativeOfferPollingActive = true;
      _locationEventSub?.cancel();
      _locationEventSub = _locationBridge.events.listen(_onNativeLocationEvent);
      // The service must not offer trips to a driver who already has one — it
      // has no way to know that on its own after a cold start.
      unawaited(_syncNativeTripState());
      // A cold launch from an Accept button gets here with the tap still
      // waiting on the native side; nothing else would ever collect it.
      unawaited(_handleRideNotificationTap());
      debugPrint('[Dashboard] Native location service started');
    } catch (e) {
      debugPrint(
        '[Dashboard] Native service failed: $e — falling back to Dart timer',
      );
      _nativeLocationServiceActive = false;
      // Losing the native service means losing background ride offers too, so
      // the Dart poll has to come back or the driver sees nothing at all.
      _nativeOfferPollingActive = false;
      _configureLocationUpdates();
      _configureRidePolling();
    }
  }

  /// Mirrors the dashboard's trip state into the service.
  ///
  /// Kept as a fire-and-forget sync rather than a return value: a platform
  /// channel failure here should cost an offer suppression, never a ride.
  /// Tells the service an offer is settled, so the notification comes down and
  /// the poller stops re-raising it. No API call — the dashboard has already
  /// made it.
  Future<void> _dismissNativeOffer(String rideId) async {
    if (!_nativeOfferPollingActive) return;
    try {
      final outcome = await _locationBridge.dismissOffer(rideId);
      if (!outcome.didApply) {
        // An offer lives only in the running service's memory, so there is no
        // store to leave this in. Retried once the binding exists, because the
        // cost of not landing it is the driver being re-offered a ride they
        // have already answered.
        debugPrint(
          '[Dashboard] Dismiss for $rideId did not reach the service '
          '(${outcome.name}) — retrying once binding is up',
        );
        _pendingOfferDismissals.add(rideId);
        unawaited(_retryPendingNativeSync());
      }
    } catch (e) {
      debugPrint('[Dashboard] Could not dismiss native offer: $e');
    }
  }

  Future<void> _syncNativeTripState() async {
    if (!_nativeOfferPollingActive) return;
    try {
      final outcome = await _locationBridge.setOnTrip(activeRide != null);
      if (!outcome.didApply) {
        // `persisted` still lands for the next service start, so this is not
        // an error — but a service running right now has not seen it, which
        // means offers may keep arriving mid-trip until it restarts.
        debugPrint(
          '[Dashboard] Trip state not applied live (${outcome.name}) — '
          'will re-sync on the next dashboard refresh',
        );
      }
    } catch (e) {
      debugPrint('[Dashboard] Could not sync trip state to native: $e');
    }
  }

  /// Offer dismissals that never reached a live service.
  ///
  /// Small and bounded by how many offers one driver can answer while the
  /// binding is down, which in practice is one.
  final Set<String> _pendingOfferDismissals = <String>{};

  /// Replays dismissals that missed the service, once one is reachable.
  Future<void> _retryPendingNativeSync() async {
    if (_pendingOfferDismissals.isEmpty || !_nativeOfferPollingActive) return;

    final pending = List<String>.from(_pendingOfferDismissals);
    for (final rideId in pending) {
      try {
        final outcome = await _locationBridge.dismissOffer(rideId);
        if (outcome.didApply) _pendingOfferDismissals.remove(rideId);
      } catch (e) {
        debugPrint('[Dashboard] Retry of dismiss $rideId failed: $e');
      }
    }
  }

  Future<void> _stopNativeLocationService() async {
    try {
      await _locationBridge.stopTracking();
      debugPrint('[Dashboard] Native location service stopped');
    } catch (e) {
      debugPrint('[Dashboard] Native service stop failed: $e');
    } finally {
      _nativeLocationServiceActive = false;
      _nativeOfferPollingActive = false;
      _nativelyResolvedRides.clear();
      _locationEventSub?.cancel();
      _locationEventSub = null;
    }
  }

  void _onNativeLocationEvent(DriverLocationEvent event) {
    if (!mounted) return;
    switch (event.type) {
      case 'auth_revoked':
        // The native service got a 401 and has already torn its own session
        // down. Follow it here so the UI doesn't keep showing an online driver
        // with a dead credential.
        debugPrint('[Dashboard] Native auth revoked — signing out');
        _nativeLocationServiceActive = false;
        _nativeOfferPollingActive = false;
        _locationEventSub?.cancel();
        _locationEventSub = null;
        setState(() => online = false);
        ridePollingTimer?.cancel();
        activeRideStatusTimer?.cancel();
        locationUpdateTimer?.cancel();
        AuthService.logout(reason: LogoutReason.sessionExpired);
        break;
      case 'session_aborted':
        // The native service could not run and has already torn itself down.
        // Distinct from status/online:false, which is an ordinary go-offline.
        unawaited(
          _onNativeSessionAborted(
            event.data['reason']?.toString() ?? 'unknown',
            event.data['detail']?.toString(),
          ),
        );
        break;
      case 'ride_offer':
        _onNativeRideOffer(event);
        break;
      case 'ride_offer_cleared':
        _onNativeRideOfferCleared(event);
        break;
      case 'ride_action_result':
        unawaited(_onNativeRideActionResult(event.data));
        break;
      case 'push_status':
        debugPrint('[Dashboard] Native push: ${event.data['status']}');
        break;
      case 'error':
        debugPrint('[Dashboard] Native error: ${event.data['message']}');
        break;
    }
  }

  /// The service found a trip. In the foreground it is ours to present — the
  /// service deliberately withholds the notification while the app is on screen
  /// so one request does not both ring and pop.
  void _onNativeRideOffer(DriverLocationEvent event) {
    final ride = event.ride;
    final rideId = event.rideId;
    if (ride == null || rideId == null) {
      debugPrint('[Dashboard] Ride offer arrived without a usable payload');
      return;
    }
    if (activeRide != null || isRideDialogOpen) return;
    if (rideId == displayedRideId) return;

    debugPrint('[Dashboard] Native ride offer: $rideId');
    setState(() => incomingRide = ride);
    _presentRideRequest(ride);
  }

  /// The offer is gone for a reason that isn't the driver answering it — most
  /// often another driver took it. Close the dialog rather than leaving them
  /// counting down on a trip that no longer exists.
  void _onNativeRideOfferCleared(DriverLocationEvent event) {
    final rideId = event.rideId;
    final reason = event.data['reason']?.toString() ?? 'unknown';
    debugPrint('[Dashboard] Ride offer $rideId cleared: $reason');

    if (rideId == null || rideId != displayedRideId || !isRideDialogOpen) {
      if (mounted && rideId != null && incomingRide?['_id'] == rideId) {
        setState(() => incomingRide = null);
      }
      return;
    }

    // 'expired' is left alone: the dialog runs its own countdown to the same
    // deadline and closing it here would race that, skipping the auto-reject
    // the backend expects.
    if (reason != 'taken' && reason != 'accepted' && reason != 'declined') {
      return;
    }

    // Marked resolved before popping so the dialog's close handler does not
    // auto-reject a ride that is already settled.
    _nativelyResolvedRides.add(rideId);
    rideRequestTimer?.cancel();
    if (Navigator.canPop(context)) Navigator.pop(context);
    if (reason == 'taken') {
      _showMessage('That ride was assigned to another driver.');
    }
  }

  /// Outcome of an accept or decline the *notification* triggered.
  Future<void> _onNativeRideActionResult(Map<String, dynamic> data) async {
    final action = data['action']?.toString();
    final rideId = data['rideId']?.toString();
    final success = data['success'] == true;
    if (rideId == null) return;

    debugPrint('[Dashboard] Native $action for $rideId: success=$success');
    _nativelyResolvedRides.add(rideId);

    if (!success) {
      if (mounted) {
        _showMessage(
          data['message']?.toString() ??
              (action == 'accept'
                  ? 'Could not accept that ride. It may have been taken.'
                  : 'Could not decline that ride.'),
        );
      }
      // The offer is gone either way; refresh so the UI matches the server
      // rather than the tap the driver made.
      if (mounted) await _loadDriver(showIncomingRide: false);
      return;
    }

    if (action == 'accept') {
      await _openAcceptedRide(rideId);
    } else if (mounted) {
      setState(() => incomingRide = null);
    }
  }

  /// Puts the driver on the trip the notification accepted for them.
  ///
  /// The ride is re-read from the server rather than trusted from the
  /// notification payload: by the time the app is up the trip has an OTP, an
  /// assigned status and a rider — none of which the offer carried.
  Future<void> _openAcceptedRide(String rideId) async {
    final activeToken = token ?? ApiService.authToken;
    if (activeToken == null || !mounted) return;

    final rides = await _safeRequest(
      () => apiService.getActiveRide(activeToken),
    );
    final ride = (rides == null || rides.isEmpty) ? null : rides.first;
    if (!mounted) return;

    if (ride == null) {
      // Accepted, but the trip is not on the active list any more — cancelled
      // by the rider, most likely. A full refresh is the honest answer.
      await _loadDriver(showIncomingRide: false);
      return;
    }

    setState(() {
      incomingRide = null;
      activeRide = ride;
    });
    ridePollingTimer?.cancel();
    locationUpdateTimer?.cancel();
    _configureRidePolling();

    if (isRideDialogOpen && Navigator.canPop(context)) {
      rideRequestTimer?.cancel();
      Navigator.pop(context);
    }

    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => RideDetailsScreen(ride: ride)),
    ).then((_) {
      if (mounted) _loadDriver(showIncomingRide: false);
    });
  }

  /// Drains the notification tap that brought the app to the front, if any.
  ///
  /// Called on resume as well as on start: Accept is normally a cold launch,
  /// but tapping the body of the offer while the app is merely backgrounded
  /// arrives through the same door.
  Future<void> _handleRideNotificationTap() async {
    if (!_nativeOfferPollingActive) return;
    Map<String, dynamic>? tap;
    try {
      tap = await _locationBridge.consumeRideNotificationAction();
    } catch (e) {
      debugPrint('[Dashboard] Could not read notification action: $e');
      return;
    }
    if (tap == null || !mounted) return;

    final action = tap['action']?.toString();
    final rideId = tap['rideId']?.toString();
    if (rideId == null) return;
    debugPrint('[Dashboard] Opened from notification: $action $rideId');

    final result = tap['result'];
    if (result is Map) {
      // The native call already finished before the app was up — no event is
      // coming, so this cached copy is the only delivery.
      await _onNativeRideActionResult(Map<String, dynamic>.from(result));
      return;
    }

    if (action == 'accept') {
      // Still in flight. `ride_action_result` will land on the event stream.
      _showMessage('Accepting ride…');
    }
    // 'open' needs nothing: the offer is still live, and the ride_offer event
    // that the service replays on connect raises the dialog.
  }

  Future<void> _onNativeSessionAborted(String reason, String? detail) async {
    debugPrint('[Dashboard] Native session aborted: $reason ($detail)');

    _nativeLocationServiceActive = false;
    _locationEventSub?.cancel();
    _locationEventSub = null;

    final isPermissionProblem =
        reason == 'location_permission' || reason == 'foreground_denied';

    // For a permission abort, read the live status so the banner says the right
    // thing. Anything else isn't fixable by granting something, so fall back to
    // the plain offline state plus a message.
    await _handleCannotTrack(
      isPermissionProblem ? await LocationPermissionService.readiness() : null,
    );

    if (!isPermissionProblem && mounted) {
      _showMessage('Tracking stopped unexpectedly. Please go online again.');
    }
  }

  // ─── Ride polling ──────────────────────────────────────────────────────────

  void _configureRidePolling() {
    ridePollingTimer?.cancel();
    activeRideStatusTimer?.cancel();
    final activeToken = token ?? ApiService.authToken;
    if (!online || activeToken == null || activeToken.isEmpty) {
      return;
    }

    if (activeRide == null) {
      // The native service polls for offers whenever it is running, and it is
      // the only poller that survives the app being closed. Running this timer
      // alongside it would just double the requests and race to raise the same
      // ride twice.
      if (!_nativeOfferPollingActive) {
        ridePollingTimer = Timer.periodic(
          const Duration(seconds: 10),
          (_) => _pollForIncomingRide(),
        );
      }
    } else {
      // Poll active ride status to detect completion/cancellation externally.
      activeRideStatusTimer = Timer.periodic(
        const Duration(seconds: 15),
        (_) => _pollActiveRideStatus(),
      );
    }
  }

  Future<void> _pollActiveRideStatus() async {
    final activeToken = token ?? ApiService.authToken;
    if (!mounted || activeToken == null || activeRide == null) return;
    try {
      final rides = await apiService.getActiveRide(activeToken);
      if (!mounted) return;
      if (rides.isEmpty) {
        // Ride completed/cancelled outside dashboard - clear stale state
        setState(() => activeRide = null);
        unawaited(StorageService.clearPickupProgress());
        _configureRidePolling(); // restart incoming ride polling
        // The trip is over, so the service may start offering again.
        unawaited(_syncNativeTripState());
      } else {
        setState(() => activeRide = rides.first);
      }
    } catch (_) {}
  }

  Future<void> _pollForIncomingRide() async {
    final activeToken = token ?? ApiService.authToken;
    if (_nativeOfferPollingActive) return;
    if (!mounted ||
        !online ||
        activeToken == null ||
        activeToken.isEmpty ||
        activeRide != null ||
        isRideDialogOpen) {
      return;
    }
    try {
      final rides = await apiService.getAvailableRides(activeToken);
      if (!mounted || rides.isEmpty) return;
      final ride = rides.first;
      final rideId = ride['_id']?.toString();
      if (rideId != null && rideId == displayedRideId) return;
      setState(() => incomingRide = ride);
      _presentRideRequest(ride);
    } catch (_) {
      // Keep polling quietly.
    }
  }

  Future<void> _presentRideRequest(Map<String, dynamic> ride) async {
    if (!mounted || isRideDialogOpen) return;
    final rideId = ride['_id']?.toString();
    setState(() {
      isRideDialogOpen = true;
      rideRequestCountdown = 60;
      if (rideId != null) displayedRideId = rideId;
    });
    final resolvedPickup = await _resolvePointAddress(
      ride['pickup'],
      fallback: 'Pickup location',
    );
    final resolvedDrop = await _resolvePointAddress(
      ride['drop'],
      fallback: 'Drop location',
    );
    if (!mounted) {
      // The widget is already gone — never call setState() on an unmounted
      // State (it throws). Just clear the flag directly.
      isRideDialogOpen = false;
      return;
    }
    final countdownNotifier = ValueNotifier<int>(60);
    bool timerCancelled = false;
    void cancelTimer() {
      if (!timerCancelled) {
        timerCancelled = true;
        rideRequestTimer?.cancel();
      }
    }

    rideRequestTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || timerCancelled) {
        timer.cancel();
        return;
      }
      rideRequestCountdown--;
      countdownNotifier.value = rideRequestCountdown;
      if (rideRequestCountdown <= 0) {
        cancelTimer();
        if (mounted && Navigator.canPop(context)) {
          Navigator.pop(context);
        }
      }
    });
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => RideRequestDialog(
        ride: ride,
        countdownNotifier: countdownNotifier,
        actionRunningNotifier: _isRideActionRunning,
        resolvedPickup: resolvedPickup,
        resolvedDrop: resolvedDrop,
        onAccept: () {
          cancelTimer();
          Navigator.pop(dialogContext);
          _acceptIncomingRide(ride);
        },
        onReject: () {
          cancelTimer();
          Navigator.pop(dialogContext);
          _rejectIncomingRide(ride);
        },
        getPlaceText: _placeText,
      ),
    );
    // Dialog fully closed — safe to clean up
    cancelTimer();
    await Future.microtask(() {});
    countdownNotifier.dispose();
    if (mounted) {
      setState(() => isRideDialogOpen = false);
      // Auto-reject if timer expired — unless this ride was already settled
      // elsewhere. A notification Accept closes this dialog too, and rejecting
      // straight after accepting would hand back a trip the driver just took.
      if (rideRequestCountdown <= 0 &&
          !(rideId != null && _nativelyResolvedRides.contains(rideId))) {
        _rejectIncomingRide(ride);
      }
    }
    if (rideId != null) _nativelyResolvedRides.remove(rideId);
  }

  Future<void> _acceptIncomingRide(Map<String, dynamic> ride) async {
    final activeToken = token ?? ApiService.authToken;
    final rideId = ride['_id']?.toString();
    if (activeToken == null || rideId == null) return;
    if (mounted) _isRideActionRunning.value = true;
    try {
      await apiService.acceptRide(token: activeToken, rideId: rideId);
      // Settled here, so the service drops the offer and suspends new ones
      // without issuing a second accept of its own.
      _nativelyResolvedRides.add(rideId);
      await _dismissNativeOffer(rideId);
      if (!mounted) return;
      setState(() {
        incomingRide = null;
        activeRide = ride;
      });
      unawaited(_syncNativeTripState());
      ridePollingTimer?.cancel();
      locationUpdateTimer?.cancel();
      _configureRidePolling(); // start activeRide status polling
      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => RideDetailsScreen(ride: ride)),
        ).then((_) {
          if (mounted) _loadDriver(showIncomingRide: false);
        });
      }
    } on ApiException catch (error) {
      if (mounted) _showMessage(error.message);
    } finally {
      if (mounted) _isRideActionRunning.value = false;
    }
  }

  Future<void> _rejectIncomingRide(Map<String, dynamic> ride) async {
    final activeToken = token ?? ApiService.authToken;
    final rideId = ride['_id']?.toString();
    if (activeToken == null || rideId == null) return;
    if (mounted) _isRideActionRunning.value = true;
    try {
      await apiService.rejectRide(token: activeToken, rideId: rideId);
      _nativelyResolvedRides.add(rideId);
      await _dismissNativeOffer(rideId);
      if (!mounted) return;
      setState(() => incomingRide = null);
      _showMessage("Ride request rejected.");
    } on ApiException catch (error) {
      if (mounted) _showMessage(error.message);
    } finally {
      if (mounted) _isRideActionRunning.value = false;
    }
  }

  /// Copies the figures of `GET /api/drivers/dashboard` onto the screen. A
  /// field the response leaves out keeps its last value.
  ///
  /// The payload is nested — data[0] = { driver, today, weekly, wallet,
  /// acceptanceRate, unreadNotifications, recentTrips } — and flat keys are
  /// still read as a fallback for older builds of the API.
  void _applyDashboard(Map<String, dynamic> dashboard) {
    final driverNode = _mapOf(dashboard['driver']);
    final todayNode = _mapOf(dashboard['today']);
    final weeklyNode = _mapOf(dashboard['weekly']);

    // Every figure is guarded. Assigned raw, a backend that answers with "42"
    // or 42.0 threw a type error inside setState, which takes the whole
    // dashboard build down rather than one stale number.
    rating = _asNum(driverNode['rating']) ?? rating;
    totalRides = _asInt(driverNode['totalRides']) ?? totalRides;
    todayEarnings =
        _asNum(todayNode['earnings']) ??
        _asNum(dashboard['todayEarnings']) ??
        todayEarnings;
    todayRidesCount =
        _asInt(todayNode['trips']) ??
        _asInt(dashboard['todayRidesCount']) ??
        todayRidesCount;
    weeklyEarnings = _asNum(weeklyNode['earnings']) ?? weeklyEarnings;
    weeklyRidesCount = _asInt(weeklyNode['trips']) ?? weeklyRidesCount;

    final rate = _asNum(dashboard['acceptanceRate']);
    acceptanceRate = rate == null ? "-" : "${rate.round()}%";

    final trips = dashboard['recentTrips'];
    recentTrips = trips is List
        ? [
            for (final trip in trips)
              if (trip is Map) Map<String, dynamic>.from(trip),
          ]
        : const [];
  }

  // ─── Helpers ───────────────────────────────────────────────────────────────

  Future<T?> _safeRequest<T>(Future<T> Function() request) async {
    try {
      return await request();
    } catch (_) {
      return null;
    }
  }

  int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  num? _asNum(Object? value) {
    if (value is num) return value;
    if (value is String) return num.tryParse(value);
    return null;
  }

  bool? _asBool(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final text = value.toLowerCase();
      if (text == 'true' || text == '1') return true;
      if (text == 'false' || text == '0') return false;
    }
    return null;
  }

  Map<String, dynamic> _mapOf(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : const {};

  String _placeText(dynamic point, {required String fallback}) {
    final ll = MapUtils.ridePointToLatLng(point);
    if (ll != null) return "${ll.latitude}, ${ll.longitude}";
    return fallback;
  }

  Future<String> _reverseGeocode(double lat, double lng) async {
    return MapUtils.reverseGeocode(lat, lng);
  }

  Future<String> _resolvePointAddress(
    dynamic point, {
    required String fallback,
  }) async {
    final ll = MapUtils.ridePointToLatLng(point);
    if (ll != null) {
      return _reverseGeocode(ll.latitude, ll.longitude);
    }
    return fallback;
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

// ── Standalone widgets ────────────────────────────────────────────────────────

class _PopupStat extends StatelessWidget {
  final String title;
  final String sub;
  final IconData icon;
  const _PopupStat({
    required this.title,
    required this.sub,
    required this.icon,
  });
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Icon(icon, color: AppColors.primary, size: 22),
          const SizedBox(height: 8),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.dark,
              fontWeight: FontWeight.w800,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            sub,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _PopupLocation extends StatelessWidget {
  final Color color;
  final String label;
  final String title;

  /// Left out of a multi-pickup ride's rows, whose numbered labels already
  /// say what each stop is.
  final String? subtitle;

  /// Caps the address. Unset, it wraps freely, as a single-pickup ride's
  /// rows always have.
  final int? maxLines;
  const _PopupLocation({
    required this.color,
    required this.label,
    required this.title,
    this.subtitle,
    this.maxLines,
  });
  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                title,
                maxLines: maxLines,
                overflow: maxLines == null ? null : TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.dark,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The in-app ride request, with its countdown and Accept / Reject.
///
/// Public so a widget test can pump it directly; only the dashboard shows it.
class RideRequestDialog extends StatelessWidget {
  final Map<String, dynamic> ride;
  final ValueNotifier<int> countdownNotifier;
  final ValueNotifier<bool> actionRunningNotifier;
  final VoidCallback onAccept;
  final VoidCallback onReject;
  final String Function(dynamic point, {required String fallback}) getPlaceText;
  final String resolvedPickup;
  final String resolvedDrop;
  const RideRequestDialog({
    super.key,
    required this.ride,
    required this.countdownNotifier,
    required this.actionRunningNotifier,
    required this.onAccept,
    required this.onReject,
    required this.getPlaceText,
    required this.resolvedPickup,
    required this.resolvedDrop,
  });
  String _timerText(int countdown) {
    final minutes = countdown ~/ 60;
    final seconds = countdown % 60;
    return "${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}";
  }

  Color _timerColor(int countdown) {
    if (countdown <= 10) return AppColors.red;
    if (countdown <= 30) return const Color(0xFFFF9500);
    return AppColors.green;
  }

  @override
  Widget build(BuildContext context) {
    // What kind of trip this is — a city ride, an intercity run or a parcel.
    // Everything else on the offer looks the same across the three, so this
    // leads the dialog rather than sitting somewhere in the details.
    final type = RideTypeInfo.fromRide(ride);
    final fare = AppFormatters.money(
      ride['estimatedFare'] ?? ride['finalFare'],
    );
    // `available-ride` now reports the two legs separately as pickupDistance /
    // dropDistance; `distance` is the older single field and is kept as the
    // fallback so a ride from any other endpoint still renders.
    final distance = AppFormatters.decimal2(
      ride['dropDistance'] ?? ride['distance'],
    );
    final duration = AppFormatters.decimal2(ride['duration']);
    final payment = ride['paymentMethod']?.toString() ?? '-';
    final pickup = resolvedPickup;
    final drop = resolvedDrop;
    // A second pickup is a stop the driver commits to by accepting, so it has
    // to be on the request itself — the tag in the header, and its own row.
    final stops = RideStops.fromRide(ride);
    final multiPickup = stops.hasMultiplePickups;
    final actions = ValueListenableBuilder<bool>(
      valueListenable: actionRunningNotifier,
      builder: (context, isRunning, _) => Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 54,
              child: OutlinedButton(
                onPressed: isRunning ? null : onReject,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.red,
                  side: const BorderSide(color: AppColors.red, width: 2),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.close_rounded, size: 20),
                    SizedBox(width: 8),
                    Text(
                      "Reject",
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: SizedBox(
              height: 54,
              child: ElevatedButton(
                onPressed: isRunning ? null : onAccept,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.green,
                  foregroundColor: AppColors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.check_rounded, size: 20),
                    SizedBox(width: 8),
                    Text(
                      "Accept",
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      backgroundColor: Colors.transparent,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .15),
              blurRadius: 30,
              offset: const Offset(0, 15),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header with timer
            Container(
              padding: const EdgeInsets.all(20),
              decoration: const BoxDecoration(
                color: AppColors.navy,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Container(
                        height: 56,
                        width: 56,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .20),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Icon(
                          type.icon,
                          color: AppColors.white,
                          size: 32,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              type.requestHeadline,
                              style: const TextStyle(
                                color: AppColors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.5,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              type.requestSubtitle,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: multiPickup
                        ? Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              RideTypeBadge(type: type, onDark: true),
                              MultiPickupTag(count: stops.pickups.length),
                            ],
                          )
                        : RideTypeBadge(type: type, onDark: true),
                  ),
                  const SizedBox(height: 16),
                  ValueListenableBuilder<int>(
                    valueListenable: countdownNotifier,
                    builder: (context, countdown, child) {
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .15),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              height: 32,
                              width: 32,
                              child: CircularProgressIndicator(
                                value: (countdown / 60).clamp(0.0, 1.0),
                                strokeWidth: 3,
                                backgroundColor: Colors.white.withValues(
                                  alpha: .25,
                                ),
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  _timerColor(countdown),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _timerText(countdown),
                                  style: const TextStyle(
                                    color: AppColors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1,
                                  ),
                                ),
                                const Text(
                                  "seconds left",
                                  style: TextStyle(
                                    color: Colors.white70,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            // Content
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.grey,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppColors.line),
                      ),
                      child: multiPickup
                          ? _multiPickupStops(stops)
                          : Column(
                              children: [
                                _PopupLocation(
                                  color: AppColors.green,
                                  label: "PICKUP",
                                  title: pickup,
                                  subtitle: type.isParcel
                                      ? "Collect the package here"
                                      : "Passenger pickup point",
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                  child: Container(
                                    height: 1,
                                    color: AppColors.line,
                                  ),
                                ),
                                _PopupLocation(
                                  color: AppColors.red,
                                  label: "DROP-OFF",
                                  title: drop,
                                  subtitle: type.isParcel
                                      ? "Hand it to the receiver here"
                                      : "Destination",
                                ),
                              ],
                            ),
                    ),
                    // Who receives the package, what it weighs and how to
                    // handle it — a parcel driver has no passenger to ask.
                    if (type.isParcel) ...[
                      const SizedBox(height: 14),
                      ParcelDetailsCard(type: type),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: _PopupStat(
                            title: "$distance Km",
                            sub: "Distance",
                            icon: Icons.route_rounded,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _PopupStat(
                            title: "$duration min",
                            sub: "Duration",
                            icon: Icons.timer_outlined,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 14,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.green.withValues(alpha: .10),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: AppColors.green.withValues(alpha: .30),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.currency_rupee_rounded,
                                  color: AppColors.green,
                                  size: 20,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        fare,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: AppColors.green,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      const Text(
                                        "Estimated Fare",
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: AppColors.muted,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 14,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: .10),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: AppColors.primary.withValues(alpha: .30),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.payments_outlined,
                                  color: AppColors.primaryDark,
                                  size: 20,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        payment,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: AppColors.primaryDark,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      const Text(
                                        "Payment Mode",
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: AppColors.muted,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    // A multi-pickup ride's stop list is taller, so its buttons
                    // are pinned under the scroll area instead: Accept must
                    // never be something the driver has to scroll to find.
                    if (!multiPickup) ...[const SizedBox(height: 20), actions],
                  ],
                ),
              ),
            ),
            if (multiPickup)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: actions,
              ),
          ],
        ),
      ),
    );
  }

  /// Pickup 1, every further pickup, then the drop — the order the driver
  /// drives them in.
  ///
  /// Each address is held to two lines: a pickup entered as a landmark runs
  /// past 150 characters, and three unbounded rows push the fare off a small
  /// phone. Pickups after the first print the address the rider chose rather
  /// than a reverse-geocoded one — the request cannot wait on another lookup.
  Widget _multiPickupStops(RideStops stops) {
    final rows = <Widget>[
      _PopupLocation(
        color: AppColors.green,
        label: "PICKUP 1",
        title: resolvedPickup,
        maxLines: 2,
      ),
      for (var i = 1; i < stops.pickups.length; i++)
        _PopupLocation(
          color: extraPickupColor,
          label: "PICKUP ${i + 1}",
          title: stops.pickups[i].displayAddress,
          maxLines: 2,
        ),
      _PopupLocation(
        color: AppColors.red,
        label: "DROP-OFF",
        title: resolvedDrop,
        maxLines: 2,
      ),
    ];
    return Column(
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Container(height: 1, color: AppColors.line),
            ),
          rows[i],
        ],
      ],
    );
  }
}

// @lib/constants/env.dart   @lib/screens/daily_earnings_screen.dart

// Implement all these filters with the Filter icon at the top and remove the Daily and weekly tabs and by Default show Daily Earnings and at the Daily Earnings summary show last 7 days earnings and for the other filters this month and last month show all the earning dates with the amount and also compare

// Updated Supported Filters (GET /api/drivers/earnings?filter=...):
// today (or daily)
// this_week (or weekly)
// last_week
// last_7_days 🆕 (Last 7 rolling days from today)
// this_month (or monthly)
// last_month
// custom (requires startDate=YYYY-MM-DD & endDate=YYYY-MM-DD)
// all
