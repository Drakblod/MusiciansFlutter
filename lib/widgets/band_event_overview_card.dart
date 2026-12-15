import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../models/band_event.dart';
import '../theme/app_theme.dart';
import '../utils/band_event_presentation.dart';
import '../utils/band_event_schedule.dart';
import '../utils/date_parser.dart';

class BandEventOverviewCard extends StatelessWidget {
  const BandEventOverviewCard({
    super.key,
    required this.event,
    this.bandName,
    this.trailing,
    this.legacyRoleOrInstrument,
    this.legacyAddressLink,
    this.legacyDescription,
  });

  final BandEvent event;
  final String? bandName;
  final Widget? trailing;
  final String? legacyRoleOrInstrument;
  final Widget? legacyAddressLink;
  final Widget? legacyDescription;

  @override
  Widget build(BuildContext context) {
    final name = bandName?.trim();
    final hasSchedule = event.rehearsals.isNotEmpty;
    final type = hasSchedule
        ? null
        : bandEventSpecificTypeLabel(event.eventType);
    final date = formatBandEventRsvpDate(event);
    final venueAddress = !event.isLocked && event.rehearsals.length <= 1
        ? bandEventOverviewVenueAddress(event)
        : null;

    return Container(
      padding: const EdgeInsets.all(16),
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF2E2A4E), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name == null || name.isEmpty ? 'Band' : name,
                      style: GoogleFonts.outfit(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '”${event.title}”',
                      style: GoogleFonts.outfit(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
          if (!hasSchedule &&
              legacyRoleOrInstrument?.trim().isNotEmpty == true) ...[
            const SizedBox(height: 8),
            Text(
              legacyRoleOrInstrument!,
              style: GoogleFonts.inter(fontSize: 13, color: Colors.white),
            ),
          ],
          if (type != null) ...[
            const SizedBox(height: 12),
            Text(
              'Event Type: $type',
              style: GoogleFonts.inter(fontSize: 13, color: Colors.white),
            ),
          ],
          if (date.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(
                  Icons.calendar_today_outlined,
                  size: 14,
                  color: AppTheme.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    hasSchedule ? date : 'Date & Time: $date',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (event.payment case final payment?)
            _EventPaymentSummary(payment: payment),
          if (venueAddress != null) ...[
            const SizedBox(height: 6),
            Text(
              '$bandEventVenueAddressLabel: $venueAddress',
              style: GoogleFonts.inter(fontSize: 13, color: Colors.white),
            ),
          ],
          if (!hasSchedule && legacyAddressLink != null) legacyAddressLink!,
          if (event.isLocked)
            FinalizedBandEventFields.forEvent(event)
          else if (!hasSchedule && legacyDescription != null)
            legacyDescription!,
        ],
      ),
    );
  }
}

class _EventPaymentSummary extends StatelessWidget {
  const _EventPaymentSummary({required this.payment});

  final BandEventPayment payment;

  @override
  Widget build(BuildContext context) {
    final amount = NumberFormat('#,##0', 'en_US').format(payment.amount);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Payment: $amount SEK (for all parts of this event)',
            style: GoogleFonts.inter(fontSize: 13, color: Colors.white),
          ),
          if (payment.details.isNotEmpty)
            TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  scrollable: true,
                  title: const Text('Payment Details'),
                  content: Text(payment.details),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
              child: const Text('Payment Details'),
            ),
        ],
      ),
    );
  }
}

class FinalizedBandEventFields extends StatelessWidget {
  const FinalizedBandEventFields({
    super.key,
    required this.venue,
    required this.address,
    required this.description,
  });

  factory FinalizedBandEventFields.forEvent(BandEvent event) {
    // The editor mirrors the earliest occurrence for older clients. Keep any
    // independently stored main-event details without repeating those copies.
    final first = firstScheduledBandEvent(event.rehearsals);
    String eventWideValue(String value, String? occurrenceValue) =>
        value.trim() == occurrenceValue?.trim() ? '' : value;

    return FinalizedBandEventFields(
      venue: eventWideValue(event.venue, first?.venue),
      address: eventWideValue(event.location, first?.location),
      description: eventWideValue(event.description, first?.description),
    );
  }

  final String venue;
  final String address;
  final String description;

  @override
  Widget build(BuildContext context) {
    final fields = [
      ('Venue', venue.trim()),
      ('Address', address.trim()),
      ('Description / Details', description.trim()),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (label, value) in fields)
          if (value.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '$label: $value',
                style: GoogleFonts.inter(fontSize: 13, color: Colors.white70),
              ),
            ),
      ],
    );
  }
}
