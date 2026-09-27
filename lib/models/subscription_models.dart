// Driver subscription models.
//
// Every subscription endpoint wraps its payload in a `data` list — single
// objects included — so these factories only ever see one unwrapped object.

String _text(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.toLowerCase() == 'null' ? '' : text;
}

double _number(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

DateTime? _date(Object? value) =>
    DateTime.tryParse(value?.toString() ?? '')?.toLocal();

bool _isTrue(Object? value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  return value?.toString().trim().toLowerCase() == 'true';
}

/// `EARNING_COMPLETED` → `Earning Completed`.
String _titleCase(String raw) => raw
    .split(RegExp(r'[_\s]+'))
    .where((word) => word.isNotEmpty)
    .map((word) => word[0].toUpperCase() + word.substring(1).toLowerCase())
    .join(' ');

/// "1 day", "7 days".
String subscriptionDurationLabel(int days) =>
    days == 1 ? '1 day' : '$days days';

/// "0% commission" for a full discount, "40% off commission" for a partial
/// one, null when the plan takes nothing off.
String? subscriptionCommissionLabel(double discountPercent) {
  if (discountPercent >= 100) return '0% commission';
  if (discountPercent <= 0) return null;
  final percent = discountPercent % 1 == 0
      ? discountPercent.toStringAsFixed(0)
      : discountPercent.toStringAsFixed(1);
  return '$percent% off commission';
}

/// Which of the optional features the admin has switched on for this driver,
/// read off `GET /api/drivers/profile`.
///
/// A flag the profile leaves out counts as off: the wallet and subscriptions
/// only appear once the backend says they are there.
class DriverFeatures {
  final bool wallet;
  final bool subscriptions;
  final bool hasActiveSubscription;

  const DriverFeatures({
    this.wallet = false,
    this.subscriptions = false,
    this.hasActiveSubscription = false,
  });

  factory DriverFeatures.fromProfile(Map<String, dynamic>? profile) {
    bool on(List<String> keys) => keys.any((key) => _isTrue(profile?[key]));
    return DriverFeatures(
      wallet: on(const ['walletEnabled', 'wallet']),
      subscriptions: on(const ['subscriptionEnabled', 'subscriptions']),
      hasActiveSubscription: on(const ['hasActiveSubscription']),
    );
  }
}

/// A plan on sale: one row of GET /api/drivers/subscription-packages.
class SubscriptionPackage {
  final String id;
  final String code;
  final String name;
  final String description;
  final double price;
  final int durationDays;
  final double commissionDiscountPercent;
  final double guaranteedEarning;

  /// Rides the plan covers; 0 means no limit.
  final int maxRidesLimit;
  final bool isActive;

  const SubscriptionPackage({
    required this.id,
    required this.code,
    required this.name,
    this.description = '',
    this.price = 0,
    this.durationDays = 0,
    this.commissionDiscountPercent = 0,
    this.guaranteedEarning = 0,
    this.maxRidesLimit = 0,
    this.isActive = true,
  });

  factory SubscriptionPackage.fromJson(Map<String, dynamic> json) {
    final code = _text(json['code']);
    final name = _text(json['name']);
    return SubscriptionPackage(
      id: _text(json['id'] ?? json['_id']),
      code: code,
      name: name.isNotEmpty ? name : _titleCase(code),
      description: _text(json['description']),
      price: _number(json['price']),
      durationDays: _number(json['durationDays']).round(),
      commissionDiscountPercent: _number(json['commissionDiscountPercent']),
      guaranteedEarning: _number(json['guaranteedEarning']),
      maxRidesLimit: _number(json['maxRidesLimit']).round(),
      // Only an explicit false hides a plan.
      isActive: json['isActive'] != false,
    );
  }

  String get durationLabel => subscriptionDurationLabel(durationDays);

  String? get commissionLabel =>
      subscriptionCommissionLabel(commissionDiscountPercent);

  String get ridesLabel =>
      maxRidesLimit <= 0 ? 'Unlimited rides' : 'Up to $maxRidesLimit rides';
}

/// A plan the driver bought — GET /api/drivers/subscription (the active one),
/// each row of the history, and what subscribe and cancel send back.
class DriverSubscription {
  final String id;
  final String planCode;
  final String planName;
  final String status;
  final String paymentStatus;
  final String paymentMethod;
  final double price;
  final int durationDays;
  final double commissionDiscountPercent;

  /// 0 when the response doesn't carry one.
  final double guaranteedEarning;
  final double earnedSoFar;
  final DateTime? startsAt;
  final DateTime? expiresAt;
  final DateTime? createdAt;

  const DriverSubscription({
    required this.id,
    required this.planName,
    this.planCode = '',
    this.status = '',
    this.paymentStatus = '',
    this.paymentMethod = '',
    this.price = 0,
    this.durationDays = 0,
    this.commissionDiscountPercent = 0,
    this.guaranteedEarning = 0,
    this.earnedSoFar = 0,
    this.startsAt,
    this.expiresAt,
    this.createdAt,
  });

  factory DriverSubscription.fromJson(Map<String, dynamic> json) {
    final code = _text(json['planCode']);
    final name = _text(json['planName']);
    return DriverSubscription(
      id: _text(json['_id'] ?? json['id']),
      planCode: code,
      planName: name.isNotEmpty
          ? name
          : (code.isNotEmpty ? _titleCase(code) : 'Subscription'),
      status: _text(json['status']).toUpperCase(),
      paymentStatus: _text(json['paymentStatus']).toUpperCase(),
      paymentMethod: _text(json['paymentMethod']).toUpperCase(),
      price: _number(json['price']),
      durationDays: _number(json['durationDays']).round(),
      commissionDiscountPercent: _number(json['commissionDiscountPercent']),
      guaranteedEarning: _number(json['guaranteedEarning']),
      earnedSoFar: _number(json['earnedSoFar']),
      startsAt: _date(json['startsAt']),
      expiresAt: _date(json['expiresAt']),
      createdAt: _date(json['createdAt']),
    );
  }

  /// ACTIVE and not yet past its expiry — the server's status alone can lag
  /// behind the clock until its next sweep.
  bool get isActive {
    if (status != 'ACTIVE') return false;
    final ends = expiresAt;
    return ends == null || ends.isAfter(DateTime.now());
  }

  /// Subscribed, but not activated yet — the admin decides when a plan starts.
  bool get isPending => status.contains('PENDING');

  String get statusLabel {
    if (isPending) return 'Awaiting activation';
    switch (status) {
      case 'ACTIVE':
        return isActive ? 'Active' : 'Expired';
      case 'EARNING_COMPLETED':
        return 'Completed';
      case 'CANCELLED':
        return 'Cancelled';
      case 'EXPIRED':
        return 'Expired';
      default:
        return status.isEmpty ? 'Unknown' : _titleCase(status);
    }
  }

  String? get commissionLabel =>
      subscriptionCommissionLabel(commissionDiscountPercent);

  /// How far [earnedSoFar] is towards [guaranteedEarning], 0–1; null when the
  /// plan has no earning figure.
  double? get earningProgress => guaranteedEarning > 0
      ? (earnedSoFar / guaranteedEarning).clamp(0.0, 1.0)
      : null;
}

/// Everything the subscriptions screen shows, loaded together.
class SubscriptionOverview {
  final DriverSubscription? active;
  final List<SubscriptionPackage> packages;
  final List<DriverSubscription> history;

  const SubscriptionOverview({
    this.active,
    this.packages = const [],
    this.history = const [],
  });
}
