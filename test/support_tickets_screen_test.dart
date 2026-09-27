import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ride_driver/models/support_models.dart';
import 'package:my_ride_driver/screens/support_categories_screen.dart';
import 'package:my_ride_driver/screens/support_ticket_details_screen.dart';
import 'package:my_ride_driver/screens/support_tickets_screen.dart';

/// Screens are driven through their `preview*` inputs, the same way the rides
/// screens are tested — no network call is made.
void main() {
  Widget host(Widget child) => MaterialApp(home: child);

  final openTicket = SupportTicket.fromJson(const {
    '_id': 'ID_1',
    'ticketId': 'SUP-ABC123',
    'category': 'PAYMENT',
    'subject': 'Driver payment issue',
    'description': 'I was not credited for a completed ride.',
    'priority': 'MEDIUM',
    'status': 'OPEN',
    'createdAt': '2026-09-16T10:00:00.000Z',
    'updatedAt': '2026-09-16T10:00:00.000Z',
  });

  group('SupportTicketsScreen', () {
    testWidgets('lists a ticket with its id, subject, category and status', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(SupportTicketsScreen(previewTickets: [openTicket])),
      );
      await tester.pump();

      expect(find.text('SUP-ABC123'), findsOneWidget);
      expect(find.text('Driver payment issue'), findsOneWidget);
      expect(find.text('Payment'), findsOneWidget);
      expect(find.text('Medium'), findsOneWidget);
      // "Open" also labels a filter chip, so both are expected.
      expect(find.text('Open'), findsNWidgets(2));
    });

    testWidgets('empty state offers to create a ticket', (tester) async {
      await tester.pumpWidget(
        host(const SupportTicketsScreen(previewTickets: [])),
      );
      await tester.pump();

      expect(find.text('No support tickets'), findsOneWidget);
      expect(find.text('Create Support Ticket'), findsOneWidget);
    });

    testWidgets('status filter narrows the list', (tester) async {
      final closed = SupportTicket.fromJson(const {
        '_id': 'ID_2',
        'ticketId': 'SUP-CLOSED',
        'category': 'ACCOUNT',
        'subject': 'Old account question',
        'status': 'CLOSED',
      });

      await tester.pumpWidget(
        host(SupportTicketsScreen(previewTickets: [openTicket, closed])),
      );
      await tester.pump();

      expect(find.text('SUP-CLOSED'), findsOneWidget);

      await tester.tap(find.widgetWithText(Container, 'Closed').first);
      await tester.pump();

      expect(find.text('SUP-CLOSED'), findsOneWidget);
      expect(find.text('SUP-ABC123'), findsNothing);
    });
  });

  group('SupportTicketDetailsScreen', () {
    testWidgets('renders the thread with driver and admin replies', (
      tester,
    ) async {
      final ticket = SupportTicket.fromJson(const {
        'ticketId': 'SUP-ABC123',
        'category': 'PAYMENT',
        'subject': 'Driver payment issue',
        'description': 'I was not credited for a completed ride.',
        'priority': 'MEDIUM',
        'status': 'IN_PROGRESS',
        'messages': [
          {
            'senderType': 'ADMIN',
            'senderName': 'Admin Support',
            'message': 'We are checking your payout issue.',
            'createdAt': '2026-09-16T11:00:00.000Z',
          },
          {
            'senderType': 'DRIVER',
            'senderName': 'Driver',
            'message': 'Thanks, here is the ride id.',
            'createdAt': '2026-09-16T10:00:00.000Z',
          },
        ],
        'createdAt': '2026-09-16T10:00:00.000Z',
        'updatedAt': '2026-09-16T11:00:00.000Z',
      });

      await tester.pumpWidget(
        host(
          SupportTicketDetailsScreen(
            ticketId: 'SUP-ABC123',
            previewTicket: ticket,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Driver payment issue'), findsOneWidget);
      expect(find.text('We are checking your payout issue.'), findsOneWidget);
      expect(find.text('You'), findsOneWidget);
      expect(find.text('Admin Support'), findsOneWidget);
      expect(
        find.widgetWithText(TextField, 'Write a reply...'),
        findsOneWidget,
      );

      // Oldest first, regardless of the order the API sent them in.
      final driverY = tester
          .getTopLeft(find.text('Thanks, here is the ride id.'))
          .dy;
      final adminY = tester
          .getTopLeft(find.text('We are checking your payout issue.'))
          .dy;
      expect(driverY, lessThan(adminY));
    });

    testWidgets('send stays disabled until a non-blank reply is typed', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          SupportTicketDetailsScreen(
            ticketId: 'SUP-ABC123',
            previewTicket: openTicket,
          ),
        ),
      );
      await tester.pump();

      InkWell sendButton() => tester.widget<InkWell>(
        find.ancestor(
          of: find.byIcon(Icons.send_rounded),
          matching: find.byType(InkWell),
        ),
      );

      expect(sendButton().onTap, isNull);

      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();
      expect(sendButton().onTap, isNull, reason: 'whitespace is not a message');

      await tester.enterText(find.byType(TextField), 'Any update?');
      await tester.pump();
      expect(sendButton().onTap, isNotNull);
    });

    testWidgets('a closed ticket shows the closed notice and no composer', (
      tester,
    ) async {
      final closed = SupportTicket.fromJson(const {
        'ticketId': 'SUP-CLOSED',
        'category': 'ACCOUNT',
        'subject': 'Old account question',
        'status': 'CLOSED',
      });

      await tester.pumpWidget(
        host(
          SupportTicketDetailsScreen(
            ticketId: 'SUP-CLOSED',
            previewTicket: closed,
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('This ticket is closed'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.byIcon(Icons.send_rounded), findsNothing);
    });
  });

  group('SupportCategoriesScreen', () {
    testWidgets('shows each category name and description', (tester) async {
      await tester.pumpWidget(
        host(
          SupportCategoriesScreen(
            previewCategories: [
              SupportCategory.fromJson(const {
                '_id': 'C1',
                'name': 'Payment & Refund',
                'code': 'PAYMENT',
                'description': 'Payment issues and refund requests',
              }),
              SupportCategory.fromJson(const {
                '_id': 'C2',
                'name': 'Safety',
                'code': 'SAFETY',
                'description': 'Report a safety concern',
              }),
            ],
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Payment & Refund'), findsOneWidget);
      expect(find.text('Payment issues and refund requests'), findsOneWidget);
      expect(find.text('Safety'), findsOneWidget);
      expect(find.text('Report a safety concern'), findsOneWidget);
    });

    testWidgets('empty state offers a retry', (tester) async {
      await tester.pumpWidget(
        host(const SupportCategoriesScreen(previewCategories: [])),
      );
      await tester.pump();

      expect(find.text('No categories available'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });
  });
}
