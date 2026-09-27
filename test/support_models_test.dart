import 'package:flutter_test/flutter_test.dart';
import 'package:my_ride_driver/models/support_models.dart';

void main() {
  group('SupportCategory', () {
    test('reads a category row', () {
      final category = SupportCategory.fromJson(const {
        '_id': 'CATEGORY_ID',
        'name': 'Payment & Refund',
        'code': 'PAYMENT',
        'description': 'Payment issues and refund requests',
        'applicableTo': 'DRIVER',
        'defaultPriority': 'HIGH',
        'isActive': true,
      });

      expect(category.id, 'CATEGORY_ID');
      expect(category.name, 'Payment & Refund');
      expect(category.code, 'PAYMENT');
      expect(category.description, 'Payment issues and refund requests');
      expect(category.defaultPriority, 'HIGH');
      expect(category.isActive, isTrue);
    });

    test('falls back to a readable name when the API omits one', () {
      final category = SupportCategory.fromJson(const {
        'code': 'DRIVER_BEHAVIOR',
      });

      expect(category.name, 'Driver Behavior');
      expect(category.isActive, isTrue, reason: 'absent isActive means active');
    });
  });

  group('SupportTicket', () {
    test('reads a ticket with messages', () {
      final ticket = SupportTicket.fromJson(const {
        '_id': 'TICKET_OBJECT_ID',
        'ticketId': 'SUP-ABC123',
        'category': 'PAYMENT',
        'subject': 'Driver payment issue',
        'description': 'I was not credited for a completed ride.',
        'priority': 'MEDIUM',
        'status': 'IN_PROGRESS',
        'resolution': '',
        'messages': [
          {
            '_id': 'MESSAGE_ID',
            'senderType': 'DRIVER',
            'senderName': 'Driver',
            'message': 'I was not credited for a completed ride.',
            'createdAt': '2026-09-16T10:00:00.000Z',
          },
          {
            '_id': 'MESSAGE_ID_2',
            'senderType': 'ADMIN',
            'senderName': 'Admin Support',
            'message': 'We are checking your payout issue.',
            'createdAt': '2026-09-16T11:00:00.000Z',
          },
        ],
        'createdAt': '2026-09-16T10:00:00.000Z',
        'updatedAt': '2026-09-16T11:00:00.000Z',
      });

      expect(ticket.reference, 'SUP-ABC123');
      expect(ticket.status, 'IN_PROGRESS');
      expect(ticket.messages, hasLength(2));
      expect(ticket.messages.first.isFromDriver, isTrue);
      expect(ticket.messages.last.isFromDriver, isFalse);
      expect(ticket.messages.last.senderName, 'Admin Support');
      expect(ticket.canReply, isTrue);
      expect(ticket.createdAt, isNotNull);
    });

    test('a null rideId and absent messages do not break parsing', () {
      final ticket = SupportTicket.fromJson(const {
        'ticketId': 'SUP-ABC123',
        'subject': 'Driver payment issue',
        'rideId': null,
      });

      expect(ticket.rideId, isEmpty);
      expect(ticket.rideLabel, isEmpty);
      expect(ticket.messages, isEmpty);
      expect(ticket.status, SupportTicketStatus.open);
    });

    test('a populated ride object yields its id and label', () {
      final ticket = SupportTicket.fromJson(const {
        'ticketId': 'SUP-ABC123',
        'subject': 'Fare mismatch',
        'rideId': {'_id': 'RIDE_ID', 'customRideId': 'GM-1024'},
      });

      expect(ticket.rideId, 'RIDE_ID');
      expect(ticket.rideLabel, 'GM-1024');
    });

    test('a closed ticket cannot be replied to', () {
      final ticket = SupportTicket.fromJson(const {
        'ticketId': 'SUP-ABC123',
        'subject': 'Old issue',
        'status': 'CLOSED',
      });

      expect(ticket.isClosed, isTrue);
      expect(ticket.canReply, isFalse);
    });

    test('an unknown sender type is shown on the driver side', () {
      final message = SupportMessage.fromJson(const {
        'senderType': 'SYSTEM',
        'message': 'Ticket reopened',
      });

      expect(message.isFromDriver, isTrue);
    });
  });

  group('SupportTicketPage', () {
    test('reads the pagination block', () {
      final page = SupportTicketPage.fromJson(const {
        'success': true,
        'data': [
          {'ticketId': 'SUP-1', 'subject': 'One'},
          {'ticketId': 'SUP-2', 'subject': 'Two'},
        ],
        'pagination': {'total': 12, 'page': 1, 'limit': 10, 'totalPages': 2},
      });

      expect(page.tickets, hasLength(2));
      expect(page.total, 12);
      expect(page.totalPages, 2);
      expect(page.hasMore, isTrue);
    });

    test('treats a response without pagination as the whole list', () {
      final page = SupportTicketPage.fromJson(const {
        'success': true,
        'data': [
          {'ticketId': 'SUP-1', 'subject': 'One'},
        ],
      });

      expect(page.tickets, hasLength(1));
      expect(page.page, 1);
      expect(page.total, 1);
      expect(page.totalPages, 1);
      expect(page.hasMore, isFalse);
    });

    test('an empty or missing data array yields no tickets', () {
      final page = SupportTicketPage.fromJson(const {'success': true});

      expect(page.tickets, isEmpty);
      expect(page.hasMore, isFalse);
    });

    test('derives totalPages when the server omits it', () {
      final page = SupportTicketPage.fromJson(const {
        'data': [],
        'pagination': {'total': 25, 'page': 2, 'limit': 10},
      });

      expect(page.totalPages, 3);
      expect(page.hasMore, isTrue);
    });
  });

  group('labels', () {
    test('status codes read as words', () {
      expect(SupportTicketStatus.label('IN_PROGRESS'), 'In Progress');
      expect(SupportTicketStatus.label('OPEN'), 'Open');
      expect(SupportTicketStatus.label('ON_HOLD'), 'On Hold');
    });

    test('category codes read as words', () {
      expect(supportCodeLabel('VEHICLE_CONDITION'), 'Vehicle Condition');
      expect(supportCodeLabel(''), '');
    });
  });
  group('HelpSupportInfo', () {
    // The payload GET /api/driver/help-support returns, trimmed to three FAQs
    // and deliberately out of displayOrder.
    const payload = {
      'platformName': 'MyRide',
      'supportEmail': 'support@myride.example',
      'supportPhone': '9000000000',
      'whatsAppNumber': '7659938647',
      'faqs': [
        {
          '_id': '6ab115f5a89e1b2345678912',
          'question': 'How and when do I receive my earnings and payouts?',
          'answer': 'All cash collected from riders remains with you.',
          'category': 'EARNINGS',
          'displayOrder': 3,
        },
        {
          '_id': '6ab115f5a89e1b2345678910',
          'question': 'How do I register as a MyRide Driver Partner?',
          'answer': 'Download the MyRide Driver App and verify via OTP.',
          'category': 'ONBOARDING',
          'displayOrder': 1,
        },
        {
          '_id': '6ab115f5a89e1b2345678911',
          'question': 'What documents are required for driver verification?',
          'answer': 'Driving License, RC, Insurance, Aadhaar/PAN and a photo.',
          'category': 'DOCUMENTS',
          'displayOrder': 2,
        },
      ],
    };

    test('reads the contact channels', () {
      final info = HelpSupportInfo.fromJson(payload);

      expect(info.platformName, 'MyRide');
      expect(info.supportEmail, 'support@myride.example');
      expect(info.supportPhone, '9000000000');
      expect(info.whatsAppNumber, '7659938647');
      expect(info.hasAnyContact, isTrue);
    });

    test('orders the FAQs by displayOrder, not array order', () {
      final info = HelpSupportInfo.fromJson(payload);

      expect(
        info.faqs.map((faq) => faq.displayOrder),
        [1, 2, 3],
        reason: 'the payload arrives as 3, 1, 2',
      );
      expect(info.faqs.first.category, 'ONBOARDING');
      expect(info.categories, ['ONBOARDING', 'DOCUMENTS', 'EARNINGS']);
    });

    test('drops FAQs with no question and survives an empty payload', () {
      final info = HelpSupportInfo.fromJson(const {
        'faqs': [
          {'_id': 'x', 'question': '   ', 'answer': 'orphan'},
          {'_id': 'y', 'question': 'Real one', 'answer': 'yes'},
        ],
      });

      expect(info.faqs.map((faq) => faq.id), ['y']);
      expect(info.platformName, 'MyRide', reason: 'falls back to the brand');
      expect(info.hasAnyContact, isFalse);
    });

    test('reads displayOrder sent as a string', () {
      final faq = SupportFaq.fromJson(const {
        '_id': 'a',
        'question': 'Q',
        'answer': 'A',
        'category': 'rides',
        'displayOrder': '5',
      });

      expect(faq.displayOrder, 5);
      expect(faq.category, 'RIDES');
      expect(faq.categoryLabel, 'Rides');
    });

    test('search matches the question, the answer and the category', () {
      final faq = HelpSupportInfo.fromJson(payload).faqs.first;

      expect(faq.matches(''), isTrue);
      expect(faq.matches('register'), isTrue, reason: 'question');
      expect(faq.matches('OTP'), isTrue, reason: 'answer, case-insensitive');
      expect(faq.matches('onboarding'), isTrue, reason: 'category label');
      expect(faq.matches('insurance'), isFalse);
    });
  });
}
