import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ride_driver/screens/wallet_screen.dart';

/// Wider than a 360 phone only because the test font draws every glyph a full
/// em wide; see ride_request_dialog_test.dart.
const _phone = Size(430, 1400);

/// `data[0]` of GET /api/wallet as the backend documents it.
Map<String, dynamic> _wallet() => {
  'walletId': '6ab7ddd601f606f4f398da2e',
  'balance': 0,
  'pendingCommission': 0,
  'outstandingAmount': 0,
  'withdrawableBalance': 0,
  'totalEarnings': 0,
  'totalCommissionPaid': 0,
  'totalWithdrawn': 0,
  'isActive': true,
  'createdAt': '2026-09-26T14:59:34.607Z',
};

Future<void> _open(
  WidgetTester tester,
  Map<String, dynamic> wallet, {
  List<Map<String, dynamic>> transactions = const [],
}) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      home: WalletScreen(
        previewWallet: wallet,
        previewTransactions: transactions,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the balance with Add Money and no withdrawal', (
    tester,
  ) async {
    await _open(tester, _wallet());

    expect(find.text('Wallet balance'), findsOneWidget);
    expect(find.text('Add Money'), findsOneWidget);
    expect(find.text('Total earnings'), findsOneWidget);
    expect(find.text('Commission paid'), findsOneWidget);
    // Balance, earnings and commission paid are all zero.
    expect(find.text('₹0.00'), findsNWidgets(3));

    expect(find.textContaining('Withdraw'), findsNothing);
    expect(find.textContaining('payout'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no commission due card while nothing is owed', (tester) async {
    await _open(tester, _wallet());

    expect(find.text('Commission due'), findsNothing);
  });

  testWidgets('shows the commission still owed', (tester) async {
    await _open(tester, {
      ..._wallet(),
      'balance': -140,
      'outstandingAmount': 140,
    });

    expect(find.text('Commission due'), findsOneWidget);
    expect(find.text('Outstanding amount'), findsOneWidget);
    expect(find.text('₹140.00'), findsOneWidget);
    expect(find.text('Pending commission'), findsNothing);
    expect(find.text('−₹140.00'), findsOneWidget);
  });

  testWidgets('lists transactions', (tester) async {
    await _open(
      tester,
      _wallet(),
      transactions: [
        {
          'description': 'Commission for RIDE592807',
          'transactionType': 'DEBIT',
          'amount': 30,
          'createdAt': '2026-09-26T10:22:00.000Z',
        },
      ],
    );

    expect(find.text('Commission for RIDE592807'), findsOneWidget);
    expect(find.text('− ₹30.00'), findsOneWidget);
    expect(find.textContaining('No transactions yet'), findsNothing);
  });

  testWidgets('with no transactions it says so', (tester) async {
    await _open(tester, _wallet());

    expect(find.textContaining('No transactions yet'), findsOneWidget);
  });

  testWidgets('add money picks an amount, then says payment is coming', (
    tester,
  ) async {
    await _open(tester, _wallet());

    await tester.tap(find.text('Add Money'));
    await tester.pumpAndSettle();

    final add = find.widgetWithText(ElevatedButton, 'Add money');
    expect(tester.widget<ElevatedButton>(add).onPressed, isNull);

    await tester.tap(find.text('₹500'));
    await tester.pump();
    expect(find.widgetWithText(ElevatedButton, 'Add ₹500'), findsOneWidget);

    await tester.tap(find.widgetWithText(ElevatedButton, 'Add ₹500'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Online payment is coming soon'),
      findsOneWidget,
    );
  });
}
