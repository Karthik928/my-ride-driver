import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../models/ride_stops.dart';
import '../services/api_service.dart';
import '../widgets/ride_stop_widgets.dart';
import '../widgets/ui.dart';
import 'ride_history_details_screen.dart';

/// Published by [RidesScreen] so the shell's app bar can host its filter
/// action, the same way the dashboard publishes its unread badge count.
final ValueNotifier<VoidCallback?> ridesFilterAction = ValueNotifier(null);

/// True while a non-default period filter is applied, so the shell can tint
/// the funnel icon.
final ValueNotifier<bool> ridesFilterActive = ValueNotifier(false);

enum RidePeriod { all, today, week, month }

class RidesScreen extends StatefulWidget {
  final bool showAppBar;

  /// Renders these rides instead of calling the API. Used by widget tests and
  /// the screen gallery; null in the real app.
  @visibleForTesting
  final List<Map<String, dynamic>>? previewRides;

  const RidesScreen({super.key, this.showAppBar = true, this.previewRides});

  @override
  State<RidesScreen> createState() => _RidesScreenState();
}

class _RidesScreenState extends State<RidesScreen> {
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

  final ApiService apiService = ApiService();
  late Future<List<Map<String, dynamic>>> ridesFuture;

  int tabIndex = 0;
  RidePeriod period = RidePeriod.all;

  @override
  void initState() {
    super.initState();
    ridesFuture = _load();
    ridesFilterAction.value = _openFilterSheet;
  }

  @override
  void dispose() {
    if (ridesFilterAction.value == _openFilterSheet) {
      ridesFilterAction.value = null;
    }
    ridesFilterActive.value = false;
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _load() {
    final preview = widget.previewRides;
    if (preview != null) return Future.value(preview);

    final token = ApiService.authToken;
    if (token == null || token.isEmpty) {
      return Future.value(<Map<String, dynamic>>[]);
    }
    return apiService.getRideHistory(token);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: widget.showAppBar
          ? DriverAppBar(
              title: "My Rides",
              showBack: true,
              actions: [
                IconButton(
                  tooltip: 'Filter',
                  onPressed: _openFilterSheet,
                  icon: Icon(
                    Icons.filter_alt_outlined,
                    color: period == RidePeriod.all
                        ? AppColors.dark
                        : AppColors.primaryDark,
                    size: 22,
                  ),
                ),
              ],
            )
          : null,
      body: SafeArea(
        top: false,
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: ridesFuture,
          builder: (context, snapshot) {
            final rides = _filtered(snapshot.data ?? const []);
            final grouped = _groupByDay(rides);
            final isLoading =
                snapshot.connectionState == ConnectionState.waiting;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TabBar(
                  tabIndex: tabIndex,
                  onTap: (i) => setState(() => tabIndex = i),
                ),

                if (isLoading)
                  const LinearProgressIndicator(
                    minHeight: 2,
                    color: AppColors.primary,
                    backgroundColor: AppColors.line,
                  ),

                if (period != RidePeriod.all)
                  _FilterChipBar(
                    label: _periodLabel(period),
                    onClear: () => _applyPeriod(RidePeriod.all),
                  ),

                Expanded(
                  child: RefreshIndicator(
                    color: AppColors.primary,
                    onRefresh: () async {
                      final future = _load();
                      setState(() {
                        ridesFuture = future;
                      });
                      await future;
                    },
                    child: rides.isEmpty && !isLoading
                        ? const _EmptyState()
                        : ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                            children: [
                              for (final entry in grouped.entries) ...[
                                _DayHeader(
                                  label: entry.key,
                                  rides: entry.value,
                                  money: _money,
                                ),
                                const SizedBox(height: 12),
                                for (final ride in entry.value) ...[
                                  _RideCard(
                                    ride: ride,
                                    time: _timeLabel(_rideDate(ride)),
                                    fare: _money(ride['fare']),
                                  ),
                                  const SizedBox(height: 14),
                                ],
                                const SizedBox(height: 8),
                              ],
                            ],
                          ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ─── Filtering ─────────────────────────────────────────────────────────────

  List<Map<String, dynamic>> _filtered(List<Map<String, dynamic>> rides) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    return rides.where((ride) {
      final status = _status(ride);
      if (tabIndex == 1 && status != 'COMPLETED') return false;
      if (tabIndex == 2 && status != 'CANCELLED') return false;

      if (period == RidePeriod.all) return true;

      final date = _rideDate(ride);
      if (date == null) return false;

      switch (period) {
        case RidePeriod.today:
          return !date.isBefore(today);
        case RidePeriod.week:
          return !date.isBefore(
            today.subtract(Duration(days: today.weekday - 1)),
          );
        case RidePeriod.month:
          return !date.isBefore(DateTime(now.year, now.month));
        case RidePeriod.all:
          return true;
      }
    }).toList();
  }

  void _applyPeriod(RidePeriod value) {
    setState(() => period = value);
    ridesFilterActive.value = value != RidePeriod.all;
  }

  Future<void> _openFilterSheet() async {
    final selected = await showModalBottomSheet<RidePeriod>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Container(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
        decoration: const BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 18),
                  decoration: BoxDecoration(
                    color: AppColors.line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const Text(
                'Filter rides',
                style: TextStyle(
                  color: AppColors.dark,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 14),
              for (final value in RidePeriod.values)
                _FilterOption(
                  label: _periodLabel(value),
                  selected: value == period,
                  onTap: () => Navigator.pop(sheetContext, value),
                ),
            ],
          ),
        ),
      ),
    );

    if (selected != null) _applyPeriod(selected);
  }

  String _periodLabel(RidePeriod value) {
    switch (value) {
      case RidePeriod.today:
        return 'Today';
      case RidePeriod.week:
        return 'This week';
      case RidePeriod.month:
        return 'This month';
      case RidePeriod.all:
        return 'All time';
    }
  }

  // ─── Grouping / formatting ─────────────────────────────────────────────────

  Map<String, List<Map<String, dynamic>>> _groupByDay(
    List<Map<String, dynamic>> rides,
  ) {
    final sorted = [...rides]
      ..sort((a, b) {
        final da = _rideDate(a);
        final db = _rideDate(b);
        if (da == null || db == null) return 0;
        return db.compareTo(da);
      });

    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final ride in sorted) {
      grouped.putIfAbsent(_dateLabel(_rideDate(ride)), () => []).add(ride);
    }
    return grouped;
  }

  static DateTime? _rideDate(Map<String, dynamic> ride) {
    final raw = ride['completedAt'] ?? ride['createdAt'];
    return DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
  }

  String _status(Map<String, dynamic> ride) =>
      ride['status']?.toString().toUpperCase() ?? '';

  String _dateLabel(DateTime? date) {
    if (date == null) return 'Unknown date';
    return '${date.day} ${_months[date.month - 1]} ${date.year}';
  }

  static String _timeLabel(DateTime? date) {
    if (date == null) return '--:--';
    final hour = date.hour > 12
        ? date.hour - 12
        : (date.hour == 0 ? 12 : date.hour);
    final minute = date.minute.toString().padLeft(2, '0');
    final period = date.hour >= 12 ? 'PM' : 'AM';
    return '${hour.toString().padLeft(2, '0')}:$minute $period';
  }

  /// ₹1,650.00 — two decimals with thousands grouping.
  static String _money(Object? value) {
    final number = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '') ?? 0;
    final parts = number.toStringAsFixed(2).split('.');
    final whole = parts.first;
    final grouped = whole.length > 3
        ? '${whole.substring(0, whole.length - 3)},${whole.substring(whole.length - 3)}'
        : whole;
    return '₹$grouped.${parts.last}';
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tab bar
// ─────────────────────────────────────────────────────────────────────────────

class _TabBar extends StatelessWidget {
  const _TabBar({required this.tabIndex, required this.onTap});

  final int tabIndex;
  final ValueChanged<int> onTap;

  static const _labels = ['All Rides', 'Completed', 'Cancelled'];

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.line)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < _labels.length; i++)
            Expanded(
              child: InkWell(
                onTap: () => onTap(i),
                child: _Tab(label: _labels[i], selected: i == tabIndex),
              ),
            ),
        ],
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.label, required this.selected});

  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 4),
          child: Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: selected ? AppColors.green : AppColors.dark,
              fontSize: 15,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
        Container(
          height: 2,
          color: selected ? AppColors.green : Colors.transparent,
        ),
      ],
    );
  }
}

/// Row in the filter sheet. Plain [InkWell] rather than [ListTile] so it can
/// live inside the sheet's coloured container without hiding its ink.
class _FilterOption extends StatelessWidget {
  const _FilterOption({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: AppColors.dark,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Icon(
              selected ? Icons.check_circle_rounded : Icons.circle_outlined,
              color: selected ? AppColors.green : AppColors.line,
              size: 22,
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Active filter bar
// ─────────────────────────────────────────────────────────────────────────────

class _FilterChipBar extends StatelessWidget {
  const _FilterChipBar({required this.label, required this.onClear});

  final String label;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: InkWell(
          onTap: onClear,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.primaryLight,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: AppColors.primary.withValues(alpha: .35),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: AppColors.primaryDark,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(
                  Icons.close_rounded,
                  size: 14,
                  color: AppColors.primaryDark,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Day header
// ─────────────────────────────────────────────────────────────────────────────

class _DayHeader extends StatelessWidget {
  const _DayHeader({
    required this.label,
    required this.rides,
    required this.money,
  });

  final String label;
  final List<Map<String, dynamic>> rides;
  final String Function(Object?) money;

  @override
  Widget build(BuildContext context) {
    // Cancelled rides aren't earnings, so they don't count toward the total.
    final earned = rides
        .where((r) => r['status']?.toString().toUpperCase() != 'CANCELLED')
        .fold<double>(0, (total, r) {
          final fare = r['fare'];
          return total + (fare is num ? fare.toDouble() : 0);
        });

    return Row(
      children: [
        const Icon(
          Icons.calendar_month_outlined,
          size: 18,
          color: AppColors.dark,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.dark,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 10),
        // One rich span rather than two loose Texts, so the summary can
        // ellipsize instead of overflowing on narrow screens.
        Flexible(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text:
                      '${rides.length} ${rides.length == 1 ? 'Ride' : 'Rides'}  •  ',
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                TextSpan(
                  text: money(earned),
                  style: const TextStyle(
                    color: AppColors.green,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Ride card
// ─────────────────────────────────────────────────────────────────────────────

class _RideCard extends StatelessWidget {
  const _RideCard({required this.ride, required this.time, required this.fare});

  final Map<String, dynamic> ride;
  final String time;
  final String fare;

  @override
  Widget build(BuildContext context) {
    final status = ride['status']?.toString().toUpperCase() ?? '';
    final isCancelled = status == 'CANCELLED';
    final payment = ride['paymentMethod']?.toString().toUpperCase() ?? '';

    final pickup = _splitAddress(ride['pickupAddress']);
    final drop = _splitAddress(ride['dropAddress']);
    final stops = RideStops.fromRide(ride);
    final laterPickups = stops.hasMultiplePickups
        ? [
            for (final stop in stops.pickups.skip(1))
              _splitAddress(stop.displayAddress),
          ]
        : const <({String title, String subtitle})>[];

    final distance = _distanceLabel(ride['distance']);
    final duration = _durationLabel(ride['duration']);

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => RideHistoryDetailsScreen(
            rideId: ride['rideId']?.toString() ?? ride['_id']?.toString() ?? '',
            token: ApiService.authToken ?? '',
          ),
        ),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 14, 8, 14),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.line),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Time / status / payment ──
            SizedBox(
              width: 82,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    time,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.dark,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isCancelled ? 'Cancelled' : _statusLabel(status),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isCancelled ? AppColors.red : AppColors.green,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _PaymentChip(method: payment, isCancelled: isCancelled),
                ],
              ),
            ),

            const SizedBox(width: 10),

            // ── Route + amounts ──
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _RouteRow(
                    dotColor: AppColors.green,
                    title: pickup.title,
                    subtitle: pickup.subtitle,
                    trailing: Text(
                      fare,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.dark,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),

                  // Connector + separator between the two stops.
                  const _RouteSeparator(),

                  // Pickups after the first, on a ride that collected from
                  // more than one place.
                  for (final later in laterPickups) ...[
                    _RouteRow(
                      dotColor: extraPickupColor,
                      title: later.title,
                      subtitle: later.subtitle,
                      trailing: const SizedBox.shrink(),
                    ),
                    const _RouteSeparator(),
                  ],

                  _RouteRow(
                    dotColor: AppColors.red,
                    title: drop.title,
                    subtitle: drop.subtitle,
                    trailing: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          distance,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          duration,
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
                ],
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

  static String _statusLabel(String status) {
    if (status.isEmpty) return '-';
    return status[0] + status.substring(1).toLowerCase();
  }

  static String _distanceLabel(Object? value) {
    final km = value is num && value > 0 ? value.toDouble() : 0.0;
    return '${km.toStringAsFixed(km % 1 == 0 ? 0 : 1)} km';
  }

  static String _durationLabel(Object? value) {
    final minutes = value is num ? value.round() : 0;
    if (minutes <= 0) return '-';
    return '$minutes min';
  }

  /// "Hitech City Phase 2, Madhapur, Hyderabad" ->
  /// title "Hitech City Phase 2", subtitle "Madhapur, Hyderabad".
  static ({String title, String subtitle}) _splitAddress(Object? value) {
    final raw = value?.toString().trim() ?? '';
    if (raw.isEmpty) return (title: '-', subtitle: '');

    final parts = raw
        .split(',')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return (title: raw, subtitle: '');
    if (parts.length == 1) return (title: parts.first, subtitle: '');

    // A leading door/plot number reads better joined to the street name.
    var titleParts = 1;
    if (parts.first.length <= 4) titleParts = 2;

    final title = parts.take(titleParts).join(', ');
    final subtitle = parts.skip(titleParts).take(2).join(', ');
    return (title: title, subtitle: subtitle);
  }
}

/// The connector and divider drawn between two stops of a ride card.
class _RouteSeparator extends StatelessWidget {
  const _RouteSeparator();

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 9,
          child: Center(
            child: Container(width: 1, height: 20, color: AppColors.line),
          ),
        ),
        const SizedBox(width: 9),
        const Expanded(child: Divider(height: 1, color: AppColors.line)),
      ],
    );
  }
}

class _RouteRow extends StatelessWidget {
  const _RouteRow({
    required this.dotColor,
    required this.title,
    required this.subtitle,
    required this.trailing,
  });

  final Color dotColor;
  final String title;
  final String subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: SizedBox(
            width: 9,
            child: Center(
              child: Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.dark,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        trailing,
      ],
    );
  }
}

class _PaymentChip extends StatelessWidget {
  const _PaymentChip({required this.method, required this.isCancelled});

  final String method;
  final bool isCancelled;

  @override
  Widget build(BuildContext context) {
    if (isCancelled) {
      return _chip(
        background: AppColors.red.withValues(alpha: .10),
        foreground: AppColors.red,
        label: '–',
        icon: null,
      );
    }

    final isUpi = method == 'UPI' || method == 'ONLINE';
    return _chip(
      background: isUpi
          ? const Color(0xFFEAF2FD)
          : AppColors.green.withValues(alpha: .12),
      foreground: isUpi ? AppColors.navy : AppColors.green,
      label: isUpi ? 'UPI' : 'Cash',
      icon: isUpi
          ? Icons.account_balance_wallet_rounded
          : Icons.payments_rounded,
    );
  }

  Widget _chip({
    required Color background,
    required Color foreground,
    required String label,
    required IconData? icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: foreground),
            const SizedBox(width: 5),
          ],
          // Flexible so a wide label or large text scale can never overflow
          // the fixed-width column this chip sits in.
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: foreground,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Empty state
// ─────────────────────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 60),
      children: [
        Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: const BoxDecoration(
              color: AppColors.grey,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.local_taxi_outlined,
              size: 32,
              color: AppColors.hint,
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'No rides yet',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.dark,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Your completed and cancelled rides will appear here.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.muted,
            fontSize: 13,
            fontWeight: FontWeight.w400,
          ),
        ),
      ],
    );
  }
}
