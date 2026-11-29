import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/salone_states.dart';
import '../data/support_repository.dart';
import 'support_widgets.dart';

/// Admin inbox for customer support requests: filter, read, reply, resolve.
class AdminSupportScreen extends StatefulWidget {
  const AdminSupportScreen({super.key, this.repository});

  final SupportRepository? repository;

  @override
  State<AdminSupportScreen> createState() => _AdminSupportScreenState();
}

class _AdminSupportScreenState extends State<AdminSupportScreen> {
  late final SupportRepository _repo = widget.repository ?? SupportRepository();
  String _filter = 'open';
  List<SupportTicket> _tickets = const [];
  bool _loading = true;
  String? _error;

  static const _filters = {
    'open': 'Open',
    'under_review': 'In review',
    'resolved': 'Resolved',
    'closed': 'Closed',
    'all': 'All',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _repo.allTickets(status: _filter);
      if (!mounted) return;
      setState(() {
        _tickets = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load support requests.';
      });
    }
  }

  Future<void> _openTicket(SupportTicket t) async {
    final responseCtrl = TextEditingController(text: t.adminResponse ?? '');
    var status = t.status == 'open' ? 'under_review' : t.status;
    var saving = false;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            0,
            AppSpacing.lg,
            MediaQuery.viewInsetsOf(ctx).bottom + AppSpacing.lg,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SupportTicketCard(ticket: t, showCustomer: true),
                const SizedBox(height: AppSpacing.lg),
                Text('Status', style: GoogleFonts.manrope(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: SupportTicket.statusLabels.entries.map((e) {
                    final selected = status == e.key;
                    return ChoiceChip(
                      label: Text(e.value),
                      selected: selected,
                      showCheckmark: false,
                      labelStyle: GoogleFonts.inter(
                        fontWeight: FontWeight.w600,
                        color: selected ? Colors.white : SaloneColors.textPrimary,
                      ),
                      onSelected: (_) => setSheet(() => status = e.key),
                    );
                  }).toList(),
                ),
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: responseCtrl,
                  maxLines: 5,
                  maxLength: 2000,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Reply to customer',
                    alignLabelWithHint: true,
                    hintText: 'The customer sees this reply in My Support Requests.',
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                ElevatedButton(
                  onPressed: saving
                      ? null
                      : () async {
                          setSheet(() => saving = true);
                          try {
                            await _repo.respond(
                              ticketId: t.id,
                              status: status,
                              response: responseCtrl.text.trim().isEmpty
                                  ? null
                                  : responseCtrl.text.trim(),
                            );
                            if (ctx.mounted) Navigator.pop(ctx, true);
                          } catch (_) {
                            setSheet(() => saving = false);
                            if (ctx.mounted) {
                              SaloneToast.show(ctx, 'Could not save. Please try again.', isError: true);
                            }
                          }
                        },
                  child: Text(saving ? 'Saving...' : 'Save'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    responseCtrl.dispose();
    if (saved == true && mounted) {
      SaloneToast.show(context, 'Request updated', isSuccess: true);
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Support Inbox')),
      body: Column(
        children: [
          Container(
            color: SaloneColors.surface,
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 8),
              children: _filters.entries.map((e) {
                final selected = _filter == e.key;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(e.value),
                    selected: selected,
                    showCheckmark: false,
                    labelStyle: GoogleFonts.inter(
                      fontWeight: FontWeight.w600,
                      color: selected ? Colors.white : SaloneColors.textPrimary,
                    ),
                    onSelected: (_) {
                      setState(() => _filter = e.key);
                      _load();
                    },
                  ),
                );
              }).toList(),
            ),
          ),
          Expanded(
            child: _loading && _tickets.isEmpty
                ? const SaloneListSkeleton(itemCount: 5)
                : _error != null
                    ? SaloneErrorState(title: _error!, error: 'Check your connection.', onRetry: _load)
                    : _tickets.isEmpty
                        ? const SaloneEmptyState(
                            icon: Icons.inbox_outlined,
                            title: 'Nothing here',
                            message: 'No support requests with this status.',
                          )
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: ListView.separated(
                              padding: const EdgeInsets.all(AppSpacing.lg),
                              itemCount: _tickets.length,
                              separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.md),
                              itemBuilder: (_, i) => SupportTicketCard(
                                ticket: _tickets[i],
                                showCustomer: true,
                                onTap: () => _openTicket(_tickets[i]),
                              ),
                            ),
                          ),
          ),
        ],
      ),
    );
  }
}
