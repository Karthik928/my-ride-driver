import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ride_driver/models/subscription_models.dart';
import 'package:my_ride_driver/screens/subscriptions_screen.dart';

/// Wider than a 360 phone only because the test font draws every glyph a full
/// em wide; see ride_request_dialog_test.dart.
const _phone = Size(430, 1800);

final _daily = SubscriptionPackage.fromJson(const {
  'id': '65f123456789abcdef012345',
  'code': 'DAILY_PLAN',
  'name': 'Daily Unlimited Plan',
  'price': 49,
  'durationDays': 1,
  'commissionDiscountPercent': 100,
  'guaranteedEarning': 500,
  'maxRidesLimit': 0,
  'description': '0% Commission for 24 Hours',
  'isActive': true,
});

final _weekly = SubscriptionPackage.fromJson(const {
  'id': '65f123456789abcdef012346',
  'code': 'WEEKLY_PLAN',
  'name': 'Weekly Pro Plan',
  'price': 299,
  'durationDays': 7,
  'commissionDiscountPercent': 100,
  'guaranteedEarning': 3500,
  'maxRidesLimit': 0,
  'description': '0% Commission for 7 Days',
  'isActive': true,
});

/// The active plan, running from yesterday to six days from now.
DriverSubscription _activeWeekly() {
  final now = DateTime.now().toUtc();
  return DriverSubscription.fromJson({
    '_id': '65f789abcdef012345678901',
    'planCode': 'WEEKLY_PLAN',
    'planName': 'Weekly Pro Plan',
    'price': 299,
    'durationDays': 7,
    'commissionDiscountPercent': 100,
    'startsAt': now.subtract(const Duration(days: 1)).toIso8601String(),
    'expiresAt': now.add(const Duration(days: 6, hours: 2)).toIso8601String(),
    'status': 'ACTIVE',
    'paymentStatus': 'PAID',
    'paymentMethod': 'WALLET',
  });
}

final _pastDaily = DriverSubscription.fromJson(const {
  '_id': '664f1234abcd5678ef901234',
  'planCode': 'DAILY_PASS',
  'planName': 'Daily Unlimited Pass',
  'price': 49,
  'guaranteedEarning': 1000,
  'earnedSoFar': 1000,
  'status': 'EARNING_COMPLETED',
  'startsAt': '2026-09-21T08:00:00.000Z',
  'expiresAt': '2026-09-22T08:00:00.000Z',
  'paymentMethod': 'WALLET',
  'createdAt': '2026-09-21T08:00:00.000Z',
});

Future<void> _open(WidgetTester tester, SubscriptionOverview data) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(home: SubscriptionsScreen(preview: data)),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('DriverFeatures', () {
    test('reads the profile switches', () {
      final features = DriverFeatures.fromProfile(const {
        'subscriptions': true,
        'subscriptionEnabled': true,
        'hasActiveSubscription': true,
        'wallet': true,
        'walletEnabled': true,
      });
      expect(features.wallet, isTrue);
      expect(features.subscriptions, isTrue);
      expect(features.hasActiveSubscription, isTrue);
    });

    test('a missing or false switch hides the feature', () {
      final none = DriverFeatures.fromProfile(const {'name': 'Ravi'});
      expect(none.wallet, isFalse);
      expect(none.subscriptions, isFalse);

      final off = DriverFeatures.fromProfile(const {
        'wallet': false,
        'walletEnabled': false,
        'subscriptions': 'false',
      });
      expect(off.wallet, isFalse);
      expect(off.subscriptions, isFalse);

      expect(DriverFeatures.fromProfile(null).wallet, isFalse);
    });

    test('either alias switches a feature on', () {
      expect(
        DriverFeatures.fromProfile(const {'walletEnabled': true}).wallet,
        isTrue,
      );
      expect(
        DriverFeatures.fromProfile(const {
          'subscriptions': 'true',
        }).subscriptions,
        isTrue,
      );
    });
  });

  group('models', () {
    test('a package reads its terms', () {
      expect(_weekly.id, '65f123456789abcdef012346');
      expect(_weekly.price, 299);
      expect(_weekly.durationLabel, '7 days');
      expect(_daily.durationLabel, '1 day');
      expect(_weekly.commissionLabel, '0% commission');
      expect(_weekly.ridesLabel, 'Unlimited rides');
    });

    test('an inactive package is marked so', () {
      final plan = SubscriptionPackage.fromJson(const {
        'id': 'x',
        'name': 'Old',
        'isActive': false,
      });
      expect(plan.isActive, isFalse);
    });

    test('a partial discount and a ride cap read as such', () {
      final plan = SubscriptionPackage.fromJson(const {
        'id': 'x',
        'name': 'Lite',
        'commissionDiscountPercent': 40,
        'maxRidesLimit': 20,
      });
      expect(plan.commissionLabel, '40% off commission');
      expect(plan.ridesLabel, 'Up to 20 rides');
    });

    test('a subscription reads its status and progress', () {
      expect(_pastDaily.statusLabel, 'Completed');
      expect(_pastDaily.earningProgress, 1.0);
      expect(_activeWeekly().isActive, isTrue);
      expect(_activeWeekly().earningProgress, isNull);

      final lapsed = DriverSubscription.fromJson(const {
        '_id': 'x',
        'planName': 'Weekly',
        'status': 'ACTIVE',
        'expiresAt': '2020-01-01T00:00:00.000Z',
      });
      expect(lapsed.isActive, isFalse);
      expect(lapsed.statusLabel, 'Expired');

      final cancelled = DriverSubscription.fromJson(const {
        '_id': 'x',
        'planName': 'Daily',
        'status': 'CANCELLED',
        'guaranteedEarning': 1000,
        'earnedSoFar': 250,
      });
      expect(cancelled.statusLabel, 'Cancelled');
      expect(cancelled.earningProgress, 0.25);
    });

    test('a plan not yet activated reads as awaiting activation', () {
      final pending = DriverSubscription.fromJson(const {
        '_id': 'x',
        'planName': 'Weekly Pro Plan',
        'status': 'PENDING',
      });
      expect(pending.isPending, isTrue);
      expect(pending.isActive, isFalse);
      expect(pending.statusLabel, 'Awaiting activation');
    });
  });

  group('SubscriptionsScreen', () {
    testWidgets('shows the current plan, the plans on sale and history', (
      tester,
    ) async {
      await _open(
        tester,
        SubscriptionOverview(
          active: _activeWeekly(),
          packages: [_daily, _weekly],
          history: [_pastDaily],
        ),
      );

      expect(find.text('YOUR PLAN'), findsOneWidget);
      expect(find.text('6 days left'), findsOneWidget);
      expect(find.text('Cancel plan'), findsOneWidget);

      expect(find.text('Subscribe for ₹49'), findsOneWidget);
      expect(find.text('Your current plan'), findsOneWidget);
      expect(find.text('₹3,500 guaranteed earning'), findsOneWidget);

      expect(find.text('Plan history'), findsOneWidget);
      expect(find.text('Daily Unlimited Pass'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('₹1,000 of ₹1,000 earned'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('without a plan every package can be bought', (tester) async {
      await _open(tester, SubscriptionOverview(packages: [_daily, _weekly]));

      expect(find.text('YOUR PLAN'), findsNothing);
      expect(find.text('Choose a plan'), findsOneWidget);
      expect(find.text('Subscribe for ₹49'), findsOneWidget);
      expect(find.text('Subscribe for ₹299'), findsOneWidget);
      expect(find.text('Plan history'), findsNothing);
    });

    testWidgets('subscribing asks first and promises no instant start', (
      tester,
    ) async {
      await _open(tester, SubscriptionOverview(packages: [_daily]));

      await tester.tap(find.text('Subscribe for ₹49'));
      await tester.pumpAndSettle();

      expect(find.text('Subscribe to Daily Unlimited Plan?'), findsOneWidget);
      // Subscribing doesn't start the plan — the admin activates it.
      expect(
        find.text('₹49 for 1 day. Your plan starts once it is activated.'),
        findsOneWidget,
      );
      expect(find.textContaining('wallet'), findsNothing);

      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.text('Subscribe to Daily Unlimited Plan?'), findsNothing);
    });

    testWidgets('cancelling needs a reason', (tester) async {
      await _open(
        tester,
        SubscriptionOverview(active: _activeWeekly(), packages: [_weekly]),
      );

      await tester.tap(find.text('Cancel plan'));
      await tester.pumpAndSettle();

      expect(find.text('Cancel Weekly Pro Plan?'), findsOneWidget);
      final confirm = find.widgetWithText(ElevatedButton, 'Cancel plan');
      expect(tester.widget<ElevatedButton>(confirm).onPressed, isNull);

      await tester.tap(find.text('Not driving this week'));
      await tester.pump();
      expect(tester.widget<ElevatedButton>(confirm).onPressed, isNotNull);

      await tester.tap(find.text('Other'));
      await tester.pump();
      expect(tester.widget<ElevatedButton>(confirm).onPressed, isNull);

      await tester.enterText(find.byType(TextField), 'Moving cities');
      await tester.pump();
      expect(tester.widget<ElevatedButton>(confirm).onPressed, isNotNull);
    });

    testWidgets('no plans on sale says so', (tester) async {
      await _open(tester, const SubscriptionOverview());

      expect(find.text('No plans are available right now.'), findsOneWidget);
    });
  });
}
