import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/salone_states.dart';
import '../data/support_repository.dart';
import 'support_widgets.dart';

/// Customer view of their own support requests and the team's replies.
class SupportRequestsScreen extends StatefulWidget {
  const SupportRequestsScreen({super.key, this.repository});

  final SupportRepository? repository;

  @override
  State<SupportRequestsScreen> createState() => _SupportRequestsScreenState();
}

class _SupportRequestsScreenState extends State<SupportRequestsScreen> {
  late final SupportRepository _repo = widget.repository ?? SupportRepository();
  List<SupportTicket> _tickets = const [];
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final tickets = await _repo.myTickets();
      if (!mounted) return;
      setState(() {
        _tickets = tickets;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('My Support Requests')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await context.push(Routes.feedback);
          if (mounted) _load();
        },
        icon: const Icon(Icons.add_comment_outlined),
        label: const Text('New request'),
      ),
      body: _loading && _tickets.isEmpty
          ? const SaloneListSkeleton(itemCount: 4)
          : _failed
              ? SaloneErrorState(
                  title: 'Could not load your requests',
                  error: 'Check your internet connection and try again.',
                  onRetry: _load,
                )
              : _tickets.isEmpty
                  ? SaloneEmptyState(
                      icon: Icons.support_agent_outlined,
                      title: 'No support requests',
                      message: 'If something goes wrong with an order or payment, send us a request and we will reply here.',
                      actionLabel: 'Contact Support',
                      onAction: () => context.push(Routes.feedback),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(
                            AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, 96),
                        itemCount: _tickets.length,
                        separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.md),
                        itemBuilder: (_, i) => SupportTicketCard(ticket: _tickets[i]),
                      ),
                    ),
    );
  }
}
