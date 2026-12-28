import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/sub_request.dart';
import '../theme/app_theme.dart';
import '../utils/band_event_presentation.dart';
import '../utils/description_labels.dart';
import '../utils/sub_request_card_helper.dart';
import 'open_event_address_button.dart';

class CompactSubstituteDetails extends StatelessWidget {
  const CompactSubstituteDetails({
    super.key,
    required this.request,
    required this.venue,
    required this.location,
    required this.allowsStreet,
  });

  final SubRequest request;
  final String venue;
  final String? location;
  final bool allowsStreet;

  @override
  Widget build(BuildContext context) => CompactRecipientDetails(
        requestType: savedSubstituteRequestType(request),
        roleOrInstrument: savedRequestRoleOrInstrument(request),
        eventType: request.resolvedEventType,
        paymentStatus: request.isPaid
            ? 'Paid'
            : request.isExplicitlyUnpaid
                ? 'Unpaid'
                : null,
        dateTime: formatFindGigsDateTime(request, showSavedEventDetails: true),
        venueAddress: formatBandEventVenueAddress(venue, location ?? ''),
        showVenueAddressLabel: true,
        addressAction: allowsStreet && location != null
            ? OpenEventAddressButton.forLocation(address: request.location)
            : null,
        payment: request.isExplicitlyUnpaid
            ? null
            : formatSubRequestStoredAmount(request),
        paymentDetails: request.payDetails,
        descriptionLabel: requestDescriptionLabel,
        description: request.description,
      );
}

class CompactRecipientDetails extends StatelessWidget {
  const CompactRecipientDetails({
    super.key,
    this.requestType,
    this.roleOrInstrument,
    this.eventType,
    this.paymentStatus,
    this.dateTime,
    this.venueAddress,
    this.showVenueAddressLabel = false,
    this.addressAction,
    this.payment,
    this.paymentDetails,
    this.descriptionLabel = eventDescriptionLabel,
    this.description,
  });

  final String? requestType;
  final String? roleOrInstrument;
  final String? eventType;
  final String? paymentStatus;
  final String? dateTime;
  final String? venueAddress;
  final bool showVenueAddressLabel;
  final Widget? addressAction;
  final String? payment;
  final String? paymentDetails;
  final String descriptionLabel;
  final String? description;

  String? _line(String? first, [String? second]) {
    final values = [first, second]
        .whereType<String>()
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty);
    return values.isEmpty ? null : values.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final detailStyle = GoogleFonts.inter(
      color: AppTheme.textSecondary,
      fontSize: 12,
    );
    final headingStyle = detailStyle.copyWith(fontWeight: FontWeight.w600);
    Widget labelled(String label, String value) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: headingStyle),
            Text(value, style: detailStyle),
          ],
        );

    final amount = _line(payment);
    final terms = _line(paymentDetails);
    final rows = <Widget>[
      if (_line(requestType, roleOrInstrument) case final String value)
        Text(value, style: headingStyle),
      if (_line(eventType, paymentStatus) case final String value)
        Text(value, style: detailStyle),
      if (_line(dateTime) case final String value)
        Text(value, style: detailStyle),
      if (_line(venueAddress) case final String value) ...[
        Text(
          showVenueAddressLabel ? '$bandEventVenueAddressLabel: $value' : value,
          style: detailStyle,
        ),
        if (addressAction != null) addressAction!,
      ],
      if (amount != null || terms != null)
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            if (amount != null) labelled('Payment', amount),
            if (terms != null) labelled('Payment Details', terms),
          ],
        ),
      if (_line(description) case final String value)
        labelled(descriptionLabel, value),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: rows,
    );
  }
}
