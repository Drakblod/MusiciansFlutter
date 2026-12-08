import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../models/user_profile.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';

class CreateMessagesGroupSheet extends StatefulWidget {
  const CreateMessagesGroupSheet({super.key});

  static Future<String?> show(BuildContext context) =>
      showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        isDismissible: false,
        enableDrag: false,
        backgroundColor: AppTheme.cardBackground,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (context) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: const FractionallySizedBox(
            heightFactor: 0.9,
            child: CreateMessagesGroupSheet(),
          ),
        ),
      );

  @override
  State<CreateMessagesGroupSheet> createState() =>
      _CreateMessagesGroupSheetState();
}

class _CreateMessagesGroupSheetState extends State<CreateMessagesGroupSheet> {
  static const _maxInvitees = 49;
  final _name = TextEditingController();
  final _selected = <String>{};
  late final String? _uid;
  List<({String id, String name})> _people = [];
  String _query = '';
  String? _error;
  bool _loading = true;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _uid = context.read<AppState>().currentUserId;
    _loadPeople();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? _displayName(UserProfile profile) {
    for (final name in [profile.displayName, profile.nickname]) {
      final label = name?.trim();
      if (label != null && label.isNotEmpty) return label;
    }
    return null;
  }

  Future<void> _loadPeople() async {
    final state = context.read<AppState>();
    try {
      final profiles = await state.firebaseService.getPublicUserProfilesAsync();
      if (!mounted || state.currentUserId != _uid) return;
      final people = [
        for (final profile in profiles)
          if (profile.userId case final String id)
            if (id.isNotEmpty && id != _uid)
              if (_displayName(profile) case final String name)
                (id: id, name: name),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      setState(() {
        _people = people;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || state.currentUserId != _uid) return;
      setState(() {
        _error = 'Could not load participants. Close and try again.';
        _loading = false;
      });
    }
  }

  Future<void> _create() async {
    final state = context.read<AppState>();
    final name = _name.text.trim();
    if (_submitting ||
        _uid == null ||
        state.currentUserId != _uid ||
        name.isEmpty ||
        _selected.isEmpty) {
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final id = await state.firebaseService
          .createMessagesGroupConversationAsync(
            groupName: name,
            participantIds: _selected.toList(),
          );
      if (mounted && state.currentUserId == _uid) Navigator.pop(context, id);
    } catch (_) {
      if (!mounted || state.currentUserId != _uid) return;
      setState(() {
        _submitting = false;
        _error =
            'Could not create the group. Check your participants and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final sameAccount =
        _uid != null && context.watch<AppState>().currentUserId == _uid;
    final visiblePeople = _people
        .where((person) => person.name.toLowerCase().contains(_query))
        .toList();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'New Group',
                    style: GoogleFonts.outfit(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Cancel',
                  onPressed: _submitting && sameAccount
                      ? null
                      : () => Navigator.pop(context),
                  icon: const Icon(Icons.close, color: Colors.white70),
                ),
              ],
            ),
            if (!sameAccount)
              const Text('Your session changed.')
            else ...[
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Column(
                        children: [
                          TextField(
                            controller: _name,
                            enabled: !_submitting,
                            maxLength: 80,
                            style: const TextStyle(color: Colors.white),
                            decoration: const InputDecoration(
                              labelText: 'Group name',
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                          TextField(
                            enabled: !_loading && !_submitting,
                            style: const TextStyle(color: Colors.white),
                            decoration: const InputDecoration(
                              labelText: 'Search participants',
                              prefixIcon: Icon(Icons.search),
                            ),
                            onChanged: (value) => setState(
                              () => _query = value.trim().toLowerCase(),
                            ),
                          ),
                          if (_error != null)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                _error!,
                                style: const TextStyle(color: AppTheme.danger),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (_loading)
                      const SliverToBoxAdapter(
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (visiblePeople.isEmpty)
                      const SliverToBoxAdapter(
                        child: Center(child: Text('No matching participants.')),
                      )
                    else
                      SliverList.builder(
                        itemCount: visiblePeople.length,
                        itemBuilder: (_, index) {
                          final person = visiblePeople[index];
                          final selected = _selected.contains(person.id);
                          return CheckboxListTile(
                            key: ValueKey(person.id),
                            title: Text(
                              person.name,
                              style: const TextStyle(color: Colors.white),
                            ),
                            value: selected,
                            onChanged:
                                _submitting ||
                                    (!selected &&
                                        _selected.length >= _maxInvitees)
                                ? null
                                : (checked) => setState(() {
                                    if (checked == true) {
                                      _selected.add(person.id);
                                    } else {
                                      _selected.remove(person.id);
                                    }
                                  }),
                          );
                        },
                      ),
                  ],
                ),
              ),
              Text(
                '${_selected.length} selected',
                style: const TextStyle(color: Colors.white70),
              ),
              ElevatedButton(
                onPressed:
                    _submitting ||
                        _name.text.trim().isEmpty ||
                        _selected.isEmpty
                    ? null
                    : _create,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryAccent,
                  foregroundColor: Colors.white,
                ),
                child: Text(_submitting ? 'Creating…' : 'Create Group'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
