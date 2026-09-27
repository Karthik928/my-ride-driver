import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../core/api_exception.dart';
import '../models/subscription_models.dart';
import '../services/api_service.dart';
import '../widgets/ui.dart';

/// The driver's subscription: the plan they're on, the plans on sale, and the
/// ones they've had.
///
/// Subscribing only places the request: the admin activates the plan, so
/// nothing here promises it starts straight away. Payment (Cashfree) is not
/// integrated yet.
class SubscriptionsScreen extends StatefulWidget {
  /// Data to render instead of fetching. Used by tests.
  final SubscriptionOverview? preview;

  const SubscriptionsScreen({super.key, this.preview});

  @override
  State<SubscriptionsScreen> createState() => _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends State<SubscriptionsScreen> {
  final ApiService _apiService = ApiService();

  SubscriptionOverview? _data;
  bool _loading = true;
  String? _error;

  /// The plan being bought, so only its button spins.
  String? _subscribingId;
  bool _cancelling = false;

  bool get _busy => _subscribingId != null || _cancelling;

  @override
  void initState() {
    super.initState();
    final preview = widget.preview;
    if (preview != null) {
      _data = preview;
      _loading = false;
      return;
    }
    _load();
  }

  Future<void> _load() async {
    if (widget.preview != null) return;
    final token = ApiService.authToken;
    if (token == null || token.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Your session has expired. Please log in again.';
      });
      return;
    }

    setState(() {
      _loading = _data == null;
      _error = null;
    });

    try {
      final activeFuture = _apiService.getActiveSubscription(token);
      final packagesFuture = _apiService.getSubscriptionPackages(token);
      // History is extra: a failure there still shows the plan and the
      // plans on sale.
      final historyFuture = _apiService
          .getSubscriptionHistory(token)
          .catchError((Object e) {
            debugPrint('Subscription history unavailable: $e');
            return <DriverSubscription>[];
          });

      final active = await activeFuture;
      final packages = await packagesFuture;
      final history = await historyFuture;
      if (!mounted) return;
      setState(() {
        _data = SubscriptionOverview(
          active: active != null && active.isActive ? active : null,
          packages: packages,
          history: history,
        );
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      debugPrint('Subscriptions failed to load: $e');
      if (!mounted) return;
      setState(() {
        _error = 'Could not load your plans. Please try again.';
        _loading = false;
      });
    }
  }

  // ─── Actions ───────────────────────────────────────────────────────────────

  Future<void> _subscribe(SubscriptionPackage plan) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Subscribe to ${plan.name}?',
          style: const TextStyle(
            color: AppColors.dark,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          '${_rupees(plan.price)} for ${plan.durationLabel}. '
          'Your plan starts once it is activated.',
          style: const TextStyle(
            color: AppColors.muted,
            fontSize: 14,
            height: 1.45,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            style: TextButton.styleFrom(foregroundColor: AppColors.muted),
            child: const Text('Not now'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.green),
            child: const Text(
              'Subscribe',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final token = ApiService.authToken;
    if (token == null || token.isEmpty) {
      _showMessage('Your session has expired. Please log in again.');
      return;
    }

    setState(() => _subscribingId = plan.id);
    try {
      await _apiService.subscribe(token: token, packageId: plan.id);
      if (!mounted) return;
      _showMessage(
        'Subscribed to ${plan.name}. It starts once it is activated.',
      );
      await _load();
    } on ApiException catch (e) {
      // The server's own words — why it refused.
      _showMessage(e.message);
    } catch (e) {
      debugPrint('Subscribe failed: $e');
      _showMessage('Could not activate the plan. Please try again.');
    } finally {
      if (mounted) setState(() => _subscribingId = null);
    }
  }

  Future<void> _cancel(DriverSubscription plan) async {
    final reason = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _CancelPlanSheet(planName: plan.planName),
    );
    if (reason == null || !mounted) return;

    final token = ApiService.authToken;
    if (token == null || token.isEmpty) {
      _showMessage('Your session has expired. Please log in again.');
      return;
    }

    setState(() => _cancelling = true);
    try {
      await _apiService.cancelSubscription(token: token, reason: reason);
      if (!mounted) return;
      _showMessage('${plan.planName} has been cancelled.');
      await _load();
    } on ApiException catch (e) {
      _showMessage(e.message);
    } catch (e) {
      debugPrint('Cancel subscription failed: $e');
      _showMessage('Could not cancel the plan. Please try again.');
    } finally {
      if (mounted) setState(() => _cancelling = false);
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

  // ─── Layout ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: const DriverAppBar(title: 'Subscriptions', showBack: true),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: _load,
          child: _body(),
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }

    final data = _data;
    if (data == null) {
      return StateMessageView(
        icon: Icons.workspace_premium_rounded,
        title: 'Could not load your plans',
        message: _error ?? 'Please try again.',
        onRetry: _load,
      );
    }

    final active = data.active;
    final pastPlans = data.history
        .where((plan) => active == null || plan.id != active.id)
        .toList();

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
      children: [
        if (active != null) ...[
          _ActivePlanCard(
            plan: active,
            cancelling: _cancelling,
            onCancel: _busy ? null : () => _cancel(active),
          ),
          const SizedBox(height: 24),
        ],

        _SectionTitle(active == null ? 'Choose a plan' : 'All plans'),
        const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text(
            'A plan starts once it is activated.',
            style: TextStyle(color: AppColors.muted, fontSize: 13),
          ),
        ),

        if (data.packages.isEmpty)
          const _EmptyNote('No plans are available right now.')
        else
          for (var i = 0; i < data.packages.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            _PlanCard(
              plan: data.packages[i],
              isCurrent:
                  active != null &&
                  active.planCode.isNotEmpty &&
                  active.planCode == data.packages[i].code,
              subscribing: _subscribingId == data.packages[i].id,
              onSubscribe: _busy ? null : () => _subscribe(data.packages[i]),
            ),
          ],

        if (pastPlans.isNotEmpty) ...[
          const SizedBox(height: 24),
          const _SectionTitle('Plan history'),
          const SizedBox(height: 4),
          for (var i = 0; i < pastPlans.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _HistoryTile(plan: pastPlans[i]),
          ],
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Formatting
// ─────────────────────────────────────────────────────────────────────────────

/// `₹49`, `₹3,500`, `₹1,00,000`, `₹12.50` — Indian grouping, paise only when
/// there are some.
String _rupees(double amount) {
  final whole = amount.truncate().abs().toString();
  final paise = ((amount.abs() - amount.abs().truncate()) * 100).round();
  var grouped = whole;
  if (whole.length > 3) {
    final head = whole.substring(0, whole.length - 3);
    final groups = <String>[];
    for (var end = head.length; end > 0; end -= 2) {
      groups.insert(0, head.substring(end - 2 < 0 ? 0 : end - 2, end));
    }
    grouped = '${groups.join(',')},${whole.substring(whole.length - 3)}';
  }
  final sign = amount < 0 ? '−' : '';
  return paise == 0
      ? '$sign₹$grouped'
      : '$sign₹$grouped.${paise.toString().padLeft(2, '0')}';
}

const _months = [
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

/// "3 Oct" — with the year when it isn't this one.
String _day(DateTime date) {
  final year = date.year == DateTime.now().year ? '' : ' ${date.year}';
  return '${date.day} ${_months[date.month - 1]}$year';
}

/// "3 Oct, 3:30 PM".
String _dayTime(DateTime date) {
  final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
  final minute = date.minute.toString().padLeft(2, '0');
  final period = date.hour >= 12 ? 'PM' : 'AM';
  return '${_day(date)}, $hour:$minute $period';
}

/// "6 days left", "5 h left", "20 min left".
String _timeLeft(DateTime until) {
  final left = until.difference(DateTime.now());
  if (left.inDays >= 1) {
    return left.inDays == 1 ? '1 day left' : '${left.inDays} days left';
  }
  if (left.inHours >= 1) return '${left.inHours} h left';
  return '${left.inMinutes.clamp(0, 59)} min left';
}

// ─────────────────────────────────────────────────────────────────────────────
// Building blocks
// ─────────────────────────────────────────────────────────────────────────────

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        text,
        style: const TextStyle(
          color: AppColors.dark,
          fontSize: 17,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _EmptyNote extends StatelessWidget {
  const _EmptyNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Text(
        text,
        style: const TextStyle(color: AppColors.muted, fontSize: 13.5),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.icon, this.color});

  final String label;
  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? AppColors.ink;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: tint),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: tint,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill(this.plan);

  final DriverSubscription plan;

  @override
  Widget build(BuildContext context) {
    final color = plan.isPending
        ? AppColors.primaryDark
        : switch (plan.statusLabel) {
            'Active' => AppColors.green,
            'Completed' => AppColors.navyLight,
            'Cancelled' => AppColors.red,
            _ => AppColors.muted,
          };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        plan.statusLabel,
        style: TextStyle(
          color: color,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Current plan
// ─────────────────────────────────────────────────────────────────────────────

class _ActivePlanCard extends StatelessWidget {
  const _ActivePlanCard({
    required this.plan,
    required this.cancelling,
    required this.onCancel,
  });

  final DriverSubscription plan;
  final bool cancelling;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final expires = plan.expiresAt;
    final progress = plan.earningProgress;
    final muted = AppColors.white.withValues(alpha: .70);

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      decoration: BoxDecoration(
        color: AppColors.navy,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'YOUR PLAN',
                style: TextStyle(
                  color: muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .8,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.green.withValues(alpha: .20),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'Active',
                  style: TextStyle(
                    color: AppColors.green,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            plan.planName,
            style: const TextStyle(
              color: AppColors.white,
              fontSize: 19,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (plan.commissionLabel != null) ...[
            const SizedBox(height: 3),
            Text(
              plan.commissionLabel!,
              style: const TextStyle(
                color: AppColors.primary,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (expires != null) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Icon(Icons.event_available_rounded, size: 16, color: muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Valid till ${_dayTime(expires)}',
                    style: const TextStyle(
                      color: AppColors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Text(
                  _timeLeft(expires),
                  style: const TextStyle(
                    color: AppColors.primary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ],
          if (progress != null) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                color: AppColors.primary,
                backgroundColor: AppColors.white.withValues(alpha: .15),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${_rupees(plan.earnedSoFar)} of '
              '${_rupees(plan.guaranteedEarning)} guaranteed earning',
              style: TextStyle(color: muted, fontSize: 12),
            ),
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: onCancel,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.white,
                disabledForegroundColor: muted,
              ),
              icon: cancelling
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: muted,
                      ),
                    )
                  : const Icon(Icons.close_rounded, size: 18),
              label: Text(
                cancelling ? 'Cancelling…' : 'Cancel plan',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Plans on sale
// ─────────────────────────────────────────────────────────────────────────────

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.isCurrent,
    required this.subscribing,
    required this.onSubscribe,
  });

  final SubscriptionPackage plan;
  final bool isCurrent;
  final bool subscribing;
  final VoidCallback? onSubscribe;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isCurrent ? AppColors.green : AppColors.line,
          width: isCurrent ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      plan.name,
                      style: const TextStyle(
                        color: AppColors.dark,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (plan.description.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        plan.description,
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 13,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    _rupees(plan.price),
                    style: const TextStyle(
                      color: AppColors.dark,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    '/ ${plan.durationLabel}',
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (plan.commissionLabel != null)
                _Chip(
                  label: plan.commissionLabel!,
                  icon: Icons.percent_rounded,
                  color: AppColors.green,
                ),
              _Chip(label: plan.ridesLabel, icon: Icons.local_taxi_rounded),
              if (plan.guaranteedEarning > 0)
                _Chip(
                  label:
                      '${_rupees(plan.guaranteedEarning)} guaranteed earning',
                  icon: Icons.savings_rounded,
                ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: isCurrent
                ? OutlinedButton.icon(
                    onPressed: null,
                    style: OutlinedButton.styleFrom(
                      disabledForegroundColor: AppColors.green,
                      side: const BorderSide(color: AppColors.green),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.check_circle_rounded, size: 18),
                    label: const Text(
                      'Your current plan',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  )
                : ElevatedButton(
                    onPressed: onSubscribe,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: AppColors.onPrimary,
                      disabledBackgroundColor: AppColors.primary.withValues(
                        alpha: .45,
                      ),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: subscribing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.onPrimary,
                            ),
                          )
                        : Text(
                            'Subscribe for ${_rupees(plan.price)}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                            ),
                          ),
                  ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// History
// ─────────────────────────────────────────────────────────────────────────────

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.plan});

  final DriverSubscription plan;

  @override
  Widget build(BuildContext context) {
    final starts = plan.startsAt ?? plan.createdAt;
    final ends = plan.expiresAt;
    final dates = [
      if (starts != null) _day(starts),
      if (ends != null) _day(ends),
    ].join(' – ');
    final earned = plan.guaranteedEarning > 0
        ? '${_rupees(plan.earnedSoFar)} of '
              '${_rupees(plan.guaranteedEarning)} earned'
        : null;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  plan.planName,
                  style: const TextStyle(
                    color: AppColors.dark,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (dates.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    dates,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 12.5,
                    ),
                  ),
                ],
                if (earned != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    earned,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                _rupees(plan.price),
                style: const TextStyle(
                  color: AppColors.dark,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              _StatusPill(plan),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Cancel sheet
// ─────────────────────────────────────────────────────────────────────────────

/// Asks why the driver is cancelling. Pops with the reason to send, or null.
class _CancelPlanSheet extends StatefulWidget {
  const _CancelPlanSheet({required this.planName});

  final String planName;

  static const reasons = [
    'Not driving this week',
    'Plan is too expensive',
    'Not getting enough rides',
  ];

  /// Reveals a text field; what the driver types is sent instead.
  static const other = 'Other';

  @override
  State<_CancelPlanSheet> createState() => _CancelPlanSheetState();
}

class _CancelPlanSheetState extends State<_CancelPlanSheet> {
  final TextEditingController _otherController = TextEditingController();
  String? _selected;

  bool get _isOther => _selected == _CancelPlanSheet.other;

  String get _reason =>
      _isOther ? _otherController.text.trim() : (_selected ?? '');

  @override
  void dispose() {
    _otherController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // A Material, not a decorated box, so the reason tiles' ink shows on it.
    return Material(
      color: AppColors.white,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            MediaQuery.paddingOf(context).bottom + 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Cancel ${widget.planName}?',
                style: const TextStyle(
                  color: AppColors.dark,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                "The plan's benefits stop once it is cancelled. "
                'Tell us why you are cancelling.',
                style: TextStyle(color: AppColors.muted, fontSize: 13.5),
              ),
              const SizedBox(height: 14),
              for (final option in [
                ..._CancelPlanSheet.reasons,
                _CancelPlanSheet.other,
              ])
                RadioGroup<String>(
                  groupValue: _selected,
                  onChanged: (value) => setState(() => _selected = value),
                  child: RadioListTile<String>(
                    value: option,
                    contentPadding: EdgeInsets.zero,
                    activeColor: AppColors.red,
                    title: Text(
                      option,
                      style: const TextStyle(
                        color: AppColors.dark,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              if (_isOther)
                TextField(
                  controller: _otherController,
                  autofocus: true,
                  maxLength: 200,
                  minLines: 2,
                  maxLines: 3,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Tell us why',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        side: const BorderSide(color: AppColors.line),
                        foregroundColor: AppColors.muted,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Keep plan',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _reason.isEmpty
                          ? null
                          : () => Navigator.pop(context, _reason),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.red,
                        foregroundColor: AppColors.white,
                        disabledBackgroundColor: AppColors.red.withValues(
                          alpha: .35,
                        ),
                        disabledForegroundColor: AppColors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Cancel plan',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
