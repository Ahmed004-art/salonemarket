import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../../core/widgets/user_avatar.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/salone_cards.dart';
import '../data/support_repository.dart';

SaloneBadgeTone supportStatusTone(String status) => switch (status) {
      'open' => SaloneBadgeTone.warning,
      'under_review' => SaloneBadgeTone.info,
      'resolved' => SaloneBadgeTone.success,
      _ => SaloneBadgeTone.neutral,
    };

final _dateFmt = DateFormat('d MMM yyyy, h:mm a');

/// Card showing one support request and, when present, the team's reply.
class SupportTicketCard extends StatelessWidget {
  const SupportTicketCard({
    super.key,
    required this.ticket,
    this.onTap,
    this.showCustomer = false,
  });

  final SupportTicket ticket;
  final VoidCallback? onTap;
  final bool showCustomer;

  @override
  Widget build(BuildContext context) {
    return SaloneCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  ticket.typeLabel,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: SaloneColors.primary,
                  ),
                ),
              ),
              SaloneStatusBadge(label: ticket.statusLabel, tone: supportStatusTone(ticket.status)),
            ],
          ),
          if (showCustomer) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                UserAvatar(name: ticket.customerName, imageUrl: ticket.customerAvatarUrl, size: 32),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    (ticket.customerName ?? '').isEmpty ? 'Customer' : ticket.customerName!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 6),
          Text(
            ticket.subject,
            style: GoogleFonts.manrope(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            ticket.message,
            maxLines: showCustomer ? 3 : 4,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(fontSize: 13, height: 1.45, color: SaloneColors.textSecondary),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              _meta(Icons.schedule_rounded, _dateFmt.format(ticket.createdAt)),
              if (ticket.customerOrderId != null)
                _meta(Icons.receipt_long_outlined, 'Order ${ticket.shortOrderNumber}'),
              if (showCustomer && (ticket.customerPhone ?? '').isNotEmpty)
                _meta(Icons.phone_outlined, ticket.customerPhone!),
            ],
          ),
          if ((ticket.adminResponse ?? '').isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: SaloneColors.primaryTint,
                borderRadius: BorderRadius.circular(AppRadius.large),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.support_agent_rounded, size: 16, color: SaloneColors.primary),
                      const SizedBox(width: 6),
                      Text(
                        'SaloneMarket Support',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: SaloneColors.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    ticket.adminResponse!,
                    style: GoogleFonts.inter(fontSize: 13, height: 1.45, color: SaloneColors.textPrimary),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _meta(IconData icon, String text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: SaloneColors.textSecondary),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(fontSize: 11.5, color: SaloneColors.textSecondary),
            ),
          ),
        ],
      );
}
