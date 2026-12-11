import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../models/sub_request.dart';
import '../models/canonical_location.dart';
import '../utils/sub_request_card_helper.dart';
import '../widgets/compact_recipient_details.dart';
import '../widgets/show_sub_request_on_map_button.dart';
import '../widgets/open_event_address_button.dart';
import '../widgets/gradient_scaffold.dart';
import '../widgets/custom_top_bar.dart';
import '../widgets/animated_tap_detector.dart';

class SubRequestDetailsScreen extends StatefulWidget {
  final SubRequest subRequest;

  const SubRequestDetailsScreen({super.key, required this.subRequest});

  @override
  State<SubRequestDetailsScreen> createState() =>
      _SubRequestDetailsScreenState();
}

class _SubRequestDetailsScreenState extends State<SubRequestDetailsScreen> {
  bool _isApplying = false;
  bool _hasAppliedLocally = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final appState = Provider.of<AppState>(context, listen: false);
      final uid = appState.currentUserId;
      final reqId = widget.subRequest.subRequestId ?? widget.subRequest.id;
      if (uid != null && reqId != null) {
        final applied = await appState.firebaseService.getUserAppliedSubRequestIdsAsync(uid);
        if (applied.contains(reqId) && mounted) {
          setState(() => _hasAppliedLocally = true);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final currentUserId = appState.currentUserId;
    final gig = widget.subRequest;
    final compact =
        !gig.isNewMember && resolveRequestTypeLabel(gig) == 'Substitute';
    final allowsStreet = !gig.isNewMember &&
        (gig.locationPrecision != LocationPrecision.city || gig.hasApproximateMapAddress);
    final venue = allowsStreet ? gig.venue?.trim() ?? '' : '';
    final isCreator = currentUserId != null &&
        (gig.creatorUserId == currentUserId || gig.userId == currentUserId);
    final hasApplied =
        !isCreator && (_hasAppliedLocally || (currentUserId != null && gig.responses.containsKey(currentUserId)));

    final date = gig.date != null
        ? DateTime.tryParse(gig.date!) ?? DateTime.now()
        : DateTime.now();
    final formattedDate = DateFormat('EEEE, MMMM dd, yyyy').format(date);

    return GradientScaffold(
      appBar: const CustomTopBar(title: 'Gig Details', showBack: true),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                'GIG DETAILS',
                style: GoogleFonts.outfit(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  letterSpacing: 1.5,
                ),
              ),
            ),
            // Band name & Instrument/Role Title Card
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppTheme.cardBackground,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF231F45), width: 1),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!compact) Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          gig.role ?? gig.voicePart ?? 'Substitute Request',
                          style: GoogleFonts.outfit(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      if (gig.isPaid)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.primaryAccent.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            gig.formattedPayAmount.isNotEmpty
                                ? gig.formattedPayAmount
                                : 'Paid',
                            style: GoogleFonts.inter(
                              fontSize: 10,
                              color: AppTheme.primaryAccent,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (!compact) const SizedBox(height: 8),
                  Text(
                    gig.bandName ?? 'Freelance Gig',
                    style: GoogleFonts.inter(
                      fontSize: 16,
                      color: AppTheme.primaryAccent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (gig.eventTitle != null && gig.eventTitle!.trim().isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Event name',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      gig.eventTitle!.trim(),
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ],
                  if (compact) ...[
                    const SizedBox(height: 12),
                    CompactSubstituteDetails(
                      request: gig,
                      venue: venue,
                      location: allowsStreet
                          ? gig.location ?? gig.city
                          : gig.city,
                      allowsStreet: allowsStreet,
                    ),
                  ],
                  if (!compact && gig.payDetails != null && gig.payDetails!.trim().isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Details',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      gig.payDetails!.trim(),
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (!compact) ...[
            const SizedBox(height: 24),

            // Gig Logistics Section
            Text(
              'LOGISTICS',
              style: GoogleFonts.outfit(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: AppTheme.textSecondary,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppTheme.cardBackground,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF231F45), width: 1),
              ),
              child: Column(
                children: [
                  // Venue and address
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.location_on_rounded,
                        color: AppTheme.primaryAccent,
                        size: 20,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (venue.isNotEmpty) ...[
                              Text('Venue: $venue'),
                              const SizedBox(height: 10),
                            ],
                            Text(
                              venue.isEmpty ? 'Location' : 'Address',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              gig.location ?? 'Stockholm, Sweden',
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                color: Colors.white,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            if (allowsStreet)
                              OpenEventAddressButton.forLocation(address: gig.location),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16.0),
                    child: Divider(color: Color(0xFF2E2A4E), height: 1),
                  ),
                  // Date row
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.calendar_today_rounded,
                        color: AppTheme.primaryAccent,
                        size: 20,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Date',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              formattedDate,
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                color: Colors.white,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16.0),
                    child: Divider(color: Color(0xFF2E2A4E), height: 1),
                  ),
                  // Time row
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.access_time_rounded,
                        color: AppTheme.primaryAccent,
                        size: 20,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Time',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${gig.startTime ?? "18:00"} - ${gig.endTime ?? "21:00"}',
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                color: Colors.white,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // Description Section
            Text(
              'Description',
              style: GoogleFonts.outfit(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: AppTheme.textSecondary,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppTheme.cardBackground,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF231F45), width: 1),
              ),
              child: Text(
                gig.description ??
                    'No description has been provided for this substitute request.',
                style: GoogleFonts.inter(
                  fontSize: 14,
                  color: AppTheme.textSecondary,
                  height: 1.5,
                ),
              ),
            ),
            ],
            const SizedBox(height: 40),

            ShowSubRequestOnMapButton(request: gig),
            // Action Apply Button
            _isApplying
                ? const Center(
                    child: CircularProgressIndicator(
                      color: AppTheme.primaryAccent,
                    ),
                  )
                : isCreator
                ? Container(
                    width: double.infinity,
                    height: 55,
                    decoration: BoxDecoration(
                      color: AppTheme.primaryAccent.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.primaryAccent.withOpacity(0.4)),
                    ),
                    child: Center(
                      child: Text(
                        'Your Request',
                        style: GoogleFonts.inter(
                          color: AppTheme.primaryAccent,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ),
                  )
                : hasApplied
                ? Container(
                    width: double.infinity,
                    height: 55,
                    decoration: BoxDecoration(
                      color: Colors.white10,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Center(
                      child: Text(
                        'Applied',
                        style: GoogleFonts.inter(
                          color: Colors.white54,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ),
                  )
                : AnimatedTapDetector(
                    onTap: () async {
                      if (currentUserId == null) return;
                      setState(() => _isApplying = true);
                      try {
                        if (kDebugMode && (gig.id ?? '').startsWith('mock_')) {
                          // Simulate apply for mock gig
                          await Future.delayed(
                            const Duration(milliseconds: 300),
                          );
                        } else {
                          await appState.firebaseService
                              .addResponseToSubRequestAsync(
                                gig.subRequestId ?? gig.id!,
                                currentUserId,
                              );
                        }
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Successfully applied for gig!'),
                              backgroundColor: AppTheme.success,
                            ),
                          );
                          setState(() {
                            gig.responses[currentUserId] = true;
                          });
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Failed to apply: $e'),
                              backgroundColor: AppTheme.danger,
                            ),
                          );
                        }
                      } finally {
                        if (mounted) setState(() => _isApplying = false);
                      }
                    },
                    child: Container(
                      height: 55,
                      decoration: BoxDecoration(
                        gradient: AppTheme.primaryGradient,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: AppTheme.primaryAccent.withOpacity(0.3),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Center(
                        child: Text(
                          'Apply for Gig',
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
            const SizedBox(height: 40),
          ],
        ),
      ),
      ),
    );
  }
}
