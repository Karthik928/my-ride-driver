import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../models/ride_stops.dart';
import '../services/api_service.dart';
import '../widgets/ride_stop_widgets.dart';
import '../widgets/ui.dart';

/// Read-only summary of one ride from the driver's history.
///
/// Deliberately short: the fare, how far and long the trip was, how it was
/// paid, what the driver earned and the route — with how the fare became the
/// earnings folded away until asked for. Zero amounts are never listed.
class RideHistoryDetailsScreen extends StatefulWidget {
  final String rideId;
  final String token;

  /// Ride map to render instead of fetching. Used by tests and the gallery.
  final Map<String, dynamic>? previewRide;

  const RideHistoryDetailsScreen({
    super.key,
    required this.rideId,
    required this.token,
    this.previewRide,
  });

  @override
  State<RideHistoryDetailsScreen> createState() =>
      _RideHistoryDetailsScreenState();
}

class _RideHistoryDetailsScreenState extends State<RideHistoryDetailsScreen> {
  final ApiService _apiService = ApiService();

  Map<String, dynamic>? _ride;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.previewRide != null) {
      _ride = widget.previewRide;
      _isLoading = false;
      return;
    }
    _fetchRideDetails();
  }

  Future<void> _fetchRideDetails() async {
    if (widget.previewRide != null) return;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final result = await _apiService.getRideDetails(
        widget.token,
        widget.rideId,
      );
      if (!mounted) return;
      setState(() {
        _ride = result.isNotEmpty ? result.first : null;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _readableError(error);
        _isLoading = false;
      });
    }
  }

  static String _readableError(Object error) {
    final text = error.toString();
    // Strip the "Exception: " / "ApiException: " prefix Dart adds.
    final colon = text.indexOf(': ');
    if (colon > 0 && colon < 24) return text.substring(colon + 2);
    return text;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: const DriverAppBar(title: 'Ride Details', showBack: true),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: _fetchRideDetails,
          child: _body(),
        ),
      ),
    );
  }

  Widget _body() {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }

    if (_error != null) {
      return StateMessageView(
        icon: Icons.wifi_off_rounded,
        title: 'Could not load this ride',
        message: _error!,
        onRetry: _fetchRideDetails,
      );
    }

    if (_ride == null) {
      return const StateMessageView(
        icon: Icons.receipt_long_rounded,
        title: 'Ride not found',
        message: 'This ride is no longer available.',
      );
    }

    return _RideDetailsBody(ride: _ride!);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Body
// ─────────────────────────────────────────────────────────────────────────────

class _RideDetailsBody extends StatelessWidget {
  const _RideDetailsBody({required this.ride});

  final Map<String, dynamic> ride;

  @override
  Widget build(BuildContext context) {
    final status = ride['status']?.toString().toUpperCase() ?? '';
    final isCancelled = status == 'CANCELLED';
    final money = _RideMoney(ride);

    final pickup = _point(ride['pickup'], ride['pickupAddress']);
    final drop = _point(ride['drop'], ride['dropAddress']);
    final stops = RideStops.fromRide(ride);
    final laterPickups = stops.hasMultiplePickups
        ? [
            for (final stop in stops.pickups.skip(1))
              stop.address.isNotEmpty
                  ? _splitAddress(stop.address)
                  : (title: 'Location', subtitle: stop.displayAddress),
          ]
        : const <({String title, String subtitle})>[];
    final when = _rideDate(ride);

    final earned = isCancelled
        ? null
        : money.value(['driverEarnings', 'driverPayout']);

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
      children: [
        _FareCard(
          fare: _money(money.totalFare ?? 0),
          statusLabel: _statusLabel(status),
          statusColor: _statusColor(status),
          when: _dateTimeLabel(when),
          rideId: ride['customRideId']?.toString() ?? '',
        ),

        const SizedBox(height: 14),

        _StatsCard(
          distance: _distanceLabel(ride['distance']),
          // How long the trip really took; the estimate is not shown.
          duration: _durationLabel(
            money.value(['actualDuration', 'tripDuration', 'duration']),
          ),
          payment: _paymentLabel(ride['paymentMethod'], isCancelled),
        ),

        if (isCancelled) ...[
          const SizedBox(height: 14),
          _CancelledCard(
            cancelledBy: ride['cancelledBy']?.toString() ?? '',
            reason: ride['cancellationReason']?.toString() ?? '',
          ),
        ],

        if (earned != null) ...[
          const SizedBox(height: 14),
          _EarningsCard(
            earned: earned,
            lines: _earningLines(money),
            walletDeduction: money.value([
              'outstandingAmount',
              'driverOutstandingAmount',
            ]),
          ),
        ],

        const SizedBox(height: 14),

        _RouteCard(pickup: pickup, laterPickups: laterPickups, drop: drop),
      ],
    );
  }

  /// How the fare became the driver's earnings: the fare, less commission,
  /// plus any tip. Zero amounts are left out.
  static List<_FareLine> _earningLines(_RideMoney money) {
    final percent = money.value(['commissionPercent']);
    return [
      ?money.line('Ride fare', _RideMoney.fareKeys),
      ?money.line(
        percent == null ? 'Commission' : 'Commission (${_plain(percent)}%)',
        ['commissionAmount', 'commission'],
        isDeduction: true,
      ),
      ?money.line('Tip', ['tipAmount']),
    ];
  }

  // ── Field readers ─────────────────────────────────────────────────────────

  static DateTime? _rideDate(Map<String, dynamic> ride) {
    final raw =
        ride['completedAt'] ??
        ride['endedAt'] ??
        ride['startedAt'] ??
        ride['createdAt'];
    return DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
  }

  /// Resolves one end of the route. The detail endpoint nests the address
  /// under `pickup`/`drop`; the list endpoint sends a flat string instead.
  static ({String title, String subtitle}) _point(
    Object? nested,
    Object? flat,
  ) {
    if (nested is Map) {
      final address = nested['address']?.toString().trim() ?? '';
      if (address.isNotEmpty) return _splitAddress(address);

      // No address on record — fall back to the raw coordinates, which must
      // not go through _splitAddress or the pair would break across two lines.
      final coords = nested['coordinates'];
      if (coords is List && coords.length >= 2) {
        final lat = coords[1];
        final lng = coords[0];
        if (lat is num && lng is num) {
          return (
            title: 'Location',
            subtitle: '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}',
          );
        }
      }
    }
    return _splitAddress(flat);
  }

  // ── Formatters (mirrors My Rides so both screens read alike) ──────────────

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

  static String _dateTimeLabel(DateTime? date) {
    if (date == null) return '-';
    final hour = date.hour > 12
        ? date.hour - 12
        : (date.hour == 0 ? 12 : date.hour);
    final minute = date.minute.toString().padLeft(2, '0');
    final period = date.hour >= 12 ? 'PM' : 'AM';
    return '${date.day} ${_months[date.month - 1]} ${date.year}  •  '
        '${hour.toString().padLeft(2, '0')}:$minute $period';
  }

  static String _statusLabel(String status) {
    return _enumLabel(status) ?? 'Ride';
  }

  static Color _statusColor(String status) {
    switch (status) {
      case 'CANCELLED':
        return AppColors.red;
      case 'COMPLETED':
        return AppColors.green;
      default:
        // Still in progress — gold, so it doesn't read as finished.
        return AppColors.primary;
    }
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

  static String _paymentLabel(Object? method, bool isCancelled) {
    if (isCancelled) return '-';
    return _enumLabel(method) ?? '-';
  }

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
    final titleParts = parts.first.length <= 4 ? 2 : 1;
    return (
      title: parts.take(titleParts).join(', '),
      subtitle: parts.skip(titleParts).join(', '),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared formatting
// ─────────────────────────────────────────────────────────────────────────────

/// Words that stay upper-case when a backend enum is turned into a label.
const _acronyms = {'UPI', 'COD'};

/// `ONGOING` → `Ongoing`, `UPI` → `UPI`, `NET_BANKING` → `Net Banking`.
String? _enumLabel(Object? value) {
  final raw = value?.toString().trim() ?? '';
  if (raw.isEmpty || raw.toLowerCase() == 'null') return null;
  return raw
      .split(RegExp(r'[_\-\s]+'))
      .where((word) => word.isNotEmpty)
      .map((word) {
        final upper = word.toUpperCase();
        if (_acronyms.contains(upper)) return upper;
        return upper[0] + upper.substring(1).toLowerCase();
      })
      .join(' ');
}

/// `₹1,23,456.50` — Indian digit grouping, with a leading minus for negatives.
String _money(double value) {
  final parts = value.abs().toStringAsFixed(2).split('.');
  var whole = parts.first;
  if (whole.length > 3) {
    final head = whole.substring(0, whole.length - 3);
    final tail = whole.substring(whole.length - 3);
    final groups = <String>[];
    for (var end = head.length; end > 0; end -= 2) {
      groups.insert(0, head.substring(end - 2 < 0 ? 0 : end - 2, end));
    }
    whole = '${groups.join(',')},$tail';
  }
  return '${value < 0 ? '−' : ''}₹$whole.${parts.last}';
}

/// A percentage without trailing zeros: 15 → `15`, 12.50 → `12.5`.
String _plain(double value) {
  if (value % 1 == 0) return value.toStringAsFixed(0);
  return value
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

// ─────────────────────────────────────────────────────────────────────────────
// Money model
// ─────────────────────────────────────────────────────────────────────────────

/// Reads the numbers of a ride.
///
/// The backend mirrors most money fields — once in the ride's `fare` object,
/// once at its top level, and sometimes under two names (`commission` and
/// `commissionAmount`). The `fare` object wins; the top level fills the gaps.
class _RideMoney {
  _RideMoney(Map<String, dynamic> ride)
    : _sources = [
        if (ride['fare'] case final Map fare) Map<String, dynamic>.from(fare),
        ride,
      ];

  /// Where the ride's total is found, in order of preference. The list
  /// endpoint sends a plain number as `fare`; on the detail endpoint `fare` is
  /// the object above, which [value] skips as not a number.
  static const fareKeys = ['finalFare', 'totalFare', 'fare', 'estimatedFare'];

  final List<Map<String, dynamic>> _sources;

  /// The first non-zero number among [keys]; null when all are missing or 0.
  double? value(List<String> keys) {
    for (final key in keys) {
      for (final source in _sources) {
        final raw = source[key];
        final number = raw is num
            ? raw.toDouble()
            : double.tryParse(raw?.toString() ?? '');
        // Anything under half a paisa is treated as nothing.
        if (number != null && number.abs() >= 0.005) return number;
      }
    }
    return null;
  }

  /// A breakdown line for [keys], or null when the amount is zero — so
  /// callers can drop it straight into a list with `?`.
  _FareLine? line(String label, List<String> keys, {bool isDeduction = false}) {
    final amount = value(keys);
    if (amount == null) return null;
    return _FareLine(label, isDeduction ? -amount.abs() : amount);
  }

  double? get totalFare => value(fareKeys);
}

class _FareLine {
  const _FareLine(this.label, this.amount);

  final String label;

  /// Negative for money taken off, such as a discount.
  final double amount;
}

// ─────────────────────────────────────────────────────────────────────────────
// Building blocks
// ─────────────────────────────────────────────────────────────────────────────

BoxDecoration get _cardDecoration => BoxDecoration(
  color: AppColors.white,
  borderRadius: BorderRadius.circular(12),
  border: Border.all(color: AppColors.line),
);

class _CardTitle extends StatelessWidget {
  const _CardTitle({required this.icon, required this.title, this.subtitle});

  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: AppColors.primaryLight,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: AppColors.primaryDark),
        ),
        const SizedBox(width: 12),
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
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 1),
                Text(
                  subtitle!,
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
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Fare hero
// ─────────────────────────────────────────────────────────────────────────────

class _FareCard extends StatelessWidget {
  const _FareCard({
    required this.fare,
    required this.statusLabel,
    required this.statusColor,
    required this.when,
    required this.rideId,
  });

  final String fare;
  final String statusLabel;
  final Color statusColor;
  final String when;
  final String rideId;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 22),
      decoration: BoxDecoration(
        color: AppColors.navy,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: .18),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      statusLabel,
                      style: TextStyle(
                        color: statusColor,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (rideId.isNotEmpty)
                Expanded(
                  child: Text(
                    rideId,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.white.withValues(alpha: .55),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
            ],
          ),

          const SizedBox(height: 16),

          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              fare,
              maxLines: 1,
              style: const TextStyle(
                color: AppColors.white,
                fontSize: 38,
                fontWeight: FontWeight.w700,
                height: 1.1,
              ),
            ),
          ),

          const SizedBox(height: 4),

          Text(
            'Total fare',
            style: TextStyle(
              color: AppColors.white.withValues(alpha: .70),
              fontSize: 13,
              fontWeight: FontWeight.w400,
            ),
          ),

          const SizedBox(height: 14),

          Text(
            when,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: AppColors.white.withValues(alpha: .70),
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Distance / duration / payment
// ─────────────────────────────────────────────────────────────────────────────

class _StatsCard extends StatelessWidget {
  const _StatsCard({
    required this.distance,
    required this.duration,
    required this.payment,
  });

  final String distance;
  final String duration;
  final String payment;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
      decoration: _cardDecoration,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _Stat(
                icon: Icons.route_rounded,
                value: distance,
                label: 'Distance',
              ),
            ),
            const VerticalDivider(
              width: 1,
              thickness: 1,
              color: AppColors.line,
            ),
            Expanded(
              child: _Stat(
                icon: Icons.schedule_rounded,
                value: duration,
                label: 'Duration',
              ),
            ),
            const VerticalDivider(
              width: 1,
              thickness: 1,
              color: AppColors.line,
            ),
            Expanded(
              child: _Stat(
                icon: Icons.account_balance_wallet_rounded,
                value: payment,
                label: 'Payment',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.icon, required this.value, required this.label});

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: AppColors.green),
          const SizedBox(height: 8),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.dark,
              fontSize: 15,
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
}

// ─────────────────────────────────────────────────────────────────────────────
// Earnings (collapsible breakdown)
// ─────────────────────────────────────────────────────────────────────────────

/// What the driver earned, folded open to show how the fare got there.
class _EarningsCard extends StatefulWidget {
  const _EarningsCard({
    required this.earned,
    required this.lines,
    required this.walletDeduction,
  });

  final double earned;

  /// The fare, the commission taken off it, any tip.
  final List<_FareLine> lines;

  /// Commission still to come out of the driver's wallet — on a cash ride the
  /// driver holds the whole fare, so the platform's share is settled later.
  final double? walletDeduction;

  @override
  State<_EarningsCard> createState() => _EarningsCardState();
}

class _EarningsCardState extends State<_EarningsCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final walletDeduction = widget.walletDeduction;
    final canExpand = widget.lines.isNotEmpty || walletDeduction != null;

    return Material(
      color: AppColors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: canExpand
                ? () => setState(() => _expanded = !_expanded)
                : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Row(
                children: [
                  Expanded(
                    child: _CardTitle(
                      icon: Icons.savings_rounded,
                      title: 'Your earnings',
                      subtitle: !canExpand
                          ? null
                          : (_expanded
                                ? 'Tap to hide'
                                : 'Tap to view breakdown'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    _money(widget.earned),
                    style: const TextStyle(
                      color: AppColors.green,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (canExpand) ...[
                    const SizedBox(width: 4),
                    AnimatedRotation(
                      turns: _expanded ? .5 : 0,
                      duration: const Duration(milliseconds: 220),
                      child: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !_expanded
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Divider(
                          height: 1,
                          thickness: 1,
                          color: AppColors.line,
                        ),
                        const SizedBox(height: 8),
                        for (final line in widget.lines) _MoneyRow(line: line),
                        if (walletDeduction != null) ...[
                          const SizedBox(height: 8),
                          _WalletNote(amount: walletDeduction),
                        ],
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// One line of the breakdown. Money taken off carries a minus sign.
class _MoneyRow extends StatelessWidget {
  const _MoneyRow({required this.line});

  final _FareLine line;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              line.label,
              style: const TextStyle(
                color: AppColors.ink,
                fontSize: 13.5,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            _money(line.amount),
            style: const TextStyle(
              color: AppColors.dark,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _WalletNote extends StatelessWidget {
  const _WalletNote({required this.amount});

  final double amount;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.primaryLight,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.account_balance_wallet_outlined,
            size: 16,
            color: AppColors.primaryDark,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${_money(amount.abs())} commission will be deducted from '
              'your wallet',
              style: const TextStyle(
                color: AppColors.dark,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Route
// ─────────────────────────────────────────────────────────────────────────────

class _RouteCard extends StatelessWidget {
  const _RouteCard({
    required this.pickup,
    required this.laterPickups,
    required this.drop,
  });

  final ({String title, String subtitle}) pickup;

  /// Pickups after the first, for a ride that collected from more than one
  /// place. Empty for every other ride.
  final List<({String title, String subtitle})> laterPickups;
  final ({String title, String subtitle}) drop;

  static const Widget _connector = Padding(
    padding: EdgeInsets.only(left: 4),
    child: SizedBox(
      width: 2,
      height: 18,
      child: DecoratedBox(decoration: BoxDecoration(color: AppColors.line)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDecoration,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Point(
            color: AppColors.green,
            label: laterPickups.isEmpty ? 'Pickup' : 'Pickup 1',
            title: pickup.title,
            subtitle: pickup.subtitle,
          ),
          // Connector between the two dots.
          _connector,
          for (var i = 0; i < laterPickups.length; i++) ...[
            _Point(
              color: extraPickupColor,
              label: 'Pickup ${i + 2}',
              title: laterPickups[i].title,
              subtitle: laterPickups[i].subtitle,
            ),
            _connector,
          ],
          _Point(
            color: AppColors.red,
            label: 'Drop',
            title: drop.title,
            subtitle: drop.subtitle,
          ),
        ],
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point({
    required this.color,
    required this.label,
    required this.title,
    required this.subtitle,
  });

  final Color color;
  final String label;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.muted,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.dark,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                    height: 1.3,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Cancellation
// ─────────────────────────────────────────────────────────────────────────────

class _CancelledCard extends StatelessWidget {
  const _CancelledCard({required this.cancelledBy, required this.reason});

  final String cancelledBy;
  final String reason;

  @override
  Widget build(BuildContext context) {
    final by = cancelledBy.trim();
    final byLabel = by.isEmpty
        ? 'This ride was cancelled'
        : 'Cancelled by ${by[0].toUpperCase()}${by.substring(1).toLowerCase()}';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.red.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.red.withValues(alpha: .20)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.info_outline_rounded,
            color: AppColors.red,
            size: 19,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  byLabel,
                  style: const TextStyle(
                    color: AppColors.dark,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (reason.trim().isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    reason.trim(),
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w400,
                      height: 1.3,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
