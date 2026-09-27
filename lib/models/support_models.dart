// Driver support-ticket models.
//
// The support endpoints wrap everything in `data` — a list for single objects
// too — so these factories only ever see one already-unwrapped object.

/// Ticket statuses the backend can return.
class SupportTicketStatus {
  const SupportTicketStatus._();

  static const open = 'OPEN';
  static const inProgress = 'IN_PROGRESS';
  static const resolved = 'RESOLVED';
  static const closed = 'CLOSED';

  /// The order the filter chips are shown in.
  static const all = [open, inProgress, resolved, closed];

  static String label(String status) {
    switch (status.toUpperCase()) {
      case open:
        return 'Open';
      case inProgress:
        return 'In Progress';
      case resolved:
        return 'Resolved';
      case closed:
        return 'Closed';
      default:
        return _titleCase(status);
    }
  }
}

/// Priorities the backend can return. Kept as plain strings — the API is free
/// to add new ones, and an unknown value still renders via [label].
class SupportTicketPriority {
  const SupportTicketPriority._();

  static const low = 'LOW';
  static const medium = 'MEDIUM';
  static const high = 'HIGH';
  static const urgent = 'URGENT';

  static String label(String priority) => _titleCase(priority);
}

/// Label for a raw backend code — a category code, most often, which the
/// ticket endpoints return instead of the category's display name.
String supportCodeLabel(String code) => _titleCase(code);

/// Turns `IN_PROGRESS` / `DRIVER_BEHAVIOR` into `In Progress` / `Driver
/// Behavior`, so an unrecognised code from the API still reads like a label.
String _titleCase(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return '';

  return value
      .split(RegExp(r'[_\s]+'))
      .where((word) => word.isNotEmpty)
      .map(
        (word) =>
            word[0].toUpperCase() +
            (word.length > 1 ? word.substring(1).toLowerCase() : ''),
      )
      .join(' ');
}

/// One row of GET /api/drivers/support-categories.
class SupportCategory {
  final String id;
  final String name;
  final String code;
  final String description;
  final String applicableTo;
  final String defaultPriority;
  final bool isActive;

  const SupportCategory({
    required this.id,
    required this.name,
    required this.code,
    this.description = '',
    this.applicableTo = '',
    this.defaultPriority = '',
    this.isActive = true,
  });

  factory SupportCategory.fromJson(Map<String, dynamic> json) {
    final code = json['code']?.toString().trim() ?? '';
    return SupportCategory(
      id: json['_id']?.toString() ?? '',
      // A category with no name would render as a blank row; the code is the
      // only other thing guaranteed to be human-readable.
      name: json['name']?.toString().trim().isNotEmpty == true
          ? json['name'].toString().trim()
          : _titleCase(code),
      code: code,
      description: json['description']?.toString().trim() ?? '',
      applicableTo: json['applicableTo']?.toString() ?? '',
      defaultPriority: json['defaultPriority']?.toString() ?? '',
      isActive: json['isActive'] != false,
    );
  }
}

/// One entry of a ticket's `messages` array.
class SupportMessage {
  final String id;
  final String senderType;
  final String senderName;
  final String message;
  final DateTime? createdAt;

  const SupportMessage({
    required this.id,
    required this.senderType,
    required this.senderName,
    required this.message,
    this.createdAt,
  });

  factory SupportMessage.fromJson(Map<String, dynamic> json) {
    return SupportMessage(
      id: json['_id']?.toString() ?? '',
      senderType: json['senderType']?.toString().toUpperCase() ?? '',
      senderName: json['senderName']?.toString().trim() ?? '',
      message: json['message']?.toString() ?? '',
      createdAt: DateTime.tryParse(
        json['createdAt']?.toString() ?? '',
      )?.toLocal(),
    );
  }

  /// Anything that is not an admin reply is shown as the driver's own message,
  /// so an unexpected sender type never lands on the support side of the
  /// thread.
  bool get isFromDriver => senderType != 'ADMIN';
}

/// A driver support ticket.
class SupportTicket {
  final String id;
  final String ticketId;
  final String category;
  final String subject;
  final String description;
  final String priority;
  final String status;
  final String resolution;

  /// Id of the related ride, when one was attached.
  final String rideId;

  /// Human-readable ride reference, only present when the API populates
  /// `rideId` with the ride object instead of its id.
  final String rideLabel;

  final List<SupportMessage> messages;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const SupportTicket({
    required this.id,
    required this.ticketId,
    required this.category,
    required this.subject,
    this.description = '',
    this.priority = '',
    this.status = SupportTicketStatus.open,
    this.resolution = '',
    this.rideId = '',
    this.rideLabel = '',
    this.messages = const [],
    this.createdAt,
    this.updatedAt,
  });

  factory SupportTicket.fromJson(Map<String, dynamic> json) {
    final rawMessages = json['messages'];

    final ride = json['rideId'] ?? json['ride'];
    final rideMap = ride is Map ? Map<String, dynamic>.from(ride) : null;

    return SupportTicket(
      id: json['_id']?.toString() ?? '',
      ticketId: json['ticketId']?.toString() ?? '',
      category: json['category']?.toString() ?? '',
      subject: json['subject']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      priority: json['priority']?.toString().toUpperCase() ?? '',
      status:
          json['status']?.toString().toUpperCase() ?? SupportTicketStatus.open,
      resolution: json['resolution']?.toString().trim() ?? '',
      rideId: rideMap != null
          ? rideMap['_id']?.toString() ?? ''
          : ride?.toString() ?? '',
      rideLabel: rideMap?['customRideId']?.toString() ?? '',
      messages: rawMessages is List
          ? rawMessages
                .whereType<Map>()
                .map(
                  (item) =>
                      SupportMessage.fromJson(Map<String, dynamic>.from(item)),
                )
                .toList()
          : const [],
      createdAt: DateTime.tryParse(
        json['createdAt']?.toString() ?? '',
      )?.toLocal(),
      updatedAt: DateTime.tryParse(
        json['updatedAt']?.toString() ?? '',
      )?.toLocal(),
    );
  }

  /// A closed ticket is read-only — support has signed off on it and new
  /// messages would go nowhere.
  bool get isClosed => status == SupportTicketStatus.closed;

  bool get canReply => !isClosed;

  /// What to show as the ticket reference. Falls back to the Mongo id only if
  /// the API somehow omitted the friendly `SUP-` code.
  String get reference => ticketId.isNotEmpty ? ticketId : id;
}

/// One page of GET /api/drivers/support-tickets.
///
/// The backend may or may not send a `pagination` object; without one the page
/// is treated as the complete list, which is what [hasMore] reports.
class SupportTicketPage {
  final List<SupportTicket> tickets;
  final int page;
  final int limit;
  final int total;
  final int totalPages;

  const SupportTicketPage({
    required this.tickets,
    required this.page,
    required this.limit,
    required this.total,
    required this.totalPages,
  });

  factory SupportTicketPage.fromJson(
    Map<String, dynamic> body, {
    int requestedPage = 1,
  }) {
    final data = body['data'];
    final tickets = data is List
        ? data
              .whereType<Map>()
              .map(
                (item) =>
                    SupportTicket.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList()
        : <SupportTicket>[];

    final raw = body['pagination'];
    if (raw is! Map) {
      // No pagination support on the server: everything that exists is here.
      return SupportTicketPage(
        tickets: tickets,
        page: 1,
        limit: tickets.length,
        total: tickets.length,
        totalPages: 1,
      );
    }

    final pagination = Map<String, dynamic>.from(raw);
    final page = _toInt(pagination['page']) ?? requestedPage;
    final limit = _toInt(pagination['limit']) ?? tickets.length;
    final total = _toInt(pagination['total']) ?? tickets.length;
    final totalPages =
        _toInt(pagination['totalPages']) ??
        (limit > 0 ? (total / limit).ceil() : 1);

    return SupportTicketPage(
      tickets: tickets,
      page: page,
      limit: limit,
      total: total,
      totalPages: totalPages < 1 ? 1 : totalPages,
    );
  }

  bool get hasMore => page < totalPages;

  static int? _toInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Help & support (GET /api/driver/help-support)
// ─────────────────────────────────────────────────────────────────────────────

/// One entry of the `faqs` array on the help-and-support payload.
class SupportFaq {
  final String id;
  final String question;
  final String answer;

  /// Backend code — `ONBOARDING`, `EARNINGS`, … Rendered through
  /// [categoryLabel], so a category the app has never seen still reads well.
  final String category;

  /// Sort key from the backend; the list is ordered by it.
  final int displayOrder;

  const SupportFaq({
    required this.id,
    required this.question,
    required this.answer,
    this.category = '',
    this.displayOrder = 0,
  });

  factory SupportFaq.fromJson(Map<String, dynamic> json) {
    return SupportFaq(
      id: json['_id']?.toString() ?? '',
      question: json['question']?.toString().trim() ?? '',
      answer: json['answer']?.toString().trim() ?? '',
      category: json['category']?.toString().trim().toUpperCase() ?? '',
      displayOrder: _asInt(json['displayOrder']) ?? 0,
    );
  }

  String get categoryLabel => _titleCase(category);

  /// Whether this FAQ matches a free-text search. Both the question and the
  /// answer are searched — drivers type what happened, not the heading.
  bool matches(String query) {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return true;

    return question.toLowerCase().contains(needle) ||
        answer.toLowerCase().contains(needle) ||
        categoryLabel.toLowerCase().contains(needle);
  }
}

/// The `data` object of GET /api/driver/help-support: the contact channels
/// plus the FAQ list.
class HelpSupportInfo {
  final String platformName;
  final String supportEmail;
  final String supportPhone;
  final String whatsAppNumber;
  final List<SupportFaq> faqs;

  const HelpSupportInfo({
    this.platformName = 'MyRide',
    this.supportEmail = '',
    this.supportPhone = '',
    this.whatsAppNumber = '',
    this.faqs = const [],
  });

  factory HelpSupportInfo.fromJson(Map<String, dynamic> json) {
    final rawFaqs = json['faqs'];

    final faqs = rawFaqs is List
        ? rawFaqs
              .whereType<Map>()
              .map(
                (item) => SupportFaq.fromJson(Map<String, dynamic>.from(item)),
              )
              // A FAQ with no question would render as a blank row.
              .where((faq) => faq.question.isNotEmpty)
              .toList()
        : <SupportFaq>[];

    // The backend sends displayOrder for exactly this reason; don't trust the
    // array order it happened to arrive in.
    faqs.sort((a, b) => a.displayOrder.compareTo(b.displayOrder));

    final name = json['platformName']?.toString().trim() ?? '';

    return HelpSupportInfo(
      platformName: name.isEmpty ? 'MyRide' : name,
      supportEmail: json['supportEmail']?.toString().trim() ?? '',
      supportPhone: json['supportPhone']?.toString().trim() ?? '',
      whatsAppNumber: json['whatsAppNumber']?.toString().trim() ?? '',
      faqs: faqs,
    );
  }

  bool get hasEmail => supportEmail.isNotEmpty;
  bool get hasPhone => supportPhone.isNotEmpty;
  bool get hasWhatsApp => whatsAppNumber.isNotEmpty;
  bool get hasAnyContact => hasEmail || hasPhone || hasWhatsApp;

  /// Category codes in the order their first FAQ appears, so the filter chips
  /// follow the backend's own ordering.
  List<String> get categories {
    final seen = <String>[];
    for (final faq in faqs) {
      if (faq.category.isEmpty || seen.contains(faq.category)) continue;
      seen.add(faq.category);
    }
    return seen;
  }
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}
