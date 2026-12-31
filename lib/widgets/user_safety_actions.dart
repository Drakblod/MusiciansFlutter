import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/app_state.dart';
import '../services/storage_media_service.dart';
import '../utils/private_file_download.dart';
import 'audio_snippet_player.dart';
import 'privacy_policy_link.dart';

class ReportAction extends StatelessWidget {
  const ReportAction({
    super.key,
    required this.kind,
    required this.itemId,
    this.containerId,
    this.eventId,
    this.scheduleItemId,
    this.audioSource,
    this.tooltip = 'Report message',
    this.compact = false,
  });

  final String kind;
  final String? itemId;
  final String? containerId;
  final String? eventId;
  final String? scheduleItemId;
  final String? audioSource;
  final String tooltip;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final id = itemId;
    if (id == null || id.isEmpty) return const SizedBox.shrink();
    final uid = context.watch<AppState>().currentUserId;
    if (uid == null) return const SizedBox.shrink();
    void onPressed() => showDialog<void>(
      context: context,
      builder: (_) => _ReportDialog(
        kind,
        id,
        containerId,
        uid,
        eventId,
        scheduleItemId,
        audioSource,
      ),
    );
    if (compact) {
      return IconButton(
        tooltip: tooltip,
        icon: const Icon(Icons.flag_outlined, size: 18),
        onPressed: onPressed,
      );
    }
    return TextButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.flag_outlined),
      label: Text(kind == 'map_audio' ? 'Report Audio' : 'Report'),
    );
  }
}

class _ReportDialog extends StatefulWidget {
  const _ReportDialog(
    this.kind,
    this.itemId,
    this.containerId,
    this.reporter,
    this.eventId,
    this.scheduleItemId,
    this.audioSource,
  );

  final String kind;
  final String itemId;
  final String? containerId;
  final String reporter;
  final String? audioSource;
  final String? eventId;
  final String? scheduleItemId;

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  static const _reasons = {
    'harassment': 'Harassment or abuse',
    'offensive': 'Offensive content',
    'spam': 'Spam',
    'fraud': 'Scam or fraud',
    'privacy': 'Privacy concern',
    'other': 'Other',
  };
  final _note = TextEditingController();
  String? _reason;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final reason = _reason;
    if (reason == null || _sending) return;
    final messenger = ScaffoldMessenger.of(context);
    final app = context.read<AppState>();
    if (app.currentUserId != widget.reporter) {
      setState(() => _error = 'Your session changed. Reopen this report.');
      return;
    }
    final service = app.firebaseService;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await service.userSafetyAsync('report', {
        'kind': widget.kind,
        if (widget.kind == 'map_audio') 'source': widget.audioSource,
        'id': widget.itemId,
        if (widget.containerId != null) 'containerId': widget.containerId,
        if (widget.eventId != null) 'eventId': widget.eventId,
        if (widget.scheduleItemId != null)
          'scheduleItemId': widget.scheduleItemId,
        'reason': reason,
        if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
      });
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('Report received. Thank you.')),
      );
    } on FirebaseFunctionsException catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = error.code == 'not-found'
            ? 'This content is no longer available to report.'
            : 'Could not send the report. Please try again.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = 'Could not send the report. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.kind == 'map_audio' ? 'Report Audio' : 'Report content'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Your report is shared with the moderation team.'),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Reason'),
          items: [
            if (widget.kind == 'map_audio')
              const DropdownMenuItem(
                value: 'copyright',
                child: Text('Copyright infringement'),
              ),
            for (final entry in _reasons.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: _sending
              ? null
              : (value) => setState(() => _reason = value),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _note,
          enabled: !_sending,
          maxLength: 500,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'Note (optional)'),
        ),
        if (_error != null) Text(_error!),
      ],
    ),
    actions: [
      TextButton(
        onPressed: _sending ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _reason == null || _sending ? null : _submit,
        child: Text(_sending ? 'Sending…' : 'Report'),
      ),
    ],
  );
}

Future<void> confirmBlockUser(BuildContext context, String userId) async {
  final app = context.read<AppState>();
  final session = app.currentUserId;
  if (session == null || session == userId) return;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Block user?'),
      content: const Text(
        'Neither of you can send direct messages to the other. You may still '
        'see each other’s messages in shared chats. Shared bands, events and '
        'existing agreements stay available. Unblock at any time in Settings.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Block user'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted || app.currentUserId != session)
    return;
  try {
    await app.firebaseService.userSafetyAsync('block', {'userId': userId});
    if (context.mounted && app.currentUserId == session) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('User blocked.')));
    }
  } catch (_) {
    if (context.mounted && app.currentUserId == session) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not block this user. Please try again.'),
        ),
      );
    }
  }
}

class SafetySettingsPage extends StatefulWidget {
  const SafetySettingsPage({super.key});

  @override
  State<SafetySettingsPage> createState() => _SafetySettingsPageState();
}

class _SafetySettingsPageState extends State<SafetySettingsPage> {
  static const supportUrl = String.fromEnvironment(
    'MODERATION_SUPPORT_URL',
    defaultValue: 'mailto:musiciansapp.support@gmail.com',
  );
  Future<Map<String, dynamic>>? _blocks;
  Future<Map<String, dynamic>>? _role;
  String? _uid;
  String? _working;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = context.watch<AppState>();
    if (_uid == app.currentUserId && _blocks != null) return;
    _uid = app.currentUserId;
    _blocks = _uid == null
        ? null
        : app.firebaseService.userSafetyAsync('blocks');
    _role = _uid == null ? null : app.firebaseService.userSafetyAsync('status');
  }

  Future<void> _unblock(String userId) async {
    final app = context.read<AppState>();
    final uid = app.currentUserId;
    setState(() => _working = userId);
    try {
      await app.firebaseService.userSafetyAsync('unblock', {'userId': userId});
      if (mounted && app.currentUserId == uid) {
        setState(() => _blocks = app.firebaseService.userSafetyAsync('blocks'));
      }
    } catch (_) {
      if (mounted && app.currentUserId == uid) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not unblock this user.')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final contact = Uri.tryParse(supportUrl);
    final validContact =
        contact != null &&
        ((contact.scheme == 'https' && contact.hasAuthority) ||
            (contact.scheme == 'mailto' && contact.path.isNotEmpty));
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(title: const Text('Help & Support')),
      body: ListView(
        children: [
          const ListTile(
            title: Text('Report a concern'),
            subtitle: Text(
              'Use Report on the content you want the moderation team to review.',
            ),
          ),
          if (validContact)
            ListTile(
              title: const Text('Contact support'),
              subtitle: contact.scheme == 'mailto' ? Text(contact.path) : null,
              leading: const Icon(Icons.support_agent),
              onTap: () async {
                try {
                  if (await launchUrl(contact)) return;
                } catch (_) {
                  // The address stays visible if the device has no mail app.
                }
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Could not open the support contact.'),
                    ),
                  );
                }
              },
            ),
          const Align(
            alignment: Alignment.centerLeft,
            child: PrivacyPolicyLink(),
          ),
          const Divider(),
          const ListTile(title: Text('Blocked users')),
          FutureBuilder<Map<String, dynamic>>(
            future: _blocks,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return ListTile(
                  title: const Text('Could not load blocked users'),
                  trailing: TextButton(
                    onPressed: () => setState(
                      () => _blocks = context
                          .read<AppState>()
                          .firebaseService
                          .userSafetyAsync('blocks'),
                    ),
                    child: const Text('Retry'),
                  ),
                );
              }
              final users = snapshot.data?['users'] as List? ?? const [];
              if (users.isEmpty)
                return const ListTile(title: Text('No blocked users'));
              return Column(
                children: [
                  for (final user in users)
                    ListTile(
                      title: Text(user['name'] as String),
                      trailing: TextButton(
                        onPressed: _working == null
                            ? () => _unblock(user['userId'] as String)
                            : null,
                        child: const Text('Unblock'),
                      ),
                    ),
                ],
              );
            },
          ),
          FutureBuilder<Map<String, dynamic>>(
            future: _role,
            builder: (context, snapshot) => snapshot.data?['moderator'] == true
                ? ListTile(
                    title: const Text('Moderation queue'),
                    subtitle: snapshot.data?['hasPending'] == true
                        ? const Text('Pending items to review')
                        : null,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ModerationPage(),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class ModerationPage extends StatefulWidget {
  const ModerationPage({super.key, this.reportId});
  final String? reportId;

  @override
  State<ModerationPage> createState() => _ModerationPageState();
}

class _ModerationPageState extends State<ModerationPage> {
  Future<Map<String, dynamic>>? _queue;
  String? _uid;
  bool _working = false;

  Future<Map<String, dynamic>> _load() =>
      context.read<AppState>().firebaseService.userSafetyAsync('queue', {
        if (widget.reportId != null) 'reportId': widget.reportId,
      });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final uid = context.watch<AppState>().currentUserId;
    if (uid == _uid && _queue != null) return;
    _uid = uid;
    _queue = uid == null ? null : _load();
  }

  Future<void> _process(Map item, String decision) async {
    final uid = _uid;
    final removeAudio = item['kind'] == 'map_audio' && decision == 'hide';
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(removeAudio ? 'Remove Audio?' : 'Confirm $decision'),
        content: removeAudio
            ? const Text(
                'This recording will stop playing on every pin that uses it. Events and requests will stay published.',
              )
            : null,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted || uid != _uid || _working) return;
    setState(() => _working = true);
    try {
      await context.read<AppState>().firebaseService.userSafetyAsync('review', {
        'reportId': item['id'],
        'decision': decision,
      });
      if (mounted && uid == _uid) setState(() => _queue = _load());
    } catch (_) {
      if (mounted && uid == _uid) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not complete the moderation action.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _listen(Map item) async {
    final uid = _uid;
    setState(() => _working = true);
    try {
      final id = item['itemId'] as String;
      final bytes = await StorageMediaService().reportedAudio(
        id,
        item['id'] as String,
      );
      if (!mounted || uid != _uid) return;
      final evidence = item['evidence'] as Map;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(evidence['trackTitle'] as String? ?? 'Reported audio'),
          content: SizedBox(
            width: 340,
            child: AudioSnippetPlayer(
              audioUrl: id,
              bytes: bytes,
              mimeType: evidence['contentType'] as String?,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (_) {
      if (!mounted || uid != _uid) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Recording unavailable. Refresh the queue.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _download(Map item, Map evidence) async {
    try {
      final bytes = await StorageMediaService().download(
        item['itemId'] as String,
        moderationReview: true,
      );
      if (!mounted) return;
      final name = evidence['fileName'] as String? ?? 'Pending upload';
      if ((evidence['contentType'] as String? ?? '').startsWith('image/')) {
        await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: Text(name),
            content: Image.memory(
              bytes,
              errorBuilder: (_, _, _) =>
                  const Text('Image could not be decoded.'),
            ),
          ),
        );
      } else {
        await savePrivateFile(bytes, name);
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open this upload.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surface,
    appBar: AppBar(
      title: const Text('Moderation queue'),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _working ? null : () => setState(() => _queue = _load()),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<Map<String, dynamic>>(
      future: _queue,
      builder: (context, state) {
        if (state.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (state.hasError)
          return const Center(child: Text('Queue unavailable.'));
        final items = state.data?['items'] as List? ?? const [];
        if (items.isEmpty) {
          return Center(
            child: Text(
              widget.reportId == null
                  ? 'No pending reports or uploads.'
                  : 'This report is no longer pending.',
            ),
          );
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final item in items.cast<Map>())
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(switch (item['kind']) {
                        'map_audio' => 'Reported Map View audio',
                        'event_rsvp_note' => 'Event RSVP note',
                        'schedule_rsvp_note' => 'Performance RSVP note',
                        'guest_rsvp_note' => 'Guest RSVP note',
                        _ => item['kind'].toString(),
                      }, style: Theme.of(context).textTheme.titleMedium),
                      if (item['context'] case final Map reportContext)
                        Text(
                          [
                            reportContext['eventTitle'],
                            reportContext['performanceTitle'],
                            reportContext['performanceDate'],
                          ].whereType<String>().join(' · '),
                        ),
                      if (item['reason'] != null)
                        Text(
                          item['reason'] == 'copyright'
                              ? 'Copyright infringement'
                              : item['reason'].toString(),
                        ),
                      if (item['note'] != null)
                        Text(
                          item['kind'] == 'map_audio'
                              ? 'Report note: ${item['note']}'
                              : item['note'].toString(),
                        ),
                      if (item['kind'] == 'map_audio') ...[
                        Text(
                          item['evidence']['trackTitle'] as String? ??
                              'Audio Track',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        if (item['evidence']['trackInfo'] case final String info
                            when info.isNotEmpty)
                          Text(info),
                      ] else
                        for (final entry
                            in (item['evidence'] as Map? ?? const {}).entries)
                          Text('${entry.key}: ${entry.value}'),
                      Wrap(
                        children: [
                          if (item['type'] == 'media') ...[
                            TextButton(
                              onPressed: () => _download(
                                item,
                                item['evidence'] as Map? ?? const {},
                              ),
                              child: const Text('Open upload'),
                            ),
                            TextButton(
                              onPressed: _working
                                  ? null
                                  : () => _process(item, 'approve'),
                              child: const Text('Approve'),
                            ),
                            TextButton(
                              onPressed: _working
                                  ? null
                                  : () => _process(item, 'reject'),
                              child: const Text('Reject'),
                            ),
                          ] else ...[
                            if (item['kind'] == 'map_audio')
                              TextButton(
                                onPressed: _working
                                    ? null
                                    : () => _listen(item),
                                child: const Text('Listen to audio'),
                              ),
                            TextButton(
                              onPressed: _working
                                  ? null
                                  : () => _process(item, 'dismiss'),
                              child: const Text('Dismiss'),
                            ),
                            if (item['canHide'] != false)
                              TextButton(
                                onPressed: _working
                                    ? null
                                    : () => _process(item, 'hide'),
                                child: Text(
                                  item['kind'] == 'map_audio'
                                      ? 'Remove Audio'
                                      : 'Hide content',
                                ),
                              ),
                          ],
                          if (item['canSuspend'] == true)
                            TextButton(
                              onPressed: _working
                                  ? null
                                  : () => _process(item, 'suspend'),
                              child: const Text('Suspend account'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}
