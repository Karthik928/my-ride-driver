import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../services/api_service.dart';
import '../widgets/ui.dart';

/// Earnings, split into a Daily and a Weekly tab.
///
/// Daily  → GET /api/drivers/earnings/daily
/// Weekly → GET /api/drivers/earnings/weekly
class DailyEarningsScreen extends StatefulWidget {
  final bool showAppBar;

  /// Seams for tests and the screen gallery — skips the network calls.
  final Map<String, dynamic>? previewDaily;
  final Map<String, dynamic>? previewWeekly;
  final double? previewRating;

  const DailyEarningsScreen({
    super.key,
    this.showAppBar = true,
    this.previewDaily,
    this.previewWeekly,
    this.previewRating,
  });

  @override
  State<DailyEarningsScreen> createState() => _DailyEarningsScreenState();
}

class _DailyEarningsScreenState extends State<DailyEarningsScreen> {
  final ApiService _apiService = ApiService();

  late Future<_EarningsData> _future;
  int _tabIndex = 0;

  bool get _isPreview =>
      widget.previewDaily != null || widget.previewWeekly != null;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_EarningsData> _load() async {
    if (_isPreview) {
      return _EarningsData(
        daily: widget.previewDaily,
        weekly: widget.previewWeekly,
        rating: widget.previewRating,
      );
    }

    final token = ApiService.authToken;
    if (token == null || token.isEmpty) {
      return const _EarningsData(error: 'Please log in again to see earnings.');
    }

    // One failing call should not blank the whole screen.
    final results = await Future.wait([
      _apiService.getDailyEarnings(token).catchError((Object e) {
        debugPrint('[Earnings] daily failed: $e');
        return null;
      }),
      _apiService.getWeeklyEarnings(token).catchError((Object e) {
        debugPrint('[Earnings] weekly failed: $e');
        return null;
      }),
      _apiService.getDriverProfile(token).catchError((Object e) {
        debugPrint('[Earnings] profile failed: $e');
        return null;
      }),
    ]);

    final daily = results[0];
    final weekly = results[1];

    return _EarningsData(
      daily: daily,
      weekly: weekly,
      rating: _toDouble(results[2]?['rating']),
      error: daily == null && weekly == null
          ? 'Could not load your earnings. Pull down to try again.'
          : null,
    );
  }

  Future<void> _refresh() async {
    final future = _load();
    setState(() {
      _future = future;
    });
    await future;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: widget.showAppBar
          ? const DriverAppBar(title: 'Earnings', showBack: true)
          : null,
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            _TabBar(
              tabIndex: _tabIndex,
              onTap: (i) => setState(() => _tabIndex = i),
            ),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.primary,
                onRefresh: _refresh,
                child: FutureBuilder<_EarningsData>(
                  future: _future,
                  builder: (context, snapshot) {
                    final isLoading =
                        snapshot.connectionState == ConnectionState.waiting;
                    final data = snapshot.data ?? const _EarningsData();

                    return ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
                      children: [
                        if (isLoading)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 10),
                            child: LinearProgressIndicator(
                              minHeight: 2,
                              color: AppColors.primary,
                              backgroundColor: AppColors.line,
                            ),
                          ),
                        if (!isLoading && data.error != null)
                          _ErrorBanner(message: data.error!),
                        if (_tabIndex == 0)
                          ..._dailyTab(data)
                        else
                          ..._weeklyTab(data),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Daily ─────────────────────────────────────────────────────────────────

  List<Widget> _dailyTab(_EarningsData data) {
    final summary = _map(data.daily?['summary']);
    final total = _toDouble(summary['totalEarnings']) ?? 0;
    final trips = _toInt(summary['totalTrips']);
    final cash = _toDouble(summary['cashEarnings']) ?? 0;
    final online = _toDouble(summary['onlineEarnings']) ?? 0;
    final distance = _toDouble(summary['totalDistance']) ?? 0;
    final duration = _toInt(summary['totalDuration']);
    final perRide = trips > 0 ? total / trips : 0.0;
    final other = total - cash - online;

    // The daily endpoint only covers today, so the history list below reuses
    // the weekly breakdown — the same day rows the design shows.
    final history = _dailyBreakdown(data.weekly).reversed.toList();

    return [
      _HeroCard(
        title: 'Total Earnings',
        amount: _money(total),
        pill: _dayLabel(data.daily?['date']),
        stats: [
          (value: '$trips', label: 'Total Rides'),
          (value: _durationLabel(duration), label: 'Online Time'),
          (value: _money(perRide), label: 'Per Ride (Avg.)'),
          (value: _ratingLabel(data.rating), label: 'Rating'),
        ],
      ),

      const SizedBox(height: 22),

      const _SectionTitle('Earnings Breakdown'),
      const SizedBox(height: 10),
      _BreakdownCard(
        rows: [
          (
            icon: Icons.payments_outlined,
            label: 'Cash Payments',
            amount: _money(cash),
          ),
          (
            icon: Icons.account_balance_outlined,
            label: 'Online Payments',
            amount: _money(online),
          ),
          if (other.abs() >= 0.01)
            (
              icon: Icons.stars_outlined,
              label: 'Other Earnings',
              amount: _money(other),
            ),
        ],
        total: _money(total),
      ),

      const SizedBox(height: 22),

      const _SectionTitle('Trip Summary'),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(
            child: _MiniCard(
              icon: Icons.local_taxi_rounded,
              value: '$trips',
              label: 'Trips Completed',
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _MiniCard(
              icon: Icons.route_rounded,
              value: _distanceLabel(distance),
              label: 'Distance Covered',
            ),
          ),
        ],
      ),

      const SizedBox(height: 22),

      Row(
        children: [
          const Expanded(child: _SectionTitle('Earnings History')),
          if (history.isNotEmpty)
            GestureDetector(
              onTap: () => setState(() => _tabIndex = 1),
              child: const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Text(
                  'View All',
                  style: TextStyle(
                    color: AppColors.green,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 10),
      if (history.isEmpty)
        const _EmptyCard(
          icon: Icons.receipt_long_rounded,
          title: 'No earnings history yet',
          message: 'Completed rides will show up here day by day.',
        )
      else
        _HistoryCard(days: history),
    ];
  }

  // ── Weekly ────────────────────────────────────────────────────────────────

  List<Widget> _weeklyTab(_EarningsData data) {
    final weekly = data.weekly;
    final summary = _map(weekly?['summary']);
    final comparison = _map(weekly?['comparison']);

    final total = _toDouble(summary['totalEarnings']) ?? 0;
    final trips = _toInt(summary['totalTrips']);
    final avgDaily = _toDouble(summary['avgDailyEarnings']) ?? 0;
    final perRide = trips > 0 ? total / trips : 0.0;
    final changePercent = _toDouble(comparison['earningsChangePercent']) ?? 0;
    final previous = _toDouble(comparison['previousWeekEarnings']) ?? 0;

    final days = _dailyBreakdown(weekly);

    return [
      _HeroCard(
        title: "This Week's Earnings",
        amount: _money(total),
        pill: _weekLabel(weekly?['weekStart'], weekly?['weekEnd']),
        pillIsPlain: true,
        change: (previous > 0 || changePercent != 0) ? changePercent : null,
        stats: [
          (value: '$trips', label: 'Total Rides'),
          (value: _money(avgDaily), label: 'Avg / Day'),
          (value: _money(perRide), label: 'Per Ride (Avg.)'),
          (value: _ratingLabel(data.rating), label: 'Rating'),
        ],
      ),

      const SizedBox(height: 22),

      const _SectionTitle('Earnings Breakdown'),
      const SizedBox(height: 12),
      _WeeklyChart(days: days),

      const SizedBox(height: 22),

      const _SectionTitle('Daily Earnings'),
      const SizedBox(height: 10),
      if (days.isEmpty)
        const _EmptyCard(
          icon: Icons.calendar_today_rounded,
          title: 'No week data yet',
          message: 'Your day-by-day earnings will appear here.',
        )
      else
        _HistoryCard(days: days, showDayName: true),
    ];
  }

  // ── Parsing ───────────────────────────────────────────────────────────────

  static List<_DayEarning> _dailyBreakdown(Map<String, dynamic>? weekly) {
    final raw = weekly?['dailyBreakdown'];
    if (raw is! List) return const [];

    return raw.whereType<Map>().map((entry) {
      return _DayEarning(
        day: entry['day']?.toString() ?? '',
        date: DateTime.tryParse(entry['date']?.toString() ?? ''),
        earnings: _toDouble(entry['earnings']) ?? 0,
        trips: _toInt(entry['trips']),
      );
    }).toList();
  }

  static Map<String, dynamic> _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : const {};

  static double? _toDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  static int _toInt(Object? value) {
    if (value is num) return value.round();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }

  // ── Formatting ────────────────────────────────────────────────────────────

  static String _dayLabel(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    if (date == null) return 'Today';

    final now = DateTime.now();
    final isToday =
        date.year == now.year && date.month == now.month && date.day == now.day;
    return isToday ? 'Today' : formatDate(date);
  }

  static String _weekLabel(Object? start, Object? end) {
    final from = DateTime.tryParse(start?.toString() ?? '');
    final to = DateTime.tryParse(end?.toString() ?? '');
    if (from == null || to == null) return 'This week';

    return '${from.day} ${monthNames[from.month - 1]} - '
        '${to.day} ${monthNames[to.month - 1]}, ${to.year}';
  }

  static String _ratingLabel(double? rating) {
    if (rating == null || rating <= 0) return '-';
    return rating.toStringAsFixed(1);
  }

  static String _distanceLabel(double km) {
    if (km <= 0) return '0 km';
    return '${km.toStringAsFixed(km % 1 == 0 ? 0 : 1)} km';
  }

  /// 510 → "8h 30m", 45 → "45m".
  static String _durationLabel(int minutes) {
    if (minutes <= 0) return '0m';
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    if (hours == 0) return '${rest}m';
    return '${hours}h ${rest}m';
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared formatting
// ─────────────────────────────────────────────────────────────────────────────

const monthNames = [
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

String formatDate(DateTime date) =>
    '${date.day} ${monthNames[date.month - 1]} ${date.year}';

/// ₹12,650.00 — two decimals with thousands grouping.
String _money(num value) {
  final negative = value < 0;
  final parts = value.abs().toStringAsFixed(2).split('.');
  final whole = parts.first;

  final chunks = <String>[];
  var start = whole.length;
  while (start > 3) {
    chunks.insert(0, whole.substring(start - 3, start));
    start -= 3;
  }
  chunks.insert(0, whole.substring(0, start));

  return '${negative ? '-' : ''}₹${chunks.join(',')}.${parts.last}';
}

// ─────────────────────────────────────────────────────────────────────────────
// Models
// ─────────────────────────────────────────────────────────────────────────────

class _EarningsData {
  final Map<String, dynamic>? daily;
  final Map<String, dynamic>? weekly;
  final double? rating;
  final String? error;

  const _EarningsData({this.daily, this.weekly, this.rating, this.error});
}

class _DayEarning {
  final String day;
  final DateTime? date;
  final double earnings;
  final int trips;

  const _DayEarning({
    required this.day,
    required this.date,
    required this.earnings,
    required this.trips,
  });
}

// ─────────────────────────────────────────────────────────────────────────────
// Tabs
// ─────────────────────────────────────────────────────────────────────────────

class _TabBar extends StatelessWidget {
  const _TabBar({required this.tabIndex, required this.onTap});

  final int tabIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.line)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < 2; i++)
            Expanded(
              child: InkWell(
                onTap: () => onTap(i),
                child: _Tab(
                  label: i == 0 ? 'Daily' : 'Weekly',
                  selected: i == tabIndex,
                ),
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
          padding: const EdgeInsets.symmetric(vertical: 13),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: selected ? AppColors.navy : AppColors.muted,
              fontSize: 15,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
        Container(
          height: 2.5,
          color: selected ? AppColors.navy : Colors.transparent,
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Hero card
// ─────────────────────────────────────────────────────────────────────────────

typedef _HeroStat = ({String value, String label});

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.title,
    required this.amount,
    required this.pill,
    required this.stats,
    this.pillIsPlain = false,
    this.change,
  });

  final String title;
  final String amount;
  final String pill;
  final List<_HeroStat> stats;

  /// Weekly shows the date range as plain text; daily shows it in a chip.
  final bool pillIsPlain;

  /// Percent change against the previous week, when the API reports one.
  final double? change;

  static const _iconSize = 38.0;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.navy,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            child: Column(
              children: [
                // Title row: the icon lives here now instead of floating
                // over the text, and a matching-width spacer on the left
                // keeps the title visually centered without ever letting
                // it run under the icon.
                Row(
                  children: [
                    const SizedBox(width: _iconSize),
                    Expanded(
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.white.withValues(alpha: .80),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Container(
                      width: _iconSize,
                      height: _iconSize,
                      decoration: BoxDecoration(
                        color: AppColors.white.withValues(alpha: .12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.account_balance_wallet_rounded,
                        color: AppColors.primary,
                        size: 19,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    amount,
                    maxLines: 1,
                    style: const TextStyle(
                      color: AppColors.white,
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                      height: 1.15,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                if (pillIsPlain)
                  Text(
                    pill,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.white.withValues(alpha: .78),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.white,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      pill,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.navy,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                if (change != null) ...[
                  const SizedBox(height: 10),
                  _ChangeChip(percent: change!),
                ],
              ],
            ),
          ),

          Divider(
            height: 1,
            thickness: 1,
            color: AppColors.white.withValues(alpha: .14),
          ),

          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < stats.length; i++) ...[
                    if (i > 0)
                      VerticalDivider(
                        width: 1,
                        thickness: 1,
                        color: AppColors.white.withValues(alpha: .14),
                      ),
                    Expanded(
                      child: _HeroStatCell(
                        value: stats[i].value,
                        label: stats[i].label,
                      ),
                    ),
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

class _HeroStatCell extends StatelessWidget {
  const _HeroStatCell({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              style: const TextStyle(
                color: AppColors.white,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: AppColors.white.withValues(alpha: .70),
              fontSize: 10.5,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChangeChip extends StatelessWidget {
  const _ChangeChip({required this.percent});

  final double percent;

  @override
  Widget build(BuildContext context) {
    final isUp = percent >= 0;
    final color = isUp ? AppColors.green : AppColors.red;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .18),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isUp ? Icons.trending_up_rounded : Icons.trending_down_rounded,
            size: 14,
            color: color,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              '${percent.abs().toStringAsFixed(1)}% vs last week',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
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
// Section pieces
// ─────────────────────────────────────────────────────────────────────────────

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: AppColors.dark,
        fontSize: 16,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

typedef _BreakdownRow = ({IconData icon, String label, String amount});

class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({required this.rows, required this.total});

  final List<_BreakdownRow> rows;
  final String total;

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        children: [
          for (final row in rows)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: AppColors.line)),
              ),
              child: Row(
                children: [
                  Icon(row.icon, size: 18, color: AppColors.muted),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      row.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.dark,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    row.amount,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.dark,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            color: AppColors.green.withValues(alpha: .08),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Total Earnings',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.green,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  total,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.green,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniCard extends StatelessWidget {
  const _MiniCard({
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppColors.green.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: AppColors.green, size: 19),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    maxLines: 1,
                    style: const TextStyle(
                      color: AppColors.dark,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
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
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Weekly bar chart
// ─────────────────────────────────────────────────────────────────────────────

class _WeeklyChart extends StatelessWidget {
  const _WeeklyChart({required this.days});

  final List<_DayEarning> days;

  static const _chartHeight = 150.0;

  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) {
      return const _EmptyCard(
        icon: Icons.bar_chart_rounded,
        title: 'No week data yet',
        message: 'Your daily earnings chart will appear here.',
      );
    }

    final peak = days.fold<double>(
      0,
      (max, d) => d.earnings > max ? d.earnings : max,
    );
    final axisMax = _niceMax(peak);
    final isEmptyWeek = peak <= 0;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 16, 14, 10),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        children: [
          SizedBox(
            height: _chartHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Y axis. Labels are wrapped in FittedBox so a wider value
                // like "12.5k" scales down to fit instead of clipping into
                // the bars/grid sitting right next to it.
                SizedBox(
                  width: 32,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (var tick = 4; tick >= 0; tick--)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            _axisLabel(axisMax * tick / 4),
                            maxLines: 1,
                            style: const TextStyle(
                              color: AppColors.hint,
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                              height: 1,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Stack(
                    children: [
                      // Grid lines
                      Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          for (var tick = 0; tick < 5; tick++)
                            Container(height: 1, color: AppColors.line),
                        ],
                      ),
                      if (isEmptyWeek)
                        const Center(
                          child: Text(
                            'No earnings this week yet',
                            style: TextStyle(
                              color: AppColors.hint,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        )
                      else
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (final day in days)
                              Expanded(
                                child: _Bar(
                                  fraction: axisMax <= 0
                                      ? 0
                                      : day.earnings / axisMax,
                                  maxHeight: _chartHeight,
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 8),

          // X axis labels, aligned with the bars above.
          Row(
            children: [
              const SizedBox(width: 40),
              for (final day in days)
                Expanded(
                  child: Text(
                    day.day,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Rounds the axis up to a readable ceiling (1250 → 2000, 3400 → 4000).
  static double _niceMax(double peak) {
    if (peak <= 0) return 4000;

    var step = 1.0;
    while (peak / step > 4) {
      step *= 10;
    }
    // Half steps keep short weeks from looking flat.
    for (final candidate in [step, step * 2, step * 4, step * 5, step * 10]) {
      if (peak <= candidate * 4) return candidate * 4;
    }
    return peak;
  }

  static String _axisLabel(double value) {
    if (value <= 0) return '0';
    if (value >= 1000) {
      final thousands = value / 1000;
      return '${thousands.toStringAsFixed(thousands % 1 == 0 ? 0 : 1)}k';
    }
    return value.toStringAsFixed(0);
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.fraction, required this.maxHeight});

  final double fraction;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final safe = fraction.isFinite ? fraction.clamp(0.0, 1.0) : 0.0;

    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Container(
          width: 20,
          height: safe == 0 ? 0 : (safe * maxHeight).clamp(3.0, maxHeight),
          decoration: const BoxDecoration(
            color: AppColors.green,
            borderRadius: BorderRadius.vertical(top: Radius.circular(3)),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Day rows
// ─────────────────────────────────────────────────────────────────────────────

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.days, this.showDayName = false});

  final List<_DayEarning> days;

  /// Weekly lists "3 May 2026 (Mon)"; the daily history omits the day name.
  final bool showDayName;

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        children: [
          for (var i = 0; i < days.length; i++)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                border: i == days.length - 1
                    ? null
                    : const Border(bottom: BorderSide(color: AppColors.line)),
              ),
              child: Row(
                children: [
                  // The label is the only flexible element in this row now.
                  // Trips/amount below keep their natural (short) width
                  // instead of being force-split into equal thirds, which
                  // used to truncate the date unnecessarily and cramp the
                  // amount even when there was plenty of room.
                  Expanded(
                    child: Text(
                      _label(days[i]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.dark,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (!showDayName)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Text(
                        '${days[i].trips} '
                        '${days[i].trips == 1 ? 'Ride' : 'Rides'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                  Text(
                    _money(days[i].earnings),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.dark,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _label(_DayEarning day) {
    final date = day.date;
    final formatted = date == null ? day.day : formatDate(date);
    if (!showDayName || day.day.isEmpty) return formatted;
    return '$formatted (${day.day})';
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// States
// ─────────────────────────────────────────────────────────────────────────────

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: const BoxDecoration(
              color: AppColors.grey,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 26, color: AppColors.hint),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.dark,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 13,
              fontWeight: FontWeight.w400,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.red.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.red.withValues(alpha: .20)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: AppColors.red,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: AppColors.dark,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
