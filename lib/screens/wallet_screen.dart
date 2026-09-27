import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../constants/app_colors.dart';
import '../core/api_exception.dart';
import '../services/api_service.dart';
import '../widgets/ui.dart';

/// The driver's wallet. The commission on each ride is taken from it, so the
/// driver tops it up with Add Money — there is no withdrawal.
///
/// Adding money needs the payment gateway (Cashfree), which isn't integrated
/// yet: the driver can pick an amount, and the payment step says it's coming.
class WalletScreen extends StatefulWidget {
  /// `data[0]` of GET /api/wallet to render instead of fetching. Used by tests.
  final Map<String, dynamic>? previewWallet;
  final List<Map<String, dynamic>> previewTransactions;

  const WalletScreen({
    super.key,
    this.previewWallet,
    this.previewTransactions = const [],
  });

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  final ApiService _apiService = ApiService();

  Map<String, dynamic>? _wallet;
  List<Map<String, dynamic>> _transactions = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    final preview = widget.previewWallet;
    if (preview != null) {
      _wallet = preview;
      _transactions = widget.previewTransactions;
      _loading = false;
      return;
    }
    _load();
  }

  Future<void> _load() async {
    if (widget.previewWallet != null) return;
    final token = ApiService.authToken;
    if (token == null || token.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Your session has expired. Please log in again.';
      });
      return;
    }

    setState(() {
      _loading = _wallet == null;
      _error = null;
    });

    try {
      final walletFuture = _apiService.getWallet(token);
      // The list is extra: without it the balance still shows.
      final transactionsFuture = _apiService
          .getWalletTransactions(token)
          .catchError((Object e) {
            debugPrint('Wallet transactions unavailable: $e');
            return <Map<String, dynamic>>[];
          });

      final wallet = await walletFuture;
      final transactions = await transactionsFuture;
      if (!mounted) return;
      setState(() {
        _wallet = wallet;
        _transactions = transactions;
        _error = wallet == null ? 'Your wallet is not set up yet.' : null;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      debugPrint('Wallet failed to load: $e');
      if (!mounted) return;
      setState(() {
        _error = 'Could not load your wallet. Please try again.';
        _loading = false;
      });
    }
  }

  Future<void> _addMoney() async {
    final amount = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _AddMoneySheet(),
    );
    if (amount == null || !mounted) return;

    // Cashfree checkout goes here: create the order for [amount], open the
    // payment, then reload the wallet once it succeeds.
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text(
            'Online payment is coming soon. You can add money once it is '
            'available.',
          ),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.all(16),
          backgroundColor: AppColors.navy,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: const DriverAppBar(title: 'Wallet', showBack: true),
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

    final wallet = _wallet;
    if (wallet == null) {
      return StateMessageView(
        icon: Icons.account_balance_wallet_rounded,
        title: 'Could not load your wallet',
        message: _error ?? 'Please try again.',
        onRetry: _load,
      );
    }

    final pending = _number(wallet['pendingCommission']);
    final outstanding = _number(wallet['outstandingAmount']);

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
      children: [
        _BalanceCard(
          balance: _number(wallet['balance']),
          onAddMoney: _addMoney,
        ),

        if (pending > 0 || outstanding > 0) ...[
          const SizedBox(height: 14),
          _DuesCard(pending: pending, outstanding: outstanding),
        ],

        const SizedBox(height: 14),

        _SummaryCard(
          earnings: _number(wallet['totalEarnings']),
          commissionPaid: _number(wallet['totalCommissionPaid']),
        ),

        const SizedBox(height: 24),

        const Text(
          'Transactions',
          style: TextStyle(
            color: AppColors.dark,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),

        const SizedBox(height: 12),

        if (_transactions.isEmpty)
          const _NoTransactions()
        else
          for (var i = 0; i < _transactions.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _TransactionTile(transaction: _transactions[i]),
          ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Formatting
// ─────────────────────────────────────────────────────────────────────────────

double _number(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

/// `₹1,23,456.50` — Indian grouping, with a leading minus for negatives.
String _rupees(double value) {
  final parts = value.abs().toStringAsFixed(2).split('.');
  var whole = parts.first;
  if (whole.length > 3) {
    final head = whole.substring(0, whole.length - 3);
    final groups = <String>[];
    for (var end = head.length; end > 0; end -= 2) {
      groups.insert(0, head.substring(end - 2 < 0 ? 0 : end - 2, end));
    }
    whole = '${groups.join(',')},${whole.substring(whole.length - 3)}';
  }
  return '${value < 0 ? '−' : ''}₹$whole.${parts.last}';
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

/// "26 Sep, 2:59 PM" — with the year when it isn't this one.
String? _dateTime(Object? raw) {
  final date = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
  if (date == null) return null;
  final year = date.year == DateTime.now().year ? '' : ' ${date.year}';
  final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
  final minute = date.minute.toString().padLeft(2, '0');
  final period = date.hour >= 12 ? 'PM' : 'AM';
  return '${date.day} ${_months[date.month - 1]}$year, $hour:$minute $period';
}

/// `RIDE_COMMISSION` → `Ride Commission`.
String _titleCase(String raw) => raw
    .split(RegExp(r'[_\s]+'))
    .where((word) => word.isNotEmpty)
    .map((word) => word[0].toUpperCase() + word.substring(1).toLowerCase())
    .join(' ');

// ─────────────────────────────────────────────────────────────────────────────
// Cards
// ─────────────────────────────────────────────────────────────────────────────

class _BalanceCard extends StatelessWidget {
  const _BalanceCard({required this.balance, required this.onAddMoney});

  final double balance;
  final VoidCallback onAddMoney;

  @override
  Widget build(BuildContext context) {
    final muted = AppColors.white.withValues(alpha: .70);

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      decoration: BoxDecoration(
        color: AppColors.navy,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.white.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.account_balance_wallet_rounded,
                  color: AppColors.primary,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'Wallet balance',
                style: TextStyle(
                  color: muted,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              _rupees(balance),
              style: TextStyle(
                color: balance < 0 ? const Color(0xFFFF8A8A) : AppColors.white,
                fontSize: 32,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'The commission on your rides is taken from this balance.',
            style: TextStyle(color: muted, fontSize: 12.5, height: 1.35),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              onPressed: onAddMoney,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.onPrimary,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.add_rounded, size: 20),
              label: const Text(
                'Add Money',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Commission the driver still owes. Only shown while there is some.
class _DuesCard extends StatelessWidget {
  const _DuesCard({required this.pending, required this.outstanding});

  final double pending;
  final double outstanding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.primaryLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.primary.withValues(alpha: .35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.info_outline_rounded,
            color: AppColors.primaryDark,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Commission due',
                  style: TextStyle(
                    color: AppColors.dark,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (pending > 0) ...[
                  const SizedBox(height: 6),
                  _DueRow(label: 'Pending commission', amount: pending),
                ],
                if (outstanding > 0) ...[
                  const SizedBox(height: 6),
                  _DueRow(label: 'Outstanding amount', amount: outstanding),
                ],
                const SizedBox(height: 8),
                const Text(
                  'Add money to your wallet to clear it.',
                  style: TextStyle(color: AppColors.muted, fontSize: 12.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DueRow extends StatelessWidget {
  const _DueRow({required this.label, required this.amount});

  final String label;
  final double amount;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(color: AppColors.ink, fontSize: 13),
          ),
        ),
        Text(
          _rupees(amount),
          style: const TextStyle(
            color: AppColors.dark,
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.earnings, required this.commissionPaid});

  final double earnings;
  final double commissionPaid;

  @override
  Widget build(BuildContext context) {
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
              child: _Stat(
                icon: Icons.trending_up_rounded,
                value: _rupees(earnings),
                label: 'Total earnings',
              ),
            ),
            const VerticalDivider(
              width: 1,
              thickness: 1,
              color: AppColors.line,
            ),
            Expanded(
              child: _Stat(
                icon: Icons.receipt_long_rounded,
                value: _rupees(commissionPaid),
                label: 'Commission paid',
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
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: AppColors.primaryDark),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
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
            style: const TextStyle(color: AppColors.muted, fontSize: 11.5),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Transactions
// ─────────────────────────────────────────────────────────────────────────────

class _TransactionTile extends StatelessWidget {
  const _TransactionTile({required this.transaction});

  final Map<String, dynamic> transaction;

  @override
  Widget build(BuildContext context) {
    final isCredit =
        transaction['transactionType']?.toString().toUpperCase() == 'CREDIT';
    final color = isCredit ? AppColors.green : AppColors.red;

    final description = transaction['description']?.toString().trim() ?? '';
    final type = transaction['type']?.toString().trim() ?? '';
    final title = description.isNotEmpty
        ? description
        : (type.isNotEmpty ? _titleCase(type) : 'Wallet transaction');

    final rideFare = _number(transaction['rideFare']);
    final details = [
      _dateTime(transaction['createdAt']),
      if (rideFare > 0) 'Ride fare ${_rupees(rideFare)}',
      if (transaction['balanceAfterTransaction'] != null)
        'Balance ${_rupees(_number(transaction['balanceAfterTransaction']))}',
    ].whereType<String>().join('  •  ');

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
              color: color.withValues(alpha: .10),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isCredit
                  ? Icons.arrow_downward_rounded
                  : Icons.arrow_upward_rounded,
              color: color,
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.dark,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (details.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    details,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            '${isCredit ? '+' : '−'} '
            '${_rupees(_number(transaction['amount']).abs())}',
            style: TextStyle(
              color: color,
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _NoTransactions extends StatelessWidget {
  const _NoTransactions();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: const Row(
        children: [
          Icon(Icons.receipt_long_rounded, color: AppColors.hint, size: 22),
          SizedBox(width: 12),
          Expanded(
            child: Text(
              'No transactions yet. Money added and commission taken will '
              'show up here.',
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 13,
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
// Add money
// ─────────────────────────────────────────────────────────────────────────────

/// Picks how much to add. Pops with the amount in whole rupees, or null.
class _AddMoneySheet extends StatefulWidget {
  const _AddMoneySheet();

  static const quickAmounts = [100, 200, 500, 1000];

  @override
  State<_AddMoneySheet> createState() => _AddMoneySheetState();
}

class _AddMoneySheetState extends State<_AddMoneySheet> {
  final TextEditingController _amountController = TextEditingController();

  int get _amount => int.tryParse(_amountController.text.trim()) ?? 0;

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  void _pick(int amount) {
    _amountController.text = '$amount';
    _amountController.selection = TextSelection.collapsed(
      offset: _amountController.text.length,
    );
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final amount = _amount;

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
              const Text(
                'Add money',
                style: TextStyle(
                  color: AppColors.dark,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Money you add is used for the commission on your rides.',
                style: TextStyle(color: AppColors.muted, fontSize: 13.5),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _amountController,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                onChanged: (_) => setState(() {}),
                style: const TextStyle(
                  color: AppColors.dark,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
                decoration: InputDecoration(
                  prefixText: '₹ ',
                  prefixStyle: const TextStyle(
                    color: AppColors.dark,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                  hintText: 'Enter amount',
                  hintStyle: const TextStyle(
                    color: AppColors.hint,
                    fontSize: 18,
                    fontWeight: FontWeight.w500,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(
                      color: AppColors.primary,
                      width: 2,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final quick in _AddMoneySheet.quickAmounts)
                    ChoiceChip(
                      label: Text(_rupees(quick.toDouble()).split('.').first),
                      selected: amount == quick,
                      onSelected: (_) => _pick(quick),
                      selectedColor: AppColors.primaryLight,
                      backgroundColor: AppColors.white,
                      side: BorderSide(
                        color: amount == quick
                            ? AppColors.primary
                            : AppColors.line,
                      ),
                      labelStyle: const TextStyle(
                        color: AppColors.dark,
                        fontWeight: FontWeight.w600,
                      ),
                      showCheckmark: false,
                    ),
                ],
              ),
              const SizedBox(height: 18),
              SizedBox(
                height: 50,
                child: ElevatedButton(
                  onPressed: amount > 0
                      ? () => Navigator.pop(context, amount)
                      : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: AppColors.onPrimary,
                    disabledBackgroundColor: AppColors.primary.withValues(
                      alpha: .40,
                    ),
                    disabledForegroundColor: AppColors.onPrimary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    amount > 0
                        ? 'Add ${_rupees(amount.toDouble()).split('.').first}'
                        : 'Add money',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
