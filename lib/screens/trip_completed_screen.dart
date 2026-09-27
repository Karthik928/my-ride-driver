import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../constants/app_colors.dart';
import '../core/api_exception.dart';
import '../utils/app_formatters.dart';
import '../widgets/ui.dart';
import '../services/api_service.dart';
import 'bottom_nav_screen.dart';

/// The payment step after a trip ends.
///
/// Everything shown comes from GET /api/drivers/ride-summary/{id}; [ride] is
/// only read for the ride's id.
class TripCompletedScreen extends StatefulWidget {
  final Map<String, dynamic>? ride;
  final String? token;

  /// Summary to render instead of fetching. Used by tests and the gallery.
  final Map<String, dynamic>? previewSummary;

  const TripCompletedScreen({
    super.key,
    this.ride,
    this.token,
    this.previewSummary,
  });

  @override
  State<TripCompletedScreen> createState() => _TripCompletedScreenState();
}

class _TripCompletedScreenState extends State<TripCompletedScreen> {
  Map<String, dynamic>? _summary;
  bool _loadingSummary = true;
  String? _summaryError;

  bool _loadingQr = false;
  Map<String, dynamic>? _qrData;
  String? _qrError;
  bool _confirming = false;
  bool _confirmed = false;

  @override
  void initState() {
    super.initState();
    if (widget.previewSummary != null) {
      _summary = widget.previewSummary;
      _loadingSummary = false;
      if (_isOnline) _loadQr();
      return;
    }
    _loadSummary();
  }

  bool get _isOnline =>
      (_summary?['paymentMethod']?.toString().toUpperCase()) != 'CASH';

  String? get _token {
    final token = widget.token;
    return token != null && token.isNotEmpty ? token : ApiService.authToken;
  }

  String get _rideId =>
      widget.ride?['_id']?.toString() ??
      widget.ride?['rideId']?.toString() ??
      _summary?['rideId']?.toString() ??
      '';

  Future<void> _loadSummary() async {
    final token = _token;
    if (_rideId.isEmpty || token == null || token.isEmpty) {
      setState(() {
        _loadingSummary = false;
        _summaryError = 'This trip could not be identified.';
      });
      return;
    }

    setState(() {
      _loadingSummary = true;
      _summaryError = null;
    });
    try {
      final summary = await ApiService().getRideSummary(token, _rideId);
      if (!mounted) return;
      setState(() {
        _summary = summary;
        _summaryError = summary == null
            ? 'No summary was found for this trip.'
            : null;
        _loadingSummary = false;
      });
      // The payment method is only known now, so the QR waits for it.
      if (summary != null && _isOnline) _loadQr();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _summaryError = e.message;
        _loadingSummary = false;
      });
    } catch (e) {
      debugPrint('Ride summary failed: $e');
      if (!mounted) return;
      setState(() {
        _summaryError = 'Could not load the trip summary. Please try again.';
        _loadingSummary = false;
      });
    }
  }

  /// The first number among [keys], looked up on the summary and then on its
  /// `fareBreakdown` — some totals (`finalFare`) only arrive in the latter.
  /// Zero counts: a wallet-paid trip really has ₹0 of cash to collect.
  double? _number(List<String> keys) {
    final summary = _summary ?? const <String, dynamic>{};
    final breakdown = summary['fareBreakdown'];
    final sources = [summary, if (breakdown is Map) breakdown];
    for (final key in keys) {
      for (final source in sources) {
        final raw = source[key];
        final value = raw is num
            ? raw.toDouble()
            : double.tryParse(raw?.toString() ?? '');
        if (value != null) return value;
      }
    }
    return null;
  }

  /// Minutes the trip ran: the server's figure, else the gap between its
  /// start and end.
  double? get _durationMinutes {
    final reported = _number(['duration', 'actualDuration', 'tripDuration']);
    if (reported != null) return reported;
    final started = DateTime.tryParse(_summary?['startedAt']?.toString() ?? '');
    final ended = DateTime.tryParse(_summary?['endedAt']?.toString() ?? '');
    if (started == null || ended == null) return null;
    return ended.difference(started).inSeconds / 60;
  }

  Future<void> _loadQr() async {
    final token = _token;
    if (_rideId.isEmpty || token == null) return;
    setState(() {
      _loadingQr = true;
      _qrError = null;
    });
    try {
      final res = await ApiService().getPaymentQr(
        token: token,
        rideId: _rideId,
      );
      final data = res['data'];
      final item = data is List && data.isNotEmpty
          ? data.first as Map<String, dynamic>
          : null;
      if (!mounted) return;
      setState(() {
        _qrData = item;
        _loadingQr = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _qrError = e.toString();
        _loadingQr = false;
      });
    }
  }

  Future<void> _onConfirmPressed() async {
    final agreed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.payments_rounded, color: AppColors.primary, size: 22),
            SizedBox(width: 10),
            Text(
              "Confirm Payment",
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w900,
                color: AppColors.dark,
              ),
            ),
          ],
        ),
        content: const Text(
          "Have you received the payment from the passenger?",
          style: TextStyle(
            color: AppColors.muted,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        actions: [
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.muted,
                side: const BorderSide(color: AppColors.line),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text(
                "Not Yet",
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text(
                "Yes, Payment Received",
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
            ),
          ),
        ],
      ),
    );

    if (agreed != true || !mounted) return;

    // ── Debug: log what rideId we have ────────────────────────────────────
    debugPrint("=== _onConfirmPressed ===");
    debugPrint("rideId   : $_rideId");

    if (_rideId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Error: Ride ID is missing. Cannot confirm payment.'),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final token = _token;
    if (token == null || token.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Error: Auth token is missing. Please re-login.'),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _confirming = true);

    try {
      await ApiService().updatePayment(token: token, rideId: _rideId);

      if (!mounted) return;
      setState(() {
        _confirming = false;
        _confirmed = true;
      });
      HapticFeedback.mediumImpact();
      await Future.delayed(const Duration(milliseconds: 1200));
      if (!mounted) return;
      _goToDashboard();
    } catch (e, stack) {
      debugPrint("updatePayment ERROR: $e");
      debugPrint("Stack: $stack");

      if (!mounted) return;
      setState(() => _confirming = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed: $e'),
          backgroundColor: AppColors.red,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
        ),
      );
    }
  }

  void _goToDashboard() {
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const BottomNavScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _goToDashboard();
      },
      child: Scaffold(
        backgroundColor: AppColors.surfaceAlt,
        appBar: const DriverAppBar(title: "Trip Completed", showBack: false),
        body: SafeArea(child: _body()),
      ),
    );
  }

  Widget _body() {
    if (_loadingSummary) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }

    final summary = _summary;
    if (summary == null) {
      return StateMessageView(
        icon: Icons.receipt_long_rounded,
        title: 'Could not load this trip',
        message: _summaryError ?? 'Please try again.',
        onRetry: _loadSummary,
        action: TextButton(
          onPressed: _goToDashboard,
          child: const Text(
            'Go to dashboard',
            style: TextStyle(
              color: AppColors.muted,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    }

    final fare = _number(['finalFare', 'totalFare', 'fareDisplay']);
    final earned = _number(['driverEarnings', 'driverPayout']);
    final isCash = !_isOnline;
    // What the passenger still owes — the server's figure, not the fare, so a
    // part-wallet payment isn't collected twice.
    final dueStr = AppFormatters.money(
      _number(
            isCash
                ? ['collectCashAmount', 'remainingAmountToPay']
                : ['remainingAmountToPay'],
          ) ??
          fare,
    );
    final fareStr = AppFormatters.money(fare);
    final distance = _figure(
      _number(['distance', 'dropDistance', 'distanceKm']),
      decimals: 1,
    );
    final duration = _figure(_durationMinutes, decimals: 0);
    final city = summary['city']?.toString() ?? '';
    final startedAt = AppFormatters.dateTime(summary['startedAt']);
    final endedAt = AppFormatters.dateTime(summary['endedAt']);

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 32),
      children: [
        _HeroCard(
          amountStr: AppFormatters.money(earned ?? fare),
          caption: earned != null ? "You earned on this trip" : "Trip fare",
          distance: distance,
          duration: duration,
          isCash: isCash,
        ),
        const SizedBox(height: 16),

        if (isCash) ...[
          _CashPaymentCard(
            fareStr: dueStr,
            confirmed: _confirmed,
            confirming: _confirming,
            onConfirmPressed: _onConfirmPressed,
          ),
        ] else ...[
          _OnlinePaymentCard(
            fareStr: dueStr,
            loadingQr: _loadingQr,
            qrData: _qrData,
            qrError: _qrError,
            confirmed: _confirmed,
            confirming: _confirming,
            onRetry: _loadQr,
            onConfirmPressed: _onConfirmPressed,
          ),
        ],

        const SizedBox(height: 16),
        _TripDetailsCard(
          fareStr: fareStr,
          distance: distance,
          duration: duration,
          isCash: isCash,
          city: city,
          startedAt: startedAt,
          endedAt: endedAt,
        ),
      ],
    );
  }

  /// A distance or duration for display — `0` rather than a dash when the
  /// server reports none.
  static String _figure(double? value, {required int decimals}) {
    if (value == null || value <= 0) return '0';
    final text = value.toStringAsFixed(decimals);
    return decimals > 0 && text.endsWith('.0')
        ? text.substring(0, text.length - 2)
        : text;
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  HERO CARD
// ══════════════════════════════════════════════════════════════════════════════

class _HeroCard extends StatelessWidget {
  final String amountStr, caption, distance, duration;
  final bool isCash;

  const _HeroCard({
    required this.amountStr,
    required this.caption,
    required this.distance,
    required this.duration,
    required this.isCash,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      decoration: BoxDecoration(
        color: AppColors.primary,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: .28),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: .15),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.check_rounded,
              color: Colors.white,
              size: 38,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            "Trip Completed!",
            style: TextStyle(
              color: Colors.white70,
              fontSize: 13,
              fontWeight: FontWeight.w700,
              letterSpacing: .4,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            amountStr,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 46,
              fontWeight: FontWeight.w900,
              height: 1,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            caption,
            style: TextStyle(
              color: Colors.white.withValues(alpha: .65),
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              _stat(Icons.route_rounded, "$distance km", "Distance"),
              _divider(),
              _stat(Icons.timer_rounded, "$duration min", "Duration"),
              _divider(),
              _stat(
                isCash ? Icons.wallet_rounded : Icons.account_balance_rounded,
                isCash ? "Cash" : "Online",
                "Payment",
              ),
            ],
          ),
        ],
      ),
    );
  }

  static Widget _stat(IconData icon, String value, String label) => Expanded(
    child: Column(
      children: [
        Icon(icon, color: Colors.white70, size: 18),
        const SizedBox(height: 5),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: .60),
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  static Widget _divider() => Container(
    width: 1,
    height: 36,
    color: Colors.white.withValues(alpha: .20),
  );
}

// ══════════════════════════════════════════════════════════════════════════════
//  CASH PAYMENT CARD
// ══════════════════════════════════════════════════════════════════════════════

class _CashPaymentCard extends StatelessWidget {
  final String fareStr;
  final bool confirmed, confirming;
  final VoidCallback onConfirmPressed;

  const _CashPaymentCard({
    required this.fareStr,
    required this.confirmed,
    required this.confirming,
    required this.onConfirmPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFCD34D)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header ────────────────────────────────────────────────────
          Row(
            children: [
              Container(
                height: 42,
                width: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.payments_rounded,
                  color: Color(0xFFD97706),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      "Collect Cash from Passenger",
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF92400E),
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "Collect $fareStr in cash from the passenger",
                      style: const TextStyle(
                        color: Color(0xFFB45309),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ── Amount chip ────────────────────────────────────────────────
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(30),
                border: Border.all(color: const Color(0xFFFCD34D)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.currency_rupee_rounded,
                    size: 16,
                    color: Color(0xFFD97706),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    "Collect $fareStr",
                    style: const TextStyle(
                      color: Color(0xFF92400E),
                      fontWeight: FontWeight.w900,
                      fontSize: 15,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // ── Action ────────────────────────────────────────────────────
          _PaymentActionButton(
            confirmed: confirmed,
            confirming: confirming,
            onPressed: onConfirmPressed,
            color: const Color(0xFFD97706),
            confirmedColor: AppColors.green,
          ),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  ONLINE PAYMENT CARD
// ══════════════════════════════════════════════════════════════════════════════

class _OnlinePaymentCard extends StatelessWidget {
  final String fareStr;
  final bool loadingQr, confirmed, confirming;
  final Map<String, dynamic>? qrData;
  final String? qrError;
  final VoidCallback onRetry, onConfirmPressed;

  const _OnlinePaymentCard({
    required this.fareStr,
    required this.loadingQr,
    required this.qrData,
    required this.qrError,
    required this.confirmed,
    required this.confirming,
    required this.onRetry,
    required this.onConfirmPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.primaryLight,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.primary.withValues(alpha: .3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header ────────────────────────────────────────────────────
          Row(
            children: [
              Container(
                height: 42,
                width: 42,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: .15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.qr_code_rounded,
                  color: AppColors.primary,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      "Online Payment",
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        color: AppColors.primaryDark,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "Ask passenger to scan & pay $fareStr",
                      style: TextStyle(
                        color: AppColors.primary.withValues(alpha: .8),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ── QR area ────────────────────────────────────────────────────
          if (loadingQr)
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: CircularProgressIndicator(
                  color: AppColors.primary,
                  strokeWidth: 2.5,
                ),
              ),
            )
          else if (qrError != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Column(
                  children: [
                    const Icon(
                      Icons.wifi_off_rounded,
                      color: AppColors.muted,
                      size: 36,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      "Could not load QR code",
                      style: TextStyle(
                        color: AppColors.muted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(
                        Icons.refresh_rounded,
                        color: AppColors.primary,
                        size: 16,
                      ),
                      label: const Text(
                        "Retry",
                        style: TextStyle(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (qrData != null) ...[
            _QrCodeWidget(qrData: qrData!),
            const SizedBox(height: 16),
          ],

          // ── Action (always visible once QR loading done) ───────────────
          if (!loadingQr) ...[
            _PaymentActionButton(
              confirmed: confirmed,
              confirming: confirming,
              onPressed: onConfirmPressed,
              color: AppColors.primary,
              confirmedColor: AppColors.green,
            ),
          ],
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  SHARED PAYMENT ACTION BUTTON
//  Shows: [Button] → [Loading] → [Confirmed badge]
// ══════════════════════════════════════════════════════════════════════════════

class _PaymentActionButton extends StatelessWidget {
  final bool confirmed, confirming;
  final VoidCallback onPressed;
  final Color color, confirmedColor;

  const _PaymentActionButton({
    required this.confirmed,
    required this.confirming,
    required this.onPressed,
    required this.color,
    required this.confirmedColor,
  });

  @override
  Widget build(BuildContext context) {
    // ── Confirmed state ────────────────────────────────────────────────
    if (confirmed) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: confirmedColor.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: confirmedColor.withValues(alpha: .4)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.check_circle_rounded, color: confirmedColor, size: 20),
            const SizedBox(width: 8),
            Text(
              "Payment Confirmed  ✓",
              style: TextStyle(
                color: confirmedColor,
                fontWeight: FontWeight.w800,
                fontSize: 14,
              ),
            ),
          ],
        ),
      );
    }

    // ── Confirming state ───────────────────────────────────────────────
    if (confirming) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .07),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: .2)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(color: color, strokeWidth: 2.5),
            ),
            const SizedBox(width: 10),
            Text(
              "Confirming payment…",
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ],
        ),
      );
    }

    // ── Idle state — main button ───────────────────────────────────────
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        onPressed: onPressed,
        icon: const Icon(Icons.check_circle_outline_rounded, size: 20),
        label: const Text(
          "Confirm Payment Received",
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  QR CODE WIDGET
// ══════════════════════════════════════════════════════════════════════════════

class _QrCodeWidget extends StatelessWidget {
  final Map<String, dynamic> qrData;
  const _QrCodeWidget({required this.qrData});

  @override
  Widget build(BuildContext context) {
    final upiId = qrData['upiId']?.toString() ?? '';
    final merchantName = qrData['merchantName']?.toString() ?? '';
    final upiLink = qrData['upiLink']?.toString() ?? '';
    final rideId = qrData['customRideId']?.toString() ?? '';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        children: [
          // Merchant badge
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.primaryLight,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              merchantName,
              style: const TextStyle(
                color: AppColors.primary,
                fontWeight: FontWeight.w800,
                fontSize: 13,
                letterSpacing: .2,
              ),
            ),
          ),
          const SizedBox(height: 16),

          // QR image
          QrImageView(
            data: upiLink.isNotEmpty ? upiLink : 'upi://pay',
            version: QrVersions.auto,
            size: 180,
            backgroundColor: Colors.white,
          ),
          const SizedBox(height: 16),

          // UPI ID — tap to copy
          GestureDetector(
            onTap: () {
              Clipboard.setData(ClipboardData(text: upiId));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text("UPI ID copied"),
                  behavior: SnackBarBehavior.floating,
                  duration: Duration(seconds: 2),
                ),
              );
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.surfaceAlt,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.line),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.account_balance_wallet_rounded,
                    size: 15,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    upiId,
                    style: const TextStyle(
                      color: AppColors.dark,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      letterSpacing: .2,
                    ),
                  ),
                  const SizedBox(width: 7),
                  const Icon(
                    Icons.copy_rounded,
                    size: 13,
                    color: AppColors.muted,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          Text(
            "Ref: $rideId",
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: .3,
            ),
          ),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  TRIP DETAILS CARD
// ══════════════════════════════════════════════════════════════════════════════

class _TripDetailsCard extends StatelessWidget {
  final String fareStr, distance, duration, city, startedAt, endedAt;
  final bool isCash;

  const _TripDetailsCard({
    required this.fareStr,
    required this.distance,
    required this.duration,
    required this.isCash,
    required this.city,
    required this.startedAt,
    required this.endedAt,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
            child: Row(
              children: [
                const Text(
                  "Trip Details",
                  style: TextStyle(
                    color: AppColors.dark,
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                if (city.isNotEmpty) ...[
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: .08),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      city[0].toUpperCase() + city.substring(1),
                      style: const TextStyle(
                        color: AppColors.primary,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.line),
          _row(
            Icons.payments_outlined,
            "Fare",
            fareStr,
            valueColor: AppColors.green,
          ),
          _row(Icons.route_outlined, "Distance", "$distance km"),
          _row(Icons.access_time, "Duration", "$duration min"),
          _row(
            isCash ? Icons.wallet_rounded : Icons.account_balance_rounded,
            "Payment",
            isCash ? "Cash" : "Online",
            valueColor: isCash ? AppColors.green : AppColors.primary,
          ),
          _row(Icons.play_circle_outline_rounded, "Started", startedAt),
          _row(Icons.stop_circle_outlined, "Ended", endedAt, isLast: true),
        ],
      ),
    );
  }

  static Widget _row(
    IconData icon,
    String label,
    String value, {
    Color? valueColor,
    bool isLast = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        border: isLast
            ? null
            : const Border(bottom: BorderSide(color: AppColors.line)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: AppColors.muted),
          const SizedBox(width: 10),
          Text(
            label,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          Text(
            value,
            style: TextStyle(
              color: valueColor ?? AppColors.dark,
              fontSize: 12,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}
