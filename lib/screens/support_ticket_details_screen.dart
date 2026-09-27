import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../models/support_models.dart';
import '../core/api_exception.dart';
import '../services/api_service.dart';
import '../widgets/support_ui.dart';
import '../widgets/ui.dart';

/// One support ticket: its details, the conversation with support, and the
/// reply composer.
class SupportTicketDetailsScreen extends StatefulWidget {
  const SupportTicketDetailsScreen({
    super.key,
    required this.ticketId,
    this.initialTicket,
    this.previewTicket,
  });

  /// The ticket reference (`SUP-ABC123`) used in the URL.
  final String ticketId;

  /// Ticket already in hand — from the list row or straight after creation —
  /// rendered immediately while the full record (with messages) loads.
  final SupportTicket? initialTicket;

  /// Ticket to render instead of calling the API. Used by widget tests and
  /// the screen gallery; null in the real app.
  @visibleForTesting
  final SupportTicket? previewTicket;

  @override
  State<SupportTicketDetailsScreen> createState() =>
      _SupportTicketDetailsScreenState();
}

class _SupportTicketDetailsScreenState
    extends State<SupportTicketDetailsScreen> {
  final ApiService _apiService = ApiService();
  final TextEditingController _reply = TextEditingController();
  final ScrollController _scroll = ScrollController();

  SupportTicket? _ticket;
  bool _isLoading = true;
  bool _isSending = false;
  String? _error;

  @override
  void initState() {
    super.initState();

    final preview = widget.previewTicket;
    if (preview != null) {
      _ticket = preview;
      _isLoading = false;
      return;
    }

    _ticket = widget.initialTicket;
    _load();
  }

  @override
  void dispose() {
    _reply.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (widget.previewTicket != null) return;

    setState(() {
      // Keep whatever is already on screen visible while refreshing; only a
      // cold open shows the spinner.
      _isLoading = _ticket == null;
      _error = null;
    });

    final token = ApiService.authToken;
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = 'Your session has expired. Please log in again.';
      });
      return;
    }

    try {
      final ticket = await _apiService.getSupportTicket(
        token: token,
        ticketId: widget.ticketId,
      );
      if (!mounted) return;
      setState(() {
        _ticket = ticket;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        // A refresh failure on a ticket that is already on screen becomes a
        // snack bar instead of wiping the content away.
        if (_ticket == null) {
          _error = readableSupportError(error);
        } else {
          _showMessage(readableSupportError(error));
        }
      });
    }
  }

  Future<void> _send() async {
    if (_isSending) return;

    final message = _reply.text.trim();
    // Whitespace-only replies are not messages.
    if (message.isEmpty) return;

    final ticket = _ticket;
    if (ticket != null && !ticket.canReply) return;

    final token = ApiService.authToken;
    if (token == null || token.isEmpty) {
      _showMessage('Your session has expired. Please log in again.');
      return;
    }

    setState(() => _isSending = true);

    try {
      await _apiService.addSupportTicketMessage(
        token: token,
        ticketId: widget.ticketId,
        message: message,
      );

      if (!mounted) return;
      _reply.clear();

      // The POST response only echoes the ticket header, so the thread is
      // re-read to pick up the stored message with its server timestamp.
      await _load();
      if (!mounted) return;
      _scrollToLatest();
    } on ApiException catch (error) {
      _showMessage(error.message);
    } catch (error) {
      debugPrint('Support reply failed: $error');
      _showMessage(readableSupportError(error));
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  void _scrollToLatest() {
    if (!_scroll.hasClients) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final ticket = _ticket;

    return Scaffold(
      backgroundColor: AppColors.white,
      // The composer is pinned to the bottom, so the scaffold must resize when
      // the keyboard opens rather than let it cover the field.
      resizeToAvoidBottomInset: true,
      appBar: DriverAppBar(
        title: ticket?.reference.isNotEmpty == true
            ? ticket!.reference
            : 'Support Ticket',
        showBack: true,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _isLoading ? null : _load,
            icon: const Icon(
              Icons.refresh_rounded,
              size: 22,
              color: AppColors.dark,
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: RefreshIndicator(
                color: AppColors.primary,
                onRefresh: _load,
                child: _body(),
              ),
            ),
            if (ticket != null) _composer(ticket),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_isLoading && _ticket == null) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }

    if (_error != null && _ticket == null) {
      return StateMessageView(
        icon: Icons.wifi_off_rounded,
        title: 'Could not load this ticket',
        message: _error!,
        onRetry: _load,
      );
    }

    final ticket = _ticket;
    if (ticket == null) {
      return StateMessageView(
        icon: Icons.confirmation_number_rounded,
        title: 'Ticket not found',
        message: 'This support ticket is no longer available.',
        onRetry: _load,
      );
    }

    return ListView(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      children: [
        _TicketSummaryCard(ticket: ticket),

        if (ticket.resolution.isNotEmpty) ...[
          const SizedBox(height: 14),
          _ResolutionCard(resolution: ticket.resolution),
        ],

        const SizedBox(height: 22),

        Row(
          children: [
            const Text(
              'Conversation',
              style: TextStyle(
                color: AppColors.dark,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 8),
            if (_isLoading)
              const SizedBox(
                height: 14,
                width: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.primary,
                ),
              ),
          ],
        ),

        const SizedBox(height: 14),

        if (ticket.messages.isEmpty)
          const _NoMessagesYet()
        else
          // Oldest first — the thread reads top to bottom.
          for (final message in _chronological(ticket.messages)) ...[
            _MessageBubble(message: message),
            const SizedBox(height: 12),
          ],
      ],
    );
  }

  /// Sorts by timestamp, leaving messages without one in the order the API
  /// sent them.
  static List<SupportMessage> _chronological(List<SupportMessage> messages) {
    final sorted = [...messages];
    sorted.sort((a, b) {
      final left = a.createdAt;
      final right = b.createdAt;
      if (left == null || right == null) return 0;
      return left.compareTo(right);
    });
    return sorted;
  }

  Widget _composer(SupportTicket ticket) {
    if (!ticket.canReply) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
        decoration: const BoxDecoration(
          color: AppColors.grey,
          border: Border(top: BorderSide(color: AppColors.line)),
        ),
        child: Row(
          children: [
            const Icon(Icons.lock_rounded, size: 18, color: AppColors.muted),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'This ticket is closed, so replies are turned off. '
                'Raise a new ticket if you still need help.',
                style: TextStyle(
                  color: AppColors.muted,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
      decoration: const BoxDecoration(
        color: AppColors.white,
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Container(
              constraints: const BoxConstraints(maxHeight: 120),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: AppColors.grey,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AppColors.line),
              ),
              child: TextField(
                controller: _reply,
                enabled: !_isSending,
                minLines: 1,
                maxLines: 4,
                maxLength: 1000,
                textCapitalization: TextCapitalization.sentences,
                style: const TextStyle(
                  color: AppColors.dark,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
                decoration: const InputDecoration(
                  hintText: 'Write a reply...',
                  hintStyle: TextStyle(color: AppColors.hint, fontSize: 14),
                  isDense: true,
                  filled: false,
                  counterText: '',
                  contentPadding: EdgeInsets.symmetric(vertical: 12),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
                // Rebuilds so the send button enables the moment there is
                // something other than whitespace to send.
                onChanged: (_) => setState(() {}),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _SendButton(
            isSending: _isSending,
            onTap: _reply.text.trim().isEmpty ? null : _send,
          ),
        ],
      ),
    );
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
}

// ─────────────────────────────────────────────────────────────────────────────
// Summary
// ─────────────────────────────────────────────────────────────────────────────

class _TicketSummaryCard extends StatelessWidget {
  const _TicketSummaryCard({required this.ticket});

  final SupportTicket ticket;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SupportTicketReference(reference: ticket.reference),
              const Spacer(),
              SupportStatusPill(status: ticket.status),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            ticket.subject,
            style: const TextStyle(
              color: AppColors.dark,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              height: 1.3,
            ),
          ),
          if (ticket.description.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              ticket.description,
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 13.5,
                fontWeight: FontWeight.w400,
                height: 1.45,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SupportPill(
                label: supportCodeLabel(ticket.category),
                color: AppColors.navyLight,
                icon: Icons.sell_rounded,
              ),
              SupportPriorityPill(priority: ticket.priority),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, color: AppColors.line),
          const SizedBox(height: 12),
          _SummaryRow(
            icon: Icons.schedule_rounded,
            label: 'Created',
            value: supportDateTimeLabel(ticket.createdAt),
          ),
          const SizedBox(height: 8),
          _SummaryRow(
            icon: Icons.update_rounded,
            label: 'Last updated',
            value: supportDateTimeLabel(ticket.updatedAt),
          ),
          if (ticket.rideId.isNotEmpty) ...[
            const SizedBox(height: 8),
            _SummaryRow(
              icon: Icons.local_taxi_rounded,
              label: 'Related ride',
              value: ticket.rideLabel.isEmpty
                  ? ticket.rideId
                  : ticket.rideLabel,
            ),
          ],
        ],
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: AppColors.muted),
        const SizedBox(width: 10),
        Text(
          label,
          style: const TextStyle(
            color: AppColors.muted,
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(
              color: AppColors.dark,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _ResolutionCard extends StatelessWidget {
  const _ResolutionCard({required this.resolution});

  final String resolution;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.green.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.green.withValues(alpha: .3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.task_alt_rounded,
                size: 17,
                color: AppColors.green,
              ),
              const SizedBox(width: 8),
              const Text(
                'Resolution',
                style: TextStyle(
                  color: AppColors.green,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            resolution,
            style: const TextStyle(
              color: AppColors.dark,
              fontSize: 13,
              fontWeight: FontWeight.w400,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Conversation
// ─────────────────────────────────────────────────────────────────────────────

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message});

  final SupportMessage message;

  @override
  Widget build(BuildContext context) {
    final isDriver = message.isFromDriver;

    return Row(
      mainAxisAlignment: isDriver
          ? MainAxisAlignment.end
          : MainAxisAlignment.start,
      children: [
        Flexible(
          child: Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * .78,
            ),
            padding: const EdgeInsets.fromLTRB(14, 11, 14, 10),
            decoration: BoxDecoration(
              color: isDriver ? AppColors.primaryLight : AppColors.grey,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(14),
                topRight: const Radius.circular(14),
                bottomLeft: Radius.circular(isDriver ? 14 : 4),
                bottomRight: Radius.circular(isDriver ? 4 : 14),
              ),
              border: Border.all(
                color: isDriver
                    ? AppColors.primary.withValues(alpha: .35)
                    : AppColors.line,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isDriver
                          ? Icons.person_rounded
                          : Icons.support_agent_rounded,
                      size: 14,
                      color: isDriver ? AppColors.primaryDark : AppColors.navy,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isDriver
                          ? 'You'
                          : (message.senderName.isEmpty
                                ? 'Support'
                                : message.senderName),
                      style: TextStyle(
                        color: isDriver
                            ? AppColors.primaryDark
                            : AppColors.navy,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  message.message,
                  style: const TextStyle(
                    color: AppColors.dark,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w400,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  supportDateTimeLabel(message.createdAt),
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _NoMessagesYet extends StatelessWidget {
  const _NoMessagesYet();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      decoration: BoxDecoration(
        color: AppColors.grey,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: const Column(
        children: [
          Icon(Icons.forum_rounded, size: 26, color: AppColors.hint),
          SizedBox(height: 10),
          Text(
            'No replies yet',
            style: TextStyle(
              color: AppColors.dark,
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(height: 4),
          Text(
            'Support will reply here. You can add more details any time.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 12.5,
              fontWeight: FontWeight.w400,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({required this.isSending, required this.onTap});

  final bool isSending;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isEnabled = onTap != null && !isSending;

    return SizedBox(
      height: 46,
      width: 46,
      child: Material(
        color: isEnabled
            ? AppColors.primary
            : AppColors.primary.withValues(alpha: .4),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: isEnabled ? onTap : null,
          child: Center(
            child: isSending
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: AppColors.onPrimary,
                    ),
                  )
                : const Icon(
                    Icons.send_rounded,
                    size: 20,
                    color: AppColors.onPrimary,
                  ),
          ),
        ),
      ),
    );
  }
}
