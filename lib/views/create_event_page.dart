import '../utils/catalogue_profiles.dart';
import '../utils/catalogue_loading.dart';
import '../utils/band_member_role_label.dart';
import '../utils/band_event_schedule.dart';
import '../utils/substitute_role.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../models/band_event.dart';
import '../models/band.dart';
import '../models/user_profile.dart';
import '../models/sub_request.dart';
import '../models/canonical_location.dart';
import '../services/location_service.dart';
import '../widgets/gradient_scaffold.dart';
import '../widgets/custom_top_bar.dart';
import '../widgets/animated_tap_detector.dart';
import '../widgets/location_picker_field.dart';
import '../widgets/open_event_address_button.dart';
import '../widgets/request_map_visibility_field.dart';
import '../config/feature_toggles.dart';

String? _substituteInstrument(UserProfile? profile, {String? savedInstrument}) {
  var hasBandleader = false;
  for (final value in [
    if (savedInstrument?.trim() != 'Sub') savedInstrument,
    profile?.primarySkill,
    ...?profile?.mainInstrument?.split(','),
    ...?profile?.instruments,
    profile?.userType,
  ]) {
    final instrument = value?.trim() ?? '';
    if (instrument.isEmpty) continue;
    if (isBandleaderRole(instrument)) {
      hasBandleader = true;
      continue;
    }
    return instrument;
  }
  return hasBandleader ? null : (savedInstrument ?? 'Musician');
}

class CreateEventPage extends StatefulWidget {
  final String bandId;
  final BandEvent? existingEvent;
  final List<BandEvent>? existingGroupEvents;
  const CreateEventPage({
    super.key,
    required this.bandId,
    this.existingEvent,
    this.existingGroupEvents,
  });
  @override
  State<CreateEventPage> createState() => _CreateEventPageState();
}
class _CreateEventPageState extends State<CreateEventPage> {
  static const _customHours = -1;
  static const _keepSavedDeadline = -2;
  static const _responsePresets = <int, String>{
    48 * 60: '48 hours',
    24 * 60: '24 hours',
    12 * 60: '12 hours',
    120: '2 hours',
    60: '1 hour',
    40: '40 minutes',
    20: '20 minutes',
  };

  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _locationController = TextEditingController();
  CanonicalLocation? _canonicalLocation;
  final _notesController = TextEditingController();
  final _paymentAmount = TextEditingController();
  final _paymentDetails = TextEditingController();
  final _customReminderController = TextEditingController();
  String _eventType = 'Event';
  String? _existingEventId;
  String? _newEventId;
  int? _newEventPublishStartedAt;
  DateTime _startDate = DateTime.now().add(const Duration(days: 1));
  DateTime _endDate = DateTime.now().add(const Duration(days: 1));
  DateTime _selectedDate = DateTime.now().add(const Duration(days: 1));
  TimeOfDay _startTime = const TimeOfDay(hour: 19, minute: 0);
  TimeOfDay _endTime = const TimeOfDay(hour: 21, minute: 0);
  bool _requireResponse = true;
  bool _createEventRoom = true;
  int _responseWindowMinutes = 48 * 60;
  bool _isCustomReminderHours = false;
  bool _isSaving = false;
  bool _isLoadingRole = true;
  String? _bandName;
  // Attached Rehearsals
  List<EventRehearsal> _rehearsals = [];
  _ScheduleDraft? _draft;
  // Keep the new part's controllers and pin while editing a previous part.
  _ScheduleDraft? _pendingPart;
  final _editorKey = GlobalKey();

  bool get _hasSchedule => _originalEvent != null ||
      _rehearsals.isNotEmpty || _draft?.touched == true;
  bool get _editingPart => _draft != null && (_draft!.editIndex != null || _partCount > 1);

  int get _partCount => _rehearsals.length +
      (_pendingPart != null || (_draft != null && _draft!.editIndex == null) ? 1 : 0);

  // Edit Band Members for this specific event
  List<BandMember> _bandMembers = [];
  Map<String, UserProfile> _memberProfiles = {};
  bool _isLoadingMembers = false;
  Set<String> _excludedMemberIds = {};
  Map<String, ExternalInvitee> _externalInvitees = {};
  bool _isEditMembersExpanded = false;
  BandEvent? get _originalEvent => widget.existingEvent ??
      (widget.existingGroupEvents?.isNotEmpty == true
          ? widget.existingGroupEvents!.first
          : null);

  // Older single dates often mirror the main text. Keep their saved text
  // intact if the organizer adds another date or cancels an edit.
  bool _usesMainDescription(EventRehearsal? part) {
    if (part == null || part.description.isEmpty) return true;
    final original = _originalEvent;
    return original != null && original.rehearsals.length == 1 &&
        original.rehearsals.single.id == part.id && original.description == part.description;
  }

  bool get _showsLegacyEventFields => _originalEvent?.rehearsals.isEmpty == true;

  int? get _savedTimestampDeadline {
    final event = _originalEvent;
    final deadline = event?.rsvpDeadline;
    return event?.reminderIntervalHours == null && deadline != null && deadline > 0
        ? deadline
        : null;
  }
  @override
  void initState() {
    super.initState();
    final now = DateTime.now().add(const Duration(days: 1));
    _startDate = DateTime(now.year, now.month, now.day);
    _endDate = DateTime(now.year, now.month, now.day);
    _customReminderController.text = '';
    _initFromExisting();
    if (_originalEvent == null) _draft = _newDraft();
    _checkPermission();
    _loadBandMembers();
  }
  void _initFromExisting() {
    final existing = _originalEvent;
    if (existing != null) {
      _existingEventId = existing.id;
      _titleController.text = existing.title;
      _descriptionController.text = existing.description;
      _locationController.text = existing.location;
      _notesController.text = existing.additionalNotes;
      _paymentAmount.text = existing.payment?.amount.toString() ?? '';
      _paymentDetails.text = existing.payment?.details ?? '';
      _eventType = existing.eventType;
      _requireResponse = existing.requireResponse;
      _rehearsals = List<EventRehearsal>.from(existing.rehearsals);
      _excludedMemberIds = Set<String>.from(existing.excludedMemberIds);
      _externalInvitees = Map<String, ExternalInvitee>.from(existing.externalInvitees);
      if (existing.latitude != null && existing.longitude != null) {
        _canonicalLocation = CanonicalLocation(
          locationLabel: existing.location,
          latitude: existing.latitude,
          longitude: existing.longitude,
          precision: (existing.locationPrecision == 'city')
              ? LocationPrecision.city
              : LocationPrecision.exact,
          placeId: existing.placeId,
          status: LocationResolutionStatus.resolved,
        );
      }
      final existingInterval = existing.reminderIntervalHours;
      if (existingInterval != null && existingInterval >= 0) {
        _responseWindowMinutes = existingInterval * 60;
        _isCustomReminderHours = existingInterval > 0 &&
            !_responsePresets.containsKey(_responseWindowMinutes);
        if (_isCustomReminderHours) {
          _customReminderController.text = '$existingInterval';
        }
      } else if (_savedTimestampDeadline != null) {
        _responseWindowMinutes = _keepSavedDeadline;
      }
      final startLocal = DateTime.tryParse(existing.startDateTime)?.toLocal() ?? DateTime.now();
      final endLocal = DateTime.tryParse(existing.endDateTime)?.toLocal() ?? startLocal;
      _startDate = DateTime(startLocal.year, startLocal.month, startLocal.day);
      _endDate = DateTime(endLocal.year, endLocal.month, endLocal.day);
      _selectedDate = _startDate;
      _startTime = TimeOfDay(hour: startLocal.hour, minute: startLocal.minute);
      _endTime = TimeOfDay(hour: endLocal.hour, minute: endLocal.minute);
      if (_rehearsals.isNotEmpty) {
        _updateDateRangeFromRehearsals();
      }
    }
  }
  Future<void> _loadBandMembers() async {
    if (!mounted) return;
    setState(() => _isLoadingMembers = true);
    try {
      final appState = Provider.of<AppState>(context, listen: false);
      final members = await appState.firebaseService.getBandMembersAsync(widget.bandId);
      if (mounted) {
        setState(() {
          _bandMembers = members;
        });
        // Load user profiles for all members
        for (final m in members) {
          final uid = m.userId;
          if (uid != null && uid.isNotEmpty && !_memberProfiles.containsKey(uid)) {
            try {
              final profile = await appState.firebaseService.getUserProfileAsync(uid);
              if (profile != null && mounted) {
                setState(() {
                  _memberProfiles[uid] = profile;
                });
              }
            } catch (_) {}
          }
        }
        // Also fetch profiles for any external invitees
        for (final uid in _externalInvitees.keys) {
          if (uid.isNotEmpty && !_memberProfiles.containsKey(uid)) {
            try {
              final profile = await appState.firebaseService.getUserProfileAsync(uid);
              if (profile != null && mounted) {
                setState(() {
                  _memberProfiles[uid] = profile;
                });
              }
            } catch (_) {}
          }
        }
      }
    } catch (e) {
      debugPrint("Error loading band members in CreateEventPage: $e");
    } finally {
      if (mounted) {
        setState(() => _isLoadingMembers = false);
      }
    }
  }
  String _getMemberDisplayName(BandMember member) {
    final uid = member.userId;
    if (uid != null && _memberProfiles.containsKey(uid)) {
      final p = _memberProfiles[uid];
      if (p?.displayName != null && p!.displayName!.trim().isNotEmpty) {
        return p.displayName!.trim();
      }
      if (p?.nickname != null && p!.nickname!.trim().isNotEmpty) {
        return p.nickname!.trim();
      }
    }
    if (member.nickname != null &&
        member.nickname!.trim().isNotEmpty &&
        member.nickname!.trim().toLowerCase() != 'leader') {
      return member.nickname!.trim();
    }
    return member.userId ?? 'Member';
  }
  String _getMemberRoleOrInstrument(BandMember member) {
    final musicalRole = member.musicalRole?.trim() ?? '';
    return musicalRole.isNotEmpty ? musicalRole : bandMemberRoleLabel(member.role);
  }
  @override
  void dispose() {
    _draft?.dispose();
    _pendingPart?.dispose();
    _titleController.dispose();
    _descriptionController.dispose();
    _locationController.dispose();
    _notesController.dispose();
    _paymentAmount.dispose();
    _paymentDetails.dispose();
    _customReminderController.dispose();
    super.dispose();
  }
  Future<void> _loadBandName(AppState appState) async {
    final activeName = appState.activeBandId == widget.bandId
        ? appState.activeBandName?.trim()
        : null;
    if (activeName != null && activeName.isNotEmpty) {
      setState(() => _bandName = activeName);
      return;
    }
    try {
      final band = await appState.firebaseService.getBandInfoAsync(widget.bandId);
      final name = band?.name?.trim();
      if (mounted && name != null && name.isNotEmpty) {
        setState(() => _bandName = name);
      }
    } catch (_) {
      // Never substitute another band's name if the lookup fails.
    }
  }

  void _checkPermission() async {
    final appState = Provider.of<AppState>(context, listen: false);
    final userId = appState.currentUserId;
    if (userId == null) {
      if (mounted) Navigator.pop(context);
      return;
    }
    try {
      final role = await appState.firebaseService.getUserBandRoleAsync(widget.bandId, userId);
      final r = (role ?? '').trim().toLowerCase();
      final isAuthorized = r == 'leader' || r == 'admin' || r == 'mod';
      if (mounted) {
        if (!isAuthorized) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Access Denied: Only Bandleaders, Admins, and MODs can create events.'),
              backgroundColor: AppTheme.danger,
            ),
          );
          Navigator.pop(context);
        } else {
          setState(() {
            _isLoadingRole = false;
          });
          _loadBandName(appState);
        }
      }
    } catch (e) {
      debugPrint("Error checking permission: $e");
      if (mounted) {
        setState(() {
          _isLoadingRole = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Permission check failed. Please try again.'),
            backgroundColor: AppTheme.danger,
          ),
        );
        Navigator.pop(context);
      }
    }
  }
  void _updateDateRangeFromRehearsals() {
    if (_rehearsals.isEmpty) return;
    DateTime? minDate;
    DateTime? maxDate;
    for (final reh in _rehearsals) {
      final d = DateTime.tryParse(reh.date);
      if (d != null) {
        final pureDate = DateTime(d.year, d.month, d.day);
        if (minDate == null || pureDate.isBefore(minDate)) {
          minDate = pureDate;
        }
        if (maxDate == null || pureDate.isAfter(maxDate)) {
          maxDate = pureDate;
        }
      }
    }
    if (minDate != null && maxDate != null) {
      _startDate = minDate;
      _endDate = maxDate;
      _selectedDate = minDate;
    }
  }
  String get _formattedAutoDateRange {
    if (_rehearsals.isEmpty) {
      return DateFormat('EEE, MMM d, yyyy').format(_startDate);
    }
    DateTime? minDate;
    DateTime? maxDate;
    for (final reh in _rehearsals) {
      final d = DateTime.tryParse(reh.date);
      if (d != null) {
        final pureDate = DateTime(d.year, d.month, d.day);
        if (minDate == null || pureDate.isBefore(minDate)) {
          minDate = pureDate;
        }
        if (maxDate == null || pureDate.isAfter(maxDate)) {
          maxDate = pureDate;
        }
      }
    }
    if (minDate == null || maxDate == null) {
      return DateFormat('EEE, MMM d, yyyy').format(_startDate);
    }
    if (minDate.year == maxDate.year &&
        minDate.month == maxDate.month &&
        minDate.day == maxDate.day) {
      return DateFormat('EEE, MMM d, yyyy').format(minDate);
    }
    if (minDate.year == maxDate.year) {
      return '${DateFormat('EEE, MMM d').format(minDate)} – ${DateFormat('EEE, MMM d, yyyy').format(maxDate)}';
    }
    return '${DateFormat('EEE, MMM d, yyyy').format(minDate)} – ${DateFormat('EEE, MMM d, yyyy').format(maxDate)}';
  }
  Future<void> _selectDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 365 * 2)),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.dark(
              primary: AppTheme.primaryAccent,
              onPrimary: Colors.white,
              surface: const Color(0xFF16132D),
              onSurface: Colors.white,
            ),
            dialogBackgroundColor: const Color(0xFF0F0C20),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        _selectedDate = picked;
      });
    }
  }
  Future<void> _selectStartTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _startTime,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.dark(
              primary: AppTheme.primaryAccent,
              onPrimary: Colors.white,
              surface: const Color(0xFF16132D),
              onSurface: Colors.white,
            ),
            dialogBackgroundColor: const Color(0xFF0F0C20),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        _startTime = picked;
      });
    }
  }
  Future<void> _selectEndTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _endTime,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.dark(
              primary: AppTheme.primaryAccent,
              onPrimary: Colors.white,
              surface: const Color(0xFF16132D),
              onSurface: Colors.white,
            ),
            dialogBackgroundColor: const Color(0xFF0F0C20),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        _endTime = picked;
      });
    }
  }
  TimeOfDay _parseTimeOfDay(String timeStr, TimeOfDay defaultTime) {
    try {
      final parts = timeStr.split(':');
      if (parts.length >= 2) {
        return TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1]));
      }
    } catch (_) {}
    return defaultTime;
  }
  String _formatTimeOfDay(TimeOfDay time) {
    final h = time.hour.toString().padLeft(2, '0');
    final m = time.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
  IconData _getSessionTypeIcon(String type) {
    if (type == 'Club gig') return Icons.nightlife_rounded;
    if (type == 'Concert') return Icons.stadium_rounded;
    if (type == 'Show') return Icons.theater_comedy_rounded;
    if (type == 'Tour') return Icons.flight_takeoff_rounded;
    if (type == 'Festival') return Icons.festival_rounded;
    if (type == 'Private Event') return Icons.celebration_rounded;
    if (type == 'Other') return Icons.more_horiz_rounded;
    return Icons.music_note_rounded;
  }
  _ScheduleDraft _newDraft({int? editIndex, EventRehearsal? copy}) {
    final source = editIndex == null ? copy : _rehearsals[editIndex];
    final dateText = source?.date ?? (_rehearsals.isEmpty ? '' : _rehearsals.last.date);
    final date = DateTime.tryParse(dateText);
    return _ScheduleDraft(
      editIndex: editIndex,
      source: source,
      date: date == null
          ? _startDate
          : editIndex != null
          ? date
          : DateTime(date.year, date.month, date.day + 1),
      start: source == null ? _startTime : _parseTimeOfDay(source.startTime, _startTime),
      end: source == null ? _endTime : _parseTimeOfDay(source.endTime, _endTime),
    );
  }

  void _editPart(int index) {
    // Switching between existing parts keeps the current edits in the local schedule.
    if (_draft?.editIndex != null) _finishPart();
    _pendingPart = _draft;
    _draft = null;
    _replaceDraft(_newDraft(editIndex: index));
  }

  void _closePart() {
    final resume = _pendingPart;
    _pendingPart = null;
    _replaceDraft(resume);
  }

  void _replaceDraft(_ScheduleDraft? next) {
    final previous = _draft;
    FocusScope.of(context).unfocus();
    setState(() => _draft = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      previous?.dispose();
      if (!mounted || next == null || next != _draft) return;
      final editor = _editorKey.currentContext;
      if (editor != null) Scrollable.ensureVisible(editor, alignment: 0.05);
    });
  }

  void _finishPart() {
    final draft = _draft!;
    final title = draft.title.text.trim();
    final dateStr = DateFormat('yyyy-MM-dd').format(draft.date);
    final startStr = _formatTimeOfDay(draft.start);
    final endStr = _formatTimeOfDay(draft.end);
    final location = draft.location.text.trim();
    final description = draft.description.text.trim();
    final previousLocation = draft.savedLocation;
    // Before the pin fields reached the editor, an unchanged part could have
    // an exact pin (or be hidden). Let the server preserve that choice by ID.
    final keepUnseenPin = draft.editIndex != null &&
        draft.source?.location == location &&
        draft.source?.locationStatus == null &&
        previousLocation == null &&
        draft.selectedPin == null &&
        !draft.visibilityChanged &&
        location.isNotEmpty;
    final autoPin =
        !keepUnseenPin &&
        FeatureToggles.enableMapView &&
        !draft.clearPin &&
        previousLocation == null &&
        draft.selectedPin == null &&
        location.isNotEmpty;
    final pin = draft.selectedPin ?? (autoPin ? LocationService.resolveEventCity(location) : null);
    final missingPin = autoPin && pin == null;
    final locationStatus =
        pin?.status.name ??
        previousLocation?.locationStatus ??
        (missingPin ? LocationResolutionStatus.failed.name : LocationResolutionStatus.unresolved.name);
    final updatedRehearsal = EventRehearsal(
      id: draft.editIndex != null ? draft.source!.id : 'reh_${DateTime.now().microsecondsSinceEpoch}',
      title: title,
      date: dateStr,
      startTime: startStr,
      endTime: endStr,
      location: location,
      venue: draft.venue.text.trim(),
      description: description,
      type: draft.type,
      latitude: pin?.latitude ?? previousLocation?.latitude,
      longitude: pin?.longitude ?? previousLocation?.longitude,
      locationPrecision: pin?.precision.name ?? previousLocation?.locationPrecision,
      city: pin?.precision == LocationPrecision.city
          ? pin!.locationLabel
          : pin == null
          ? previousLocation?.city
          : null,
      placeId: pin == null ? previousLocation?.placeId : pin.placeId,
      locationStatus: keepUnseenPin ? null : locationStatus,
    );
    final index = draft.editIndex;
    if (index == null) {
      _rehearsals.add(updatedRehearsal);
    } else {
      _rehearsals[index] = updatedRehearsal;
    }
    _updateDateRangeFromRehearsals();
    _closePart();
    if (missingPin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('City not recognized. Edit this part and enter the full city name or use Set Map Pin.'),
        ),
      );
    }
  }

  void _addNext({bool duplicate = false}) {
    if (_partCount >= 6) return;
    while (_draft != null) {
      _finishPart();
    }
    _replaceDraft(_newDraft(copy: duplicate ? _rehearsals.last : null));
  }

  Widget _buildPartEditor(_ScheduleDraft draft) {
    void update(VoidCallback change) {
      if (!mounted || _draft != draft) return;
      setState(() {
        change();
        draft.touched = true;
      });
    }

    void markTouched(String _) {
      if (!draft.touched) update(() {});
    }

    final isEditing = draft.editIndex != null;
    final number = (draft.editIndex ?? _rehearsals.length) + 1;
    final availableTypes = EventRehearsal.standardSessionTypes.contains(draft.type)
        ? EventRehearsal.standardSessionTypes
        : [draft.type, ...EventRehearsal.standardSessionTypes];
    return KeyedSubtree(
      key: _editorKey,
      child: Column(
        key: ObjectKey(draft),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_partCount > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                'EVENT $number',
                style: GoogleFonts.outfit(color: AppTheme.primaryAccent, fontWeight: FontWeight.bold),
              ),
            ),
          if (_partCount > 1 || draft.title.text.isNotEmpty || isEditing) ...[
            TextFormField(
              controller: draft.title,
              onChanged: markTouched,
              style: GoogleFonts.inter(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Name of Event $number (Optional)',
                hintText: 'e.g. Warmup Rehearsal, Stockholm Gig, Show 1',
              ),
            ),
            const SizedBox(height: 12),
          ],
          DropdownButtonFormField<String>(
            isExpanded: true,
            value: availableTypes.contains(draft.type)
                ? draft.type
                : (availableTypes.isNotEmpty ? availableTypes.first : draft.type),
            dropdownColor: const Color(0xFF16132D),
            style: GoogleFonts.inter(color: Colors.white, fontSize: 14),
            decoration: InputDecoration(
              labelText: 'Event Type',
              prefixIcon: Icon(_getSessionTypeIcon(draft.type), color: AppTheme.primaryAccent),
            ),
            items: availableTypes.map((type) {
              return DropdownMenuItem<String>(
                value: type,
                child: Row(
                  children: [
                    Icon(_getSessionTypeIcon(type), color: AppTheme.primaryAccent, size: 16),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        type,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(color: Colors.white),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
            onChanged: (val) {
              if (val != null) {
                update(() => draft.type = val);
              }
            },
          ),
          const SizedBox(height: 12),
          if (_partCount > 1 || !_usesMainDescription(draft.source)) ...[
            TextFormField(
              controller: draft.description,
              onChanged: markTouched,
              style: GoogleFonts.inter(color: Colors.white),
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Event Part Description',
                hintText: 'Details for this part only',
              ),
            ),
            const SizedBox(height: 12),
          ],
          // Date Picker Row
          InkWell(
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: draft.date,
                firstDate: DateTime.now().subtract(const Duration(days: 365)),
                lastDate: DateTime.now().add(const Duration(days: 365 * 2)),
              );
              if (picked != null) {
                update(() => draft.date = picked);
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF141029),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF2E2A4E)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.calendar_today_outlined, color: AppTheme.primaryAccent, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      DateFormat('EEEE, MMM d, yyyy').format(draft.date),
                      style: GoogleFonts.inter(color: Colors.white, fontSize: 14),
                    ),
                  ),
                  const Icon(Icons.edit, color: AppTheme.textSecondary, size: 16),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Times Row
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () async {
                    final picked = await showTimePicker(context: context, initialTime: draft.start);
                    if (picked != null) update(() => draft.start = picked);
                  },
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF141029),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF2E2A4E)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Start Time',
                          style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          draft.start.format(context),
                          style: GoogleFonts.inter(color: Colors.white, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  onTap: () async {
                    final picked = await showTimePicker(context: context, initialTime: draft.end);
                    if (picked != null) update(() => draft.end = picked);
                  },
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF141029),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF2E2A4E)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'End Time',
                          style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          draft.end.format(context),
                          style: GoogleFonts.inter(color: Colors.white, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: draft.venue,
            onChanged: markTouched,
            style: GoogleFonts.inter(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'Venue (optional)',
              helperText: 'Name of Venue',
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: draft.location,
            onChanged: (_) => update(() {
              draft.selectedPin = null;
            }),
            style: GoogleFonts.inter(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'Address (optional)',
              hintText: 'Street No. Required',
              prefixIcon: Icon(Icons.location_on_outlined, color: AppTheme.textSecondary),
            ),
          ),
          EventAddressFieldLink(controller: draft.location),
          if (FeatureToggles.enableMapView)
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: draft.location,
              builder: (context, value, _) {
                final address = value.text.trim();
                if (address.isEmpty) {
                  return const SizedBox.shrink();
                }
                final initialPin = draft.exactPin;
                final needsCity = initialPin == null && draft.savedLocation == null &&
                    LocationService.resolveEventCity(address) == null;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Show in Map View'),
                      value: !draft.clearPin,
                      onChanged: (show) => update(() {
                        draft.visibilityChanged = true;
                        draft.clearPin = !show;
                        if (!show) draft.selectedPin = null;
                      }),
                    ),
                    if (!draft.clearPin && !RegExp(r'[\r\n]|://|\bwww\.|@', caseSensitive: false).hasMatch(address)) ...[
                      MapPinLocationInfo(
                        message: initialPin != null
                            ? MapPinLocationInfo.selected
                            : needsCity
                                ? 'Enter the full city name or use Set Map Pin. Otherwise this part will be saved without a pin.'
                                : MapPinLocationInfo.addressHelp,
                      ),
                      TextButton(
                        onPressed: () async {
                          final pin = await showRequestMapPinPicker(
                            context, address, initialPin: initialPin,
                          );
                          if (pin == null ||
                              !context.mounted ||
                              _draft != draft ||
                              address != draft.location.text.trim())
                            return;
                          update(() {
                            draft.selectedPin = pin;
                            draft.clearPin = false;
                          });
                        },
                        child: Text(initialPin != null ? 'Change Map Pin' : 'Set Map Pin'),
                      ),
                    ],
                  ],
                );
              },
            ),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              if (isEditing || _rehearsals.isNotEmpty || _originalEvent != null)
                TextButton(onPressed: _closePart, child: const Text('Cancel')),
              if (!isEditing && draft.touched && _partCount < 6)
                TextButton.icon(
                  onPressed: () => _addNext(duplicate: true),
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('Duplicate Event'),
                ),
              if (isEditing)
                OutlinedButton(onPressed: _finishPart, child: const Text('Save Changes'))
              else
                OutlinedButton.icon(
                  onPressed: _finishPart,
                  icon: const Icon(Icons.arrow_downward_rounded, size: 18),
                  label: const Text('Add to Schedule'),
                ),
            ],
          ),
          if (!isEditing && _originalEvent == null)
            const Text(
              'Invitations are sent when you tap Publish Event.',
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
            ),
        ],
      ),
    );
  }

  void _showAddGuestSheet() async {
    final allUsers = await CatalogueLoading.usersForPicker(context);
    if (!mounted || allUsers == null) return;
    final memberUserIds = _bandMembers.map((m) => m.userId).where((uid) => uid != null).cast<String>().toSet();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0F0C20),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return _AddEventGuestSheet(
          allUsers: allUsers,
          existingBandMemberIds: memberUserIds,
          currentExternalInvitees: _externalInvitees,
          onGuestAdded: (invitee, profile) {
            setState(() {
              _externalInvitees[invitee.userId] = invitee;
              if (profile != null) {
                _memberProfiles[invitee.userId] = profile;
              }
            });
          },
        );
      },
    );
  }
  Widget _buildEditBandMembersCard() {
    final includedBandMembersCount = _bandMembers
        .where((m) => !_excludedMemberIds.contains(m.userId))
        .length;
    final totalBandMembersCount = _bandMembers.length;
    final guestCount = _externalInvitees.length;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _isEditMembersExpanded ? AppTheme.primaryAccent.withOpacity(0.5) : const Color(0xFF2E2A4E),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Clickable header that expands / collapses
          InkWell(
            onTap: () {
              setState(() {
                _isEditMembersExpanded = !_isEditMembersExpanded;
              });
            },
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryAccent.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.groups_outlined,
                      color: AppTheme.primaryAccent,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                'EDIT BAND MEMBERS (& SUBS)',
                                style: GoogleFonts.outfit(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.primaryAccent,
                                  letterSpacing: 1.1,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            // Badge with count
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryAccent.withOpacity(0.2),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '$includedBandMembersCount/$totalBandMembersCount Included',
                                style: GoogleFonts.inter(
                                  fontSize: 10,
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            if (guestCount > 0) ...[
                              const SizedBox(width: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.purple.withOpacity(0.25),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '+$guestCount Sub${guestCount > 1 ? 's' : ''}',
                                  style: GoogleFonts.inter(
                                    fontSize: 10,
                                    color: Colors.purpleAccent,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Include/exclude band members and/or add Subs for this specific event.',
                          style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    _isEditMembersExpanded ? Icons.expand_less : Icons.expand_more,
                    color: AppTheme.textSecondary,
                    size: 24,
                  ),
                ],
              ),
            ),
          ),
          // Expanded content
          if (_isEditMembersExpanded) ...[
            const Divider(height: 1, color: Color(0xFF2E2A4E)),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // SECTION: Extra Members / Subs for this specific event
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'ADD SUB (if needed)',
                        style: GoogleFonts.outfit(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Colors.white70,
                          letterSpacing: 0.8,
                        ),
                      ),
                      InkWell(
                        onTap: _showAddGuestSheet,
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppTheme.primaryAccent.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppTheme.primaryAccent.withOpacity(0.4)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.person_add_alt_1_outlined, color: AppTheme.primaryAccent, size: 14),
                              const SizedBox(width: 4),
                              Text(
                                '+ Add Sub',
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.primaryAccent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_externalInvitees.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF141029),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF252044)),
                      ),
                      child: Text(
                        'No subs added for this event.',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppTheme.textSecondary,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    )
                  else
                    ..._externalInvitees.entries.map((entry) {
                      final uid = entry.key;
                      final invitee = entry.value;
                      final profile = _memberProfiles[uid];
                      final name = invitee.displayName ?? profile?.displayName ?? profile?.nickname ?? 'Guest';
                      final instrument = invitee.instrument ??
                          (profile?.instruments.isNotEmpty == true ? profile!.instruments.join(', ') : 'Guest Musician');
                      final initial = name.isNotEmpty ? name.substring(0, 1).toUpperCase() : 'G';
                      return Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF141029),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.purple.withOpacity(0.3)),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 14,
                              backgroundColor: Colors.purple.withOpacity(0.3),
                              child: Text(
                                initial,
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.purpleAccent,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          name,
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: Colors.purple.withOpacity(0.2),
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          'Sub',
                                          style: GoogleFonts.inter(
                                            fontSize: 9,
                                            color: Colors.purpleAccent,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (instrument.isNotEmpty) ...[
                                    const SizedBox(height: 1),
                                    Text(
                                      instrument,
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.remove_circle_outline, color: AppTheme.danger, size: 18),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              onPressed: () {
                                setState(() {
                                  _externalInvitees.remove(uid);
                                });
                              },
                            ),
                          ],
                        ),
                      );
                    }),
                  const SizedBox(height: 16),
                  const Divider(height: 1, color: Color(0xFF2E2A4E)),
                  const SizedBox(height: 14),
                  // SECTION: Band Members Roster (Exclude / Include)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          'BAND MEMBERS FOR THIS EVENT',
                          style: GoogleFonts.outfit(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.white70,
                            letterSpacing: 0.8,
                          ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Toggle off to exclude',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppTheme.textSecondary,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_isLoadingMembers && _bandMembers.isEmpty)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(12.0),
                        child: CircularProgressIndicator(color: AppTheme.primaryAccent, strokeWidth: 2),
                      ),
                    )
                  else if (_bandMembers.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF141029),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF252044)),
                      ),
                      child: Text(
                        'No band members found.',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    )
                  else
                    ..._bandMembers.map((member) {
                      final uid = member.userId;
                      final isExcluded = uid != null && _excludedMemberIds.contains(uid);
                      final name = _getMemberDisplayName(member);
                      final roleOrInst = _getMemberRoleOrInstrument(member);
                      final initial = name.isNotEmpty ? name.substring(0, 1).toUpperCase() : 'M';
                      final isOnHold = member.isOnHold;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: isExcluded ? const Color(0xFF100D22) : const Color(0xFF141029),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isExcluded ? const Color(0xFF221F38) : const Color(0xFF2E2A4E),
                          ),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 14,
                              backgroundColor: isExcluded
                                  ? const Color(0xFF2E2A4E)
                                  : AppTheme.primaryAccent.withOpacity(0.2),
                              child: Text(
                                initial,
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: isExcluded ? AppTheme.textSecondary : AppTheme.primaryAccent,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          name,
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: isExcluded ? AppTheme.textSecondary : Colors.white,
                                            decoration: isExcluded ? TextDecoration.lineThrough : null,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (isOnHold) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: Colors.amber.withOpacity(0.2),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            'ON HOLD',
                                            style: GoogleFonts.inter(
                                              fontSize: 9,
                                              color: Colors.amber,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ],
                                      if (isExcluded) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: AppTheme.danger.withOpacity(0.2),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            'Excluded',
                                            style: GoogleFonts.inter(
                                              fontSize: 9,
                                              color: AppTheme.danger,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  if (roleOrInst.isNotEmpty) ...[
                                    const SizedBox(height: 1),
                                    Text(
                                      roleOrInst,
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        color: isExcluded ? const Color(0xFF5A5675) : AppTheme.textSecondary,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Transform.scale(
                              scale: 0.8,
                              child: Switch(
                                value: !isExcluded,
                                activeColor: AppTheme.primaryAccent,
                                onChanged: (included) {
                                  if (uid == null) return;
                                  setState(() {
                                    if (included) {
                                      _excludedMemberIds.remove(uid);
                                    } else {
                                      _excludedMemberIds.add(uid);
                                    }
                                  });
                                },
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
  Widget _buildPaymentFields() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF2E2A4E)),
      ),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        dense: true,
        minTileHeight: 48,
        childrenPadding: const EdgeInsets.only(bottom: 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        initiallyExpanded: _originalEvent?.payment != null,
        maintainState: true,
        title: ValueListenableBuilder<TextEditingValue>(
          valueListenable: _paymentAmount,
          child: Text('Payment (optional)', style: GoogleFonts.inter(
            fontSize: 15, height: 1.2, fontWeight: FontWeight.bold, color: Colors.white,
          )),
          builder: (_, value, child) => Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              child!,
              if (value.text.trim().isNotEmpty) Text('${value.text.trim()} SEK'),
            ],
          ),
        ),
        children: [
          Text(
            'One amount for all parts of this event. Visible to band members and invited guests.',
            style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _paymentAmount,
            keyboardType: TextInputType.number,
            style: GoogleFonts.inter(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'Amount (SEK)',
              hintText: 'e.g. 1500',
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _paymentDetails,
            minLines: 1,
            maxLines: 4,
            maxLength: 1000,
            style: GoogleFonts.inter(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'Payment Details (optional)',
              hintText: 'e.g. Travel included',
            ),
          ),
        ],
      ),
    );
  }

  void _saveEvent() async {
    if (_isSaving) return;
    if (!_formKey.currentState!.validate()) return;
    while (_draft != null) {
      if (!_draft!.touched) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Enter event details or confirm the suggested date and times.'),
        ));
        return;
      }
      _finishPart();
    }
    final original = _originalEvent;
    final firstScheduled = firstScheduledBandEvent(_rehearsals);
    if (original == null && firstScheduled == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Add at least one event to the schedule.'),
        backgroundColor: AppTheme.danger,
      ));
      return;
    }
    // Validate the controllers even when the fields have scrolled off screen.
    final amountText = _paymentAmount.text.trim();
    final details = _paymentDetails.text.trim();
    BandEventPayment? payment;
    if (amountText.isNotEmpty || details.isNotEmpty) {
      final amount = int.tryParse(amountText);
      if (!RegExp(r'^[0-9]{1,9}$').hasMatch(amountText) || amount == null || amount <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Enter a positive amount in whole SEK (up to 9 digits) or clear both payment fields.'),
        ));
        return;
      }
      if (details.length > 1000) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Shorten Payment Details to 1,000 characters or fewer.'),
        ));
        return;
      }
      payment = BandEventPayment(amount: amount, details: details);
    }
    setState(() => _isSaving = true);
    try {
      final appState = Provider.of<AppState>(context, listen: false);
      final responseMinutes = _selectedResponseMinutes;
      if (responseMinutes == null) {
        // Saving a part brings the settings back into the form on the next frame.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _formKey.currentState?.validate();
        });
        return;
      }
      _updateDateRangeFromRehearsals();
      final start = DateTime(
        _startDate.year,
        _startDate.month,
        _startDate.day,
        0,
        0,
        0,
      );
      final end = DateTime(
        _endDate.year,
        _endDate.month,
        _endDate.day,
        23,
        59,
        59,
      );
      final scheduleSummary = bandEventScheduleSummary(original, firstScheduled);
      final parentLocation = scheduleSummary?.location ?? _locationController.text.trim();
      final parentVenue = scheduleSummary?.venue ?? original?.venue ?? '';
      final parentDescription = _descriptionController.text.trim();
      final schedule = _rehearsals.length == 1 && _usesMainDescription(_rehearsals.single)
          ? [_rehearsals.single.copyWith(description: parentDescription)]
          : _rehearsals;
      final parentType = scheduleSummary?.type ?? _eventType;
      final requestDate = scheduleSummary == null
          ? start
          : DateTime.tryParse(scheduleSummary.date) ?? start;
      final requestStartTime = scheduleSummary?.startTime ?? _formatTimeOfDay(_startTime);
      final requestEndTime = scheduleSummary?.endTime ?? _formatTimeOfDay(_endTime);
      final now = DateTime.now().millisecondsSinceEpoch;
      // The server may have completed the write even if the reply was lost.
      final publishedAt = original == null ? (_newEventPublishStartedAt ??= now) : now;
      final stagedTimeline = _usesStagedRsvp;
      final originalPublishedAt = original?.createdAt ?? 0;
      final responseWindowStart = originalPublishedAt > 0 ? originalPublishedAt : publishedAt;
      final int? rsvpDeadline = switch (responseMinutes) {
        _ when !_requireResponse => null,
        _ when stagedTimeline => responseWindowStart + const Duration(hours: 84).inMilliseconds,
        _keepSavedDeadline => _savedTimestampDeadline,
        > 0 => responseWindowStart + Duration(minutes: responseMinutes).inMilliseconds,
        _ => null,
      };
      // The persisted timestamp already supports minute precision. A legacy
      // whole-hour interval would override it in both deadline readers.
      final reminderIntervalHours = !stagedTimeline && responseMinutes >= 0 &&
              responseMinutes % 60 == 0
          ? responseMinutes ~/ 60
          : null;
      final nowMs = publishedAt;
      final creatorId = appState.currentUserId ?? '';
      final eventId = (_existingEventId != null && _existingEventId!.isNotEmpty)
          ? _existingEventId!
          : (_newEventId ??= appState.firebaseService.generateEventId(widget.bandId));
      // Pre-process any new subs in _externalInvitees so subRequestId is linked immediately
      final Map<String, ExternalInvitee> updatedInvitees = Map.from(_externalInvitees);
      final List<SubRequest> newSubRequests = [];
      if (_externalInvitees.isNotEmpty) {
        final bandInfo = await appState.firebaseService.getBandInfoAsync(widget.bandId);
        final effectiveBandName = bandInfo?.name ?? appState.activeBandName ?? 'Band';
        for (final entry in _externalInvitees.entries) {
          final uid = entry.key;
          final invitee = entry.value;
          // Skip if a subRequestId is already linked
          if (invitee.subRequestId != null && invitee.subRequestId!.isNotEmpty) {
            continue;
          }
          // Leave an unlinked legacy BANDLEADER invitee as stored.
          if (isBandleaderRole(invitee.instrument ?? '')) continue;
          final profile = _memberProfiles[uid];
          final subReqId = 'sub_${widget.bandId}_${eventId}_${uid}_$nowMs';
          final instrument = _substituteInstrument(profile, savedInstrument: invitee.instrument);
          // Preserve legacy invitees without publishing a new invalid request.
          if (instrument == null) continue;
          final eventTitleStr = _titleController.text.trim().isNotEmpty ? _titleController.text.trim() : effectiveBandName;
          final subReq = SubRequest(
            id: subReqId,
            subRequestId: subReqId,
            slotId: subReqId,
            eventId: eventId,
            eventTitle: eventTitleStr,
            bandId: widget.bandId,
            bandName: effectiveBandName,
            creatorUserId: creatorId,
            userId: creatorId,
            role: 'Substitute',
            requestType: 'Substitute',
            eventType: parentType,
            voicePart: instrument,
            description: parentDescription.isNotEmpty
                ? parentDescription
                : eventTitleStr,
            date: requestDate.toIso8601String(),
            startTime: requestStartTime,
            endTime: requestEndTime,
            location: parentLocation,
            latitude: _canonicalLocation?.latitude,
            longitude: _canonicalLocation?.longitude,
            locationPrecision: _canonicalLocation?.precision,
            placeId: _canonicalLocation?.placeId,
            locationStatus: _canonicalLocation?.status,
            status: 'published',
            searchSource: 'favorites',
            targetUserIds: [uid],
            createdAt: nowMs,
            extraFields: {
              'eventType': parentType,
              if (parentVenue.isNotEmpty) 'venue': parentVenue,
            },
          );
          newSubRequests.add(subReq);
          updatedInvitees[uid] = ExternalInvitee(
            userId: uid,
            displayName: invitee.displayName,
            instrument: instrument,
            status: invitee.status,
            invitedAt: invitee.invitedAt,
            source: 'subRequest',
            subRequestId: subReqId,
            comment: invitee.comment,
          );
        }
      }
      final newEvent = BandEvent(
        id: eventId,
        title: _titleController.text.trim(),
        description: parentDescription,
        eventType: parentType,
        location: parentLocation,
        venue: parentVenue,
        startDateTime: firstScheduled == null && original != null
            ? original.startDateTime
            : start.toIso8601String(),
        endDateTime: firstScheduled == null && original != null
            ? original.endDateTime
            : end.toIso8601String(),
        additionalNotes: _notesController.text.trim(),
        payment: payment,
        createdBy: appState.currentUserId ?? '',
        createdAt: _existingEventId != null ? (widget.existingEvent?.createdAt ?? 0) : publishedAt,
        updatedAt: publishedAt,
        requireResponse: _requireResponse,
        rsvpDeadline: rsvpDeadline,
        reminderIntervalHours: reminderIntervalHours,
        rsvpTimeline: stagedTimeline ? BandEvent.stagedRsvpTimeline : null,
        responses: widget.existingEvent?.responses ??
            (widget.existingGroupEvents != null && widget.existingGroupEvents!.isNotEmpty
                ? widget.existingGroupEvents!.first.responses
                : {}),
        rehearsals: schedule,
        excludedMemberIds: _excludedMemberIds.toList(),
        externalInvitees: updatedInvitees,
        latitude: _canonicalLocation?.latitude,
        longitude: _canonicalLocation?.longitude,
        locationPrecision: _canonicalLocation?.precision.name ?? 'exact',
        city: _canonicalLocation?.locationLabel,
        placeId: _canonicalLocation?.placeId,
        locationStatus: _canonicalLocation?.status.name,
        substituteAssignments: widget.existingEvent?.substituteAssignments ?? {},
      );
      final savedEventId = await appState.firebaseService.saveBandEventAsync(
        widget.bandId,
        newEvent,
        createEventChat: _createEventRoom && (_existingEventId?.isNotEmpty != true),
      );
      // Publish targeted subrequests via publishSubRequestGroupAsync
      if (newSubRequests.isNotEmpty) {
        final bandInfo = await appState.firebaseService.getBandInfoAsync(widget.bandId);
        final effectiveBandName = bandInfo?.name ?? appState.activeBandName ?? 'Band';
        final requestGroupId = 'reqgrp_${widget.bandId}_${savedEventId}_$nowMs';
        try {
          await appState.firebaseService.publishSubRequestGroupAsync(
            bandId: widget.bandId,
            requestGroupId: requestGroupId,
            requests: newSubRequests,
            bandName: effectiveBandName,
          );
        } catch (e) {
          debugPrint('[CreateEventPage] Error publishing subrequests: $e');
        }
      }
      // Cleanup subrequests if existing event had subs removed
      if (widget.existingEvent != null) {
        final creatorId = appState.currentUserId ?? '';
        for (final entry in widget.existingEvent!.externalInvitees.entries) {
          if (!_externalInvitees.containsKey(entry.key)) {
            final oldSubReqId = entry.value.subRequestId;
            if (oldSubReqId != null && oldSubReqId.isNotEmpty) {
              try {
                await appState.firebaseService.deleteSubRequestAsync(creatorId, oldSubReqId);
              } catch (e) {
                debugPrint('[CreateEventPage] Error deleting removed subrequest $oldSubReqId: $e');
              }
            }
          }
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Event published successfully!"),
            backgroundColor: AppTheme.success,
          ),
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      debugPrint("Error saving band event: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Failed to create event: Please try again."),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Widget _buildAddScheduleEventButton() {
    if (_partCount >= 6) {
      return Text(
        'Maximum 6 events per Event Schedule.',
        style: GoogleFonts.inter(color: AppTheme.textSecondary, fontSize: 12),
      );
    }
    return FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: AppTheme.success,
        foregroundColor: const Color(0xFF0D1520),
        textStyle: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.bold),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        minimumSize: const Size(double.infinity, 50),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      ),
      icon: const Icon(Icons.add, size: 22),
      label: Text(_partCount == 0 ? 'Add Event' : 'Add Another Event Part', textAlign: TextAlign.center),
      onPressed: _draft?.touched == false || _pendingPart?.touched == false ? null : () => _addNext(),
    );
  }

  // The preset starts reminders at 48 hours. A custom 48-hour window
  // or an older event with a 48-hour deadline does not use this timeline.
  bool get _usesStagedRsvp =>
      _originalEvent?.rsvpTimeline == BandEvent.stagedRsvpTimeline ||
      (_originalEvent == null && _requireResponse && !_isCustomReminderHours &&
          _responseWindowMinutes == 48 * 60);

  // The text field retains its value when a preset is selected and then deselected.
  int? get _selectedResponseMinutes {
    if (!_isCustomReminderHours) return _responseWindowMinutes;
    final hours = int.tryParse(_customReminderController.text.trim());
    return hours != null && hours > 0 ? hours * 60 : null;
  }

  String? get _rsvpSummary {
    if (!_requireResponse) return 'RSVP is not required for this event.';
    if (_usesStagedRsvp) {
      return 'After publication:\n'
          '48 hours · First reminder\n'
          '72 hours · Final reminder\n'
          '84 hours · RSVP closes';
    }
    final minutes = _selectedResponseMinutes;
    if (minutes == null) return null;
    if (minutes == _keepSavedDeadline) {
      final deadline = DateTime.fromMillisecondsSinceEpoch(_savedTimestampDeadline!);
      final formatted = DateFormat('d MMM yyyy, HH:mm').format(deadline);
      return 'RSVP closes on $formatted.';
    }
    if (minutes == 0) return 'No automatic RSVP deadline.';
    final hours = minutes ~/ 60;
    final duration = minutes % 60 == 0
        ? (hours == 1 ? '1 hour' : '$hours hours')
        : '$minutes minutes';
    return 'RSVP closes $duration after publication.';
  }

  void _showRsvpReminderManual() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('RSVP Reminder Manual'),
        scrollable: true,
        content: const Text(
          'For new events using the 48 hours preset, reminders go only to people who still need to respond.\n\n'
          'After the First Deadline has passed, a First Automatic Reminder is sent. '
          'The response deadline for this reminder is 50% shorter than the original deadline.\n\n'
          'If no response is received before the First Automatic Reminder deadline, '
          'a Final Reminder is sent. The response deadline for the Final Reminder is 50% shorter '
          'than the previous reminder deadline.\n\n'
          'Example:\n'
          '• First Deadline: 48 hours\n'
          '• First Automatic Reminder deadline: 24 hours (50% shorter)\n'
          '• Final Reminder deadline: 12 hours (50% shorter than the previous deadline)\n\n'
          'RSVP closes 84 hours after publication. Other presets and older events keep their own deadlines.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GradientScaffold(
      appBar: const CustomTopBar(
        title: 'Create Event',
        showBack: true,
      ),
      body: SafeArea(
        child: _isLoadingRole
            ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryAccent))
            : _isSaving
                ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryAccent))
                : Form(
                key: _formKey,
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                  // Keep the entire form mounted so off-screen validators run.
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                    Text(
                      'CREATE EVENT',
                      style: GoogleFonts.outfit(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        letterSpacing: 1.5,
                      ),
                    ),
                    if (_bandName != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _bandName!,
                        style: GoogleFonts.outfit(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.primaryAccent,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _titleController,
                      builder: (context, value, _) {
                        final showQuotes = value.text.trim().isNotEmpty;
                        return TextFormField(
                          controller: _titleController,
                          style: GoogleFonts.inter(color: Colors.white),
                          decoration: InputDecoration(
                            labelText: 'Main Event Name',
                            hintText: 'Single or Multiple Event(s) Main Name',
                          hintMaxLines: 2,
                            prefixText: showQuotes ? '“' : null,
                            suffixText: showQuotes ? '”' : null,
                            helperText: 'Use for a single gig, tour, project or season planning.',
                            helperMaxLines: 2,
                          ),
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Please enter an event title';
                            }
                            return null;
                          },
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _descriptionController,
                      style: GoogleFonts.inter(color: Colors.white),
                      maxLines: 3,
                      decoration: InputDecoration(
                        labelText: 'Main Event Description',
                        hintText: 'Single or Multiple Event(s) Description',
                        hintMaxLines: 2,
                        helperText: _partCount > 1 ? 'Shared by all dates' : null,
                        alignLabelWithHint: true,
                      ),
                    ),
                    const SizedBox(height: 16),
                    // Older events without schedule entries can still be edited.
                    if (_showsLegacyEventFields) ...[
                      LocationPickerField(
                        controller: _locationController,
                        initialLocation: _canonicalLocation,
                        onLocationChanged: (loc) {
                          setState(() {
                            _canonicalLocation = loc;
                          });
                        },
                      ),
                      EventAddressFieldLink(controller: _locationController),
                      const SizedBox(height: 20),
                    ],
                    // Event schedule
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppTheme.cardBackground,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFF2E2A4E), width: 1),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Row(
                                  children: [
                                    const Icon(Icons.schedule_rounded, color: AppTheme.primaryAccent, size: 20),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        'EVENT SCHEDULE',
                                        style: GoogleFonts.outfit(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: AppTheme.primaryAccent,
                                          letterSpacing: 1.1,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (_partCount > 0)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppTheme.primaryAccent.withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    '${_partCount} Event${_partCount == 1 ? '' : 's'}',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          if (_rehearsals.isNotEmpty && _draft == null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text(_formattedAutoDateRange),
                            ),
                          if (_rehearsals.isNotEmpty) ...[
                            ...List.generate(_rehearsals.length, (index) {
                              if (_draft?.editIndex == index) return _buildPartEditor(_draft!);
                              final rehearsal = _rehearsals[index];
                              final parsedDate = DateTime.tryParse(rehearsal.date);
                              final dateFormatted = parsedDate != null
                                  ? DateFormat('EEEE, MMM d').format(parsedDate)
                                  : rehearsal.date;
                              final sessionType = rehearsal.type.isNotEmpty ? rehearsal.type : 'Event';
                              return Container(
                                key: ValueKey(rehearsal.id),
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF141029),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: const Color(0xFF2E2A4E)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(children: [
                                      Expanded(child: Text(
                                        _partCount > 1 ? 'EVENT ${index + 1}' : 'EVENT',
                                        style: GoogleFonts.inter(fontSize: 12,
                                          color: AppTheme.primaryAccent, fontWeight: FontWeight.bold),
                                      )),
                                      if (_draft == null && _partCount < 6)
                                        IconButton(
                                          tooltip: 'Duplicate Event',
                                          icon: const Icon(Icons.copy_rounded, size: 18),
                                          onPressed: () => _replaceDraft(_newDraft(copy: rehearsal)),
                                        ),
                                      IconButton(
                                        tooltip: 'Edit Event',
                                        icon: const Icon(Icons.edit_outlined, color: AppTheme.primaryAccent, size: 18),
                                        onPressed: () => _editPart(index),
                                      ),
                                      if (_draft == null)
                                        IconButton(
                                          tooltip: 'Remove from schedule',
                                          icon: const Icon(Icons.delete_outline, color: AppTheme.danger, size: 18),
                                          onPressed: () {
                                            setState(() {
                                              _rehearsals.removeAt(index);
                                              _updateDateRangeFromRehearsals();
                                              if (_rehearsals.isEmpty && _originalEvent == null) {
                                                _draft = _newDraft();
                                              }
                                            });
                                          },
                                        ),
                                    ]),
                                          if (rehearsal.title.isNotEmpty) ...[
                                            Text(
                                              rehearsal.title,
                                              style: GoogleFonts.inter(
                                                fontSize: 13,
                                                color: Colors.white,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              '$sessionType · $dateFormatted (${rehearsal.startTime} - ${rehearsal.endTime})',
                                              style: GoogleFonts.inter(
                                                fontSize: 11,
                                                color: AppTheme.textSecondary,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                          ] else ...[
                                            Text(
                                              '$sessionType · $dateFormatted (${rehearsal.startTime} - ${rehearsal.endTime})',
                                              style: GoogleFonts.inter(
                                                fontSize: 12,
                                                color: Colors.white,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                          if (rehearsal.venue.isNotEmpty || rehearsal.location.isNotEmpty) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              '@ ${[rehearsal.venue, rehearsal.location].where((value) => value.isNotEmpty).join(' · ')}',
                                              style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textSecondary),
                                            ),
                                          ],
                                          if (rehearsal.description.isNotEmpty &&
                                              (_partCount > 1 || !_usesMainDescription(rehearsal))) ...[
                                            const SizedBox(height: 2),
                                            ExpansionTile(
                                              dense: true,
                                              tilePadding: EdgeInsets.zero,
                                              childrenPadding: const EdgeInsets.only(bottom: 8),
                                              title: Text('Event Part Description',
                                                style: GoogleFonts.inter(fontSize: 11, color: Colors.white70)),
                                              children: [
                                                Align(
                                                  alignment: Alignment.centerLeft,
                                                  child: Text(rehearsal.description,
                                                    style: GoogleFonts.inter(fontSize: 11, color: Colors.white70)),
                                                ),
                                              ],
                                            ),
                                          ],
                                  ],
                                ),
                              );
                            }),
                            const SizedBox(height: 8),
                          ],
                          if (_draft != null && _draft!.editIndex == null)
                            _buildPartEditor(_draft!),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                      if (_hasSchedule && !_editingPart) ...[
                        Text('EVENT SETTINGS', style: GoogleFonts.outfit(
                          fontWeight: FontWeight.bold, letterSpacing: 1.1,
                          color: AppTheme.primaryAccent,
                        )),
                        const SizedBox(height: 4),
                        const Text('These settings apply to the entire schedule.',
                          style: TextStyle(color: AppTheme.textSecondary)),
                        const SizedBox(height: 12),
                    _buildPaymentFields(),
                    const SizedBox(height: 16),
                    // 7. Edit Band Members Section (Expandable)
                    _buildEditBandMembersCard(),
                    // 8. RSVP Deadlines Selector
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppTheme.cardBackground,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFF2E2A4E), width: 1),
                      ),
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          expandedCrossAxisAlignment: CrossAxisAlignment.start,
                          initiallyExpanded: true,
                          maintainState: true,
                          title: Text('RSVP Deadlines', style: GoogleFonts.inter(
                            fontSize: 15, color: Colors.white, fontWeight: FontWeight.bold,
                          )),
                          children: [
                          const SizedBox(height: 6),
                          Text(
                            'Response Time Settings:',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: AppTheme.textSecondary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 6),
                          DropdownButtonFormField<int>(
                            value: _isCustomReminderHours ? _customHours : _responseWindowMinutes,
                            isExpanded: true,
                            dropdownColor: const Color(0xFF16132D),
                            style: GoogleFonts.inter(color: Colors.white, fontSize: 14),
                            decoration: const InputDecoration(
                              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              border: OutlineInputBorder(),
                            ),
                            items: [
                              const DropdownMenuItem(value: _customHours, child: Text('Set your own time', overflow: TextOverflow.ellipsis)),
                              if (_savedTimestampDeadline case final int deadline)
                                DropdownMenuItem(
                                  value: _keepSavedDeadline,
                                  child: Text(
                                    'Keep saved deadline (${DateFormat('d MMM, HH:mm').format(DateTime.fromMillisecondsSinceEpoch(deadline))})',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              for (final preset in _responsePresets.entries)
                                DropdownMenuItem(
                                  value: preset.key,
                                  child: Text(
                                    preset.value,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              const DropdownMenuItem(value: 0, child: Text('No automatic reminder', overflow: TextOverflow.ellipsis)),
                            ],
                            onChanged: _originalEvent?.rsvpTimeline == BandEvent.stagedRsvpTimeline
                                ? null
                                : (val) {
                              if (val != null) {
                                setState(() {
                                  if (val == _customHours) {
                                    _isCustomReminderHours = true;
                                  } else {
                                    _isCustomReminderHours = false;
                                    _responseWindowMinutes = val;
                                  }
                                });
                              }
                            },
                          ),
                          if (_isCustomReminderHours) ...[
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _customReminderController,
                              keyboardType: TextInputType.number,
                              style: GoogleFonts.inter(color: Colors.white),
                              decoration: const InputDecoration(
                                labelText: 'Set hours here',
                                hintText: 'e.g. 48, 24, 12',
                                prefixIcon: Icon(Icons.timer_outlined, color: AppTheme.textSecondary),
                                suffixText: 'hours',
                                suffixStyle: TextStyle(color: AppTheme.textSecondary),
                              ),
                              validator: (value) {
                                if (_isCustomReminderHours) {
                                  if (value == null || value.trim().isEmpty) {
                                    return 'Please enter response window in hours';
                                  }
                                  final parsed = int.tryParse(value.trim());
                                  if (parsed == null || parsed <= 0) {
                                    return 'Please enter a valid positive number';
                                  }
                                }
                                return null;
                              },
                              onChanged: (_) => setState(() {}),
                            ),
                          ],
                          if (_rsvpSummary case final String summary) ...[
                            const SizedBox(height: 8),
                            Text(
                              summary,
                              style: GoogleFonts.inter(
                                fontSize: 13, height: 1.5, color: AppTheme.textSecondary,
                              ),
                            ),
                          ],
                          TextButton.icon(
                            onPressed: _showRsvpReminderManual,
                            icon: const Icon(Icons.info_outline, size: 18),
                            label: const Text('RSVP Reminder Manual'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    // 9. Temporary Event Chat Switch
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: AppTheme.cardBackground,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _createEventRoom ? AppTheme.primaryAccent.withOpacity(0.5) : const Color(0xFF2E2A4E),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.forum_outlined, color: AppTheme.primaryAccent, size: 18),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        'Create Event Chat',
                                        style: GoogleFonts.inter(
                                          fontSize: 15,
                                          color: Colors.white,
                                          fontWeight: FontWeight.w600,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Create a temporary chat room for attending members & approved subs.',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: _createEventRoom,
                            activeColor: AppTheme.primaryAccent,
                            onChanged: (val) {
                              setState(() {
                                _createEventRoom = val;
                              });
                            },
                          ),
                        ],
                      ),
                    ),
                      ] else if (!_hasSchedule)
                        const Text('Confirm the suggested date and times to see payment, members and RSVP settings.'),
                    const SizedBox(height: 16),
                    _buildAddScheduleEventButton(),
                    const SizedBox(height: 16),
                    // 10. Save Button
                    AnimatedTapDetector(
                      onTap: _saveEvent,
                      child: Container(
                        height: 52,
                        decoration: BoxDecoration(
                          gradient: AppTheme.primaryGradient,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Center(
                          child: Text(
                            "Publish Event",
                            style: GoogleFonts.inter(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    ],
                  ),
                  ],
                ),
              ),
      ),
    );
  }
}

// Only one schedule entry is edited at a time. Nothing is persisted until Publish.
class _ScheduleDraft {
  final int? editIndex;
  final EventRehearsal? source;
  final title = TextEditingController();
  final venue = TextEditingController();
  final location = TextEditingController();
  final description = TextEditingController();
  DateTime date;
  TimeOfDay start;
  TimeOfDay end;
  String type;
  bool touched;
  CanonicalLocation? selectedPin;
  bool clearPin;
  bool visibilityChanged = false;

  // The picker and the save path must agree about which address owns the pin.
  EventRehearsal? get savedLocation {
    final part = source;
    if (clearPin || part == null ||
        LocationService.eventAddressKey(location.text) != LocationService.eventAddressKey(part.location) ||
        !LocationService.isValidCoordinate(part.latitude, part.longitude)) {
      return null;
    }
    return part;
  }

  CanonicalLocation? get exactPin {
    if (selectedPin != null) return selectedPin;
    final part = savedLocation;
    if (part == null || part.locationPrecision == 'city') return null;
    return CanonicalLocation.exact(
      locationLabel: part.location,
      latitude: part.latitude!,
      longitude: part.longitude!,
      placeId: part.placeId,
    );
  }

  _ScheduleDraft({
    required this.date,
    required this.start,
    required this.end,
    this.editIndex,
    this.source,
  }) : type = source?.type ?? 'Rehearsal',
       touched = source != null,
       clearPin =
           source?.location.isNotEmpty == true &&
           source?.locationStatus == LocationResolutionStatus.unresolved.name &&
           !LocationService.isValidCoordinate(source?.latitude, source?.longitude) {
    title.text = source?.title ?? '';
    venue.text = source?.venue ?? '';
    location.text = source?.location ?? '';
    description.text = source?.description ?? '';
  }

  void dispose() {
    title.dispose();
    venue.dispose();
    location.dispose();
    description.dispose();
  }
}

class _AddEventGuestSheet extends StatefulWidget {
  final List<UserProfile> allUsers;
  final Set<String> existingBandMemberIds;
  final Map<String, ExternalInvitee> currentExternalInvitees;
  final Function(ExternalInvitee invitee, UserProfile? profile) onGuestAdded;
  const _AddEventGuestSheet({
    required this.allUsers,
    required this.existingBandMemberIds,
    required this.currentExternalInvitees,
    required this.onGuestAdded,
  });
  @override
  State<_AddEventGuestSheet> createState() => _AddEventGuestSheetState();
}
class _AddEventGuestSheetState extends State<_AddEventGuestSheet> {
  final _searchController = TextEditingController();
  String _searchQuery = '';
  final Set<String> _addedUserIds = {};
  @override
  void initState() {
    super.initState();
    _addedUserIds.addAll(widget.currentExternalInvitees.keys);
  }
  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final query = _searchQuery.trim().toLowerCase();
    final filteredUsers = widget.allUsers.where((u) {
      final uid = u.userId;
      if (uid == null || uid.isEmpty) return false;
      if (widget.existingBandMemberIds.contains(uid)) return false;
      if (query.isEmpty) return true;
      return CatalogueProfiles.matchesUserQuery(u, query);
    }).toList();
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Add Sub for this Event',
                  style: GoogleFonts.outfit(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: AppTheme.textSecondary),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Search Bar
            TextField(
              controller: _searchController,
              style: GoogleFonts.inter(color: Colors.white),
              decoration: InputDecoration(
                hintText: 'Search by name, nickname, skill, city...',
                hintStyle: GoogleFonts.inter(color: AppTheme.textSecondary, fontSize: 13),
                prefixIcon: const Icon(Icons.search, color: AppTheme.textSecondary),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, color: AppTheme.textSecondary, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: const Color(0xFF141029),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
                ),
              ),
              onChanged: (val) => setState(() => _searchQuery = val),
            ),
            const SizedBox(height: 14),
            Text(
              'REGISTERED MUSICIANS (${filteredUsers.length})',
              style: GoogleFonts.outfit(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: AppTheme.textSecondary,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 8),
            // Search results list
            Expanded(
              child: filteredUsers.isEmpty
                  ? Center(
                      child: Text(
                        _searchQuery.isEmpty ? 'No other musicians available' : 'No matching musicians found',
                        style: GoogleFonts.inter(color: AppTheme.textSecondary, fontSize: 13),
                      ),
                    )
                  : ListView.builder(
                      itemCount: filteredUsers.length,
                      itemBuilder: (context, index) {
                        final user = filteredUsers[index];
                        final uid = user.userId!;
                        final isAlreadyAdded = _addedUserIds.contains(uid);
                        final name = user.displayName ?? user.nickname ?? 'Musician';
                        final inst = user.instruments.isNotEmpty ? user.instruments.join(', ') : 'Musician';
                        final initial = name.isNotEmpty ? name.substring(0, 1).toUpperCase() : 'M';
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF141029),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isAlreadyAdded ? AppTheme.primaryAccent.withOpacity(0.5) : const Color(0xFF2E2A4E),
                            ),
                          ),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 18,
                                backgroundColor: AppTheme.primaryAccent.withOpacity(0.2),
                                child: Text(
                                  initial,
                                  style: GoogleFonts.inter(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.primaryAccent,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      name,
                                      style: GoogleFonts.inter(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                      ),
                                    ),
                                    if (inst.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        inst,
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          color: AppTheme.textSecondary,
                                        ),
                                      ),
                                    ],
                                    if (user.location != null && user.location!.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Row(
                                        children: [
                                          const Icon(Icons.location_on_outlined, size: 11, color: AppTheme.textSecondary),
                                          const SizedBox(width: 2),
                                          Text(
                                            user.location!,
                                            style: GoogleFonts.inter(
                                              fontSize: 10,
                                              color: AppTheme.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (isAlreadyAdded)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: AppTheme.primaryAccent.withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.check, color: AppTheme.primaryAccent, size: 14),
                                      const SizedBox(width: 4),
                                      Text(
                                        'Added',
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: AppTheme.primaryAccent,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              else
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppTheme.primaryAccent,
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                    minimumSize: Size.zero,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  onPressed: () {
                                    final resolvedInst = _substituteInstrument(user);
                                    if (resolvedInst == null) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text('This musician needs another skill or instrument to be invited as a substitute.'),
                                          backgroundColor: AppTheme.danger,
                                        ),
                                      );
                                      return;
                                    }
                                    final invitee = ExternalInvitee(
                                      userId: uid,
                                      displayName: name,
                                      instrument: resolvedInst,
                                      status: 'pending',
                                      invitedAt: DateTime.now().millisecondsSinceEpoch,
                                      source: 'subRequest',
                                    );
                                    setState(() {
                                      _addedUserIds.add(uid);
                                    });
                                    widget.onGuestAdded(invitee, user);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text('$name added as sub for this event!'),
                                        duration: const Duration(seconds: 2),
                                        backgroundColor: AppTheme.success,
                                      ),
                                    );
                                  },
                                  child: Text(
                                    '+ Add',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
