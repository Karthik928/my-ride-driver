import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../models/support_models.dart';
import '../services/api_service.dart';
import '../widgets/support_ui.dart';
import '../widgets/ui.dart';
import 'create_support_ticket_screen.dart';
import 'support_categories_screen.dart';
import 'support_ticket_details_screen.dart';

/// The driver's own support tickets, newest first.
class SupportTicketsScreen extends StatefulWidget {
  const SupportTicketsScreen({super.key, this.previewTickets});

  /// Tickets to render instead of calling the API. Used by widget tests and
  /// the screen gallery; null in the real app.
  @visibleForTesting
  final List<SupportTicket>? previewTickets;

  @override
  State<SupportTicketsScreen> createState() => _SupportTicketsScreenState();
}

class _SupportTicketsScreenState extends State<SupportTicketsScreen> {
  static const _pageSize = 10;

  final ApiService _apiService = ApiService();
  final ScrollController _scroll = ScrollController();

  final List<SupportTicket> _tickets = [];

  /// null = "All"; otherwise one of [SupportTicketStatus].
  String? _statusFilter;

  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = false;
  int _page = 1;
  String? _error;

  @override
  void initState() {
    super.initState();

    final preview = widget.previewTickets;
    if (preview != null) {
      _tickets.addAll(preview);
      _isLoading = false;
      return;
    }

    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_hasMore || _isLoadingMore || _isLoading) return;
    if (!_scroll.hasClients) return;

    final position = _scroll.position;
    if (position.pixels >= position.maxScrollExtent - 240) {
      _loadMore();
    }
  }

  /// First page — also the pull-to-refresh and retry path.
  Future<void> _load() async {
    if (widget.previewTickets != null) return;

    setState(() {
      _isLoading = true;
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
      final page = await _apiService.getSupportTickets(
        token: token,
        page: 1,
        limit: _pageSize,
        status: _statusFilter,
      );

      if (!mounted) return;
      setState(() {
        _tickets
          ..clear()
          ..addAll(page.tickets);
        _page = page.page;
        _hasMore = page.hasMore;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = readableSupportError(error);
        _isLoading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_isLoadingMore || !_hasMore) return;

    final token = ApiService.authToken;
    if (token == null || token.isEmpty) return;

    setState(() => _isLoadingMore = true);

    try {
      final page = await _apiService.getSupportTickets(
        token: token,
        page: _page + 1,
        limit: _pageSize,
        status: _statusFilter,
      );

      if (!mounted) return;
      setState(() {
        // Ids can repeat if a ticket moved between pages while paging.
        final seen = _tickets.map((ticket) => ticket.id).toSet();
        _tickets.addAll(
          page.tickets.where((ticket) => !seen.contains(ticket.id)),
        );
        _page = page.page;
        _hasMore = page.hasMore;
        _isLoadingMore = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _isLoadingMore = false);
      _showMessage(readableSupportError(error));
    }
  }

  void _applyFilter(String? status) {
    if (_statusFilter == status) return;

    // What is already loaded stays on screen and is narrowed by
    // [_visibleTickets] straight away; _load replaces it once the filtered
    // first page arrives. Clearing here instead would blank the list on every
    // chip tap, including when the reload then fails.
    setState(() {
      _statusFilter = status;
      _hasMore = false;
      _page = 1;
    });
    _load();
  }

  /// The server may or may not honour the `status` query parameter, so what is
  /// shown is filtered again here.
  List<SupportTicket> get _visibleTickets {
    final status = _statusFilter;
    if (status == null) return _tickets;
    return _tickets.where((ticket) => ticket.status == status).toList();
  }

  Future<void> _openCreateFlow() async {
    final category = await Navigator.push<SupportCategory>(
      context,
      MaterialPageRoute(builder: (_) => const SupportCategoriesScreen()),
    );

    if (category == null || !mounted) return;

    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CreateSupportTicketScreen(category: category),
      ),
    );

    if (created == true && mounted) await _load();
  }

  Future<void> _openTicket(SupportTicket ticket) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SupportTicketDetailsScreen(
          ticketId: ticket.reference,
          initialTicket: ticket,
        ),
      ),
    );

    // A reply or a status change on the detail screen changes the row.
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final tickets = _visibleTickets;
    final showFab = !_isLoading && (_error == null) && tickets.isNotEmpty;

    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: const DriverAppBar(title: 'My Support Tickets', showBack: true),
      floatingActionButton: showFab
          ? FloatingActionButton.extended(
              onPressed: _openCreateFlow,
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.onPrimary,
              elevation: 0,
              icon: const Icon(Icons.add_rounded, size: 20),
              label: const Text(
                'New Ticket',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              ),
            )
          : null,
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _StatusFilterBar(selected: _statusFilter, onSelected: _applyFilter),

            if (_isLoading && _tickets.isNotEmpty)
              const LinearProgressIndicator(
                minHeight: 2,
                color: AppColors.primary,
                backgroundColor: AppColors.line,
              ),

            Expanded(
              child: RefreshIndicator(
                color: AppColors.primary,
                onRefresh: _load,
                child: _body(tickets),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(List<SupportTicket> tickets) {
    if (_isLoading && _tickets.isEmpty) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }

    if (_error != null && _tickets.isEmpty) {
      return StateMessageView(
        icon: Icons.wifi_off_rounded,
        title: 'Could not load your tickets',
        message: _error!,
        onRetry: _load,
      );
    }

    if (tickets.isEmpty) {
      final isFiltered = _statusFilter != null;

      return StateMessageView(
        icon: isFiltered
            ? Icons.filter_alt_off_rounded
            : Icons.confirmation_number_rounded,
        title: isFiltered ? 'No tickets in this status' : 'No support tickets',
        message: isFiltered
            ? 'Try a different status filter to see your other tickets.'
            : 'When something goes wrong on a ride or with a payment, '
                  'raise a ticket and our support team will follow it up here.',
        action: SizedBox(
          height: 48,
          child: ElevatedButton.icon(
            onPressed: _openCreateFlow,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.onPrimary,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 22),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.add_rounded, size: 19),
            label: const Text(
              'Create Support Ticket',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
            ),
          ),
        ),
      );
    }

    return ListView.separated(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 90),
      itemCount: tickets.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        if (index == tickets.length) return _listFooter();

        final ticket = tickets[index];
        return _TicketCard(ticket: ticket, onTap: () => _openTicket(ticket));
      },
    );
  }

  Widget _listFooter() {
    if (_isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Center(
          child: SizedBox(
            height: 22,
            width: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2.4,
              color: AppColors.primary,
            ),
          ),
        ),
      );
    }

    // Scrolling near the bottom loads the next page on its own; this is the
    // manual fallback for a short list that never triggers that.
    if (_hasMore) {
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Center(
          child: TextButton(
            onPressed: _loadMore,
            style: TextButton.styleFrom(foregroundColor: AppColors.primaryDark),
            child: const Text(
              'Load more',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
          ),
        ),
      );
    }

    return const SizedBox.shrink();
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
// Filter bar
// ─────────────────────────────────────────────────────────────────────────────

class _StatusFilterBar extends StatelessWidget {
  const _StatusFilterBar({required this.selected, required this.onSelected});

  final String? selected;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
        children: [
          _chip(label: 'All', value: null),
          for (final status in SupportTicketStatus.all)
            _chip(label: SupportTicketStatus.label(status), value: status),
        ],
      ),
    );
  }

  Widget _chip({required String label, required String? value}) {
    final isSelected = selected == value;

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => onSelected(value),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? AppColors.navy : AppColors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isSelected ? AppColors.navy : AppColors.line,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: isSelected ? AppColors.white : AppColors.muted,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Ticket card
// ─────────────────────────────────────────────────────────────────────────────

class _TicketCard extends StatelessWidget {
  const _TicketCard({required this.ticket, required this.onTap});

  final SupportTicket ticket;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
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
                Expanded(
                  child: SupportTicketReference(reference: ticket.reference),
                ),
                const SizedBox(width: 8),
                SupportStatusPill(status: ticket.status),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              ticket.subject,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.dark,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SupportPill(
                        label: supportCodeLabel(ticket.category),
                        color: AppColors.navyLight,
                        icon: Icons.sell_rounded,
                      ),
                      SupportPriorityPill(priority: ticket.priority),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  supportRelativeLabel(ticket.updatedAt ?? ticket.createdAt),
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
