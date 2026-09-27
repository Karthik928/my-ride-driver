import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ride_driver/models/support_models.dart';
import 'package:my_ride_driver/screens/faqs_screen.dart';

/// The screen is driven through `initialInfo`, the payload the Help & Support
/// screen hands over — no network call is made.
void main() {
  Widget host(Widget child) => MaterialApp(home: child);

  final info = HelpSupportInfo.fromJson(const {
    'platformName': 'MyRide',
    'supportEmail': 'support@myride.example',
    'supportPhone': '9000000000',
    'whatsAppNumber': '7659938647',
    'faqs': [
      {
        '_id': 'FAQ_1',
        'question': 'How do I register as a MyRide Driver Partner?',
        'answer': 'Download the app and verify your number via OTP.',
        'category': 'ONBOARDING',
        'displayOrder': 1,
      },
      {
        '_id': 'FAQ_2',
        'question': 'What documents are required for driver verification?',
        'answer': 'Driving License, RC, Insurance, Aadhaar/PAN and a photo.',
        'category': 'DOCUMENTS',
        'displayOrder': 2,
      },
      {
        '_id': 'FAQ_3',
        'question': 'How do I start receiving ride requests?',
        'answer': 'Turn on GPS and slide the ONLINE toggle.',
        'category': 'RIDES',
        'displayOrder': 3,
      },
    ],
  });

  group('FaqsScreen', () {
    testWidgets('lists every question with the first answer open', (
      tester,
    ) async {
      await tester.pumpWidget(host(FaqsScreen(initialInfo: info)));
      await tester.pumpAndSettle();

      expect(
        find.text('How do I register as a MyRide Driver Partner?'),
        findsOneWidget,
      );
      expect(
        find.text('What documents are required for driver verification?'),
        findsOneWidget,
      );
      expect(
        find.text('How do I start receiving ride requests?'),
        findsOneWidget,
      );

      // The first FAQ starts expanded, so its answer is on screen.
      expect(
        find.text('Download the app and verify your number via OTP.'),
        findsOneWidget,
      );
    });

    testWidgets('tapping a question reveals its answer', (tester) async {
      await tester.pumpWidget(host(FaqsScreen(initialInfo: info)));
      await tester.pumpAndSettle();

      const answer = 'Turn on GPS and slide the ONLINE toggle.';
      expect(find.text(answer), findsNothing);

      await tester.tap(find.text('How do I start receiving ride requests?'));
      await tester.pumpAndSettle();

      expect(find.text(answer), findsOneWidget);
    });

    testWidgets('search narrows the list to matching questions', (
      tester,
    ) async {
      await tester.pumpWidget(host(FaqsScreen(initialInfo: info)));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'documents');
      await tester.pumpAndSettle();

      expect(
        find.text('What documents are required for driver verification?'),
        findsOneWidget,
      );
      expect(
        find.text('How do I register as a MyRide Driver Partner?'),
        findsNothing,
      );
    });

    testWidgets('a search with no answer says so', (tester) async {
      await tester.pumpWidget(host(FaqsScreen(initialInfo: info)));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'helicopter');
      await tester.pumpAndSettle();

      expect(find.text('No matching answers'), findsOneWidget);
    });

    testWidgets('category chip filters the list', (tester) async {
      await tester.pumpWidget(host(FaqsScreen(initialInfo: info)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Rides'));
      await tester.pumpAndSettle();

      expect(
        find.text('How do I start receiving ride requests?'),
        findsOneWidget,
      );
      expect(
        find.text('What documents are required for driver verification?'),
        findsNothing,
      );
    });

    testWidgets('offers the contact channels at the end of the list', (
      tester,
    ) async {
      await tester.pumpWidget(host(FaqsScreen(initialInfo: info)));
      await tester.pumpAndSettle();

      // `.last` is the vertical FAQ list; the category chips are the first.
      await tester.dragUntilVisible(
        find.text('Still need help?'),
        find.byType(ListView).last,
        const Offset(0, -220),
      );
      await tester.pumpAndSettle();

      //expect(find.text('Call'), findsOneWidget);
      expect(find.text('WhatsApp'), findsOneWidget);
      expect(find.text('Email'), findsOneWidget);
    });

    testWidgets('empty FAQ list shows the empty state', (tester) async {
      await tester.pumpWidget(
        host(FaqsScreen(initialInfo: HelpSupportInfo.fromJson(const {}))),
      );
      await tester.pumpAndSettle();

      expect(find.text('No FAQs yet'), findsOneWidget);
    });
  });
}
