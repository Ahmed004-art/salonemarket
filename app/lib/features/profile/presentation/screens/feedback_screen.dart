import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_states.dart';
import '../../../support/data/support_repository.dart';

/// Contact support: report a problem, request a refund, or send feedback.
/// Requests are saved to the backend and answered by the admin team in-app.
class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({
    super.key,
    this.initialOrderId,
    this.repository,
  });

  final String? initialOrderId;
  final SupportRepository? repository;

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  late final SupportRepository _repo = widget.repository ?? SupportRepository();
  final _formKey = GlobalKey<FormState>();
  final _subjectController = TextEditingController();
  final _messageController = TextEditingController();

  String _type = 'general_feedback';
  String? _orderId;
  List<OrderReference> _orders = const [];
  bool _loadingOrders = true;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _orderId = widget.initialOrderId;
    if (widget.initialOrderId != null) _type = 'delivery_complaint';
    _loadOrders();
  }

  Future<void> _loadOrders() async {
    try {
      final orders = await _repo.myRecentOrders();
      if (!mounted) return;
      setState(() {
        _orders = orders;
        // Keep a pre-selected order only if it belongs to this customer.
        if (_orderId != null && !orders.any((o) => o.id == _orderId)) _orderId = null;
        _loadingOrders = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingOrders = false);
    }
  }

  @override
  void dispose() {
    _subjectController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_type == 'refund_request' && _orderId == null) {
      SaloneToast.show(context, 'Please choose the order this refund is for.', isError: true);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _isSubmitting = true);
    try {
      await _repo.createTicket(
        type: _type,
        subject: _subjectController.text.trim(),
        message: _messageController.text.trim(),
        customerOrderId: _orderId,
      );
      if (!mounted) return;
      SaloneToast.show(context, 'Request sent. We will reply here in the app.', isSuccess: true);
      context.pushReplacement(Routes.supportRequests);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      final msg = e is StateError
          ? e.message
          : (e is PostgrestException
              ? 'Could not send your request. Please try again.'
              : 'No internet connection. Please try again.');
      SaloneToast.show(context, msg, isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Contact Support'),
        actions: [
          TextButton.icon(
            onPressed: () => context.push(Routes.supportRequests),
            icon: const Icon(Icons.inbox_outlined, size: 18),
            label: const Text('My requests'),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: [
            Text(
              'What do you need help with?',
              style: GoogleFonts.manrope(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: SupportTicket.typeLabels.entries.map((e) {
                final selected = _type == e.key;
                return ChoiceChip(
                  label: Text(e.value),
                  selected: selected,
                  showCheckmark: false,
                  labelStyle: GoogleFonts.inter(
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : SaloneColors.textPrimary,
                  ),
                  onSelected: (_) => setState(() => _type = e.key),
                );
              }).toList(),
            ),
            const SizedBox(height: AppSpacing.lg),
            DropdownButtonFormField<String?>(
              initialValue: _orderId,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: _type == 'refund_request' ? 'Order (required)' : 'Related order (optional)',
                prefixIcon: const Icon(Icons.receipt_long_outlined),
                helperText: _loadingOrders
                    ? 'Loading your orders...'
                    : (_orders.isEmpty ? 'You have no orders yet.' : null),
              ),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('No specific order')),
                ..._orders.map(
                  (o) => DropdownMenuItem<String?>(
                    value: o.id,
                    child: Text(o.label, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
              onChanged: (v) => setState(() => _orderId = v),
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _subjectController,
              textCapitalization: TextCapitalization.sentences,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'Subject',
                prefixIcon: Icon(Icons.short_text_rounded),
              ),
              validator: (v) =>
                  (v == null || v.trim().length < 4) ? 'Please add a short subject.' : null,
            ),
            const SizedBox(height: AppSpacing.sm),
            TextFormField(
              controller: _messageController,
              textCapitalization: TextCapitalization.sentences,
              maxLines: 6,
              maxLength: 2000,
              decoration: const InputDecoration(
                labelText: 'Describe the problem',
                alignLabelWithHint: true,
                hintText: 'Include what happened, when, and what you would like us to do.',
              ),
              validator: (v) => (v == null || v.trim().length < 15)
                  ? 'Please give a few more details (at least 15 characters).'
                  : null,
            ),
            const SizedBox(height: AppSpacing.sm),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: SaloneColors.primaryTint,
                borderRadius: BorderRadius.circular(AppRadius.large),
              ),
              child: Row(
                children: [
                  const Icon(Icons.lock_outline_rounded, size: 18, color: SaloneColors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Never share your Mobile Money PIN. SaloneMarket staff will never ask for it.',
                      style: GoogleFonts.inter(fontSize: 12.5, color: SaloneColors.primaryDark),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            SizedBox(
              height: 54,
              child: ElevatedButton.icon(
                onPressed: _isSubmitting ? null : _submit,
                icon: _isSubmitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.send_rounded, size: 19),
                label: Text(_isSubmitting ? 'Sending...' : 'Send Request'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
