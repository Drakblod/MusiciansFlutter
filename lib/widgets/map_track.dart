import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../services/firebase_service.dart';
import '../services/storage_media_service.dart';
import '../theme/app_theme.dart';
import 'audio_snippet_player.dart';

const _formats = {
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'wav': 'audio/wav',
  'aac': 'audio/aac',
  'ogg': 'audio/ogg',
};

// The filename is only a suggestion. The edited title is sent on publish.
String _suggestedTrackTitle(String fileName) {
  final name = fileName.split(RegExp(r'[/\\]')).last;
  final dot = name.lastIndexOf('.');
  final title = (dot < 0 ? name : name.substring(0, dot)).trim();
  // Firebase limits titles to 120 UTF-16 units. Don't split a visible character.
  if (title.length <= 120) return title;
  final result = StringBuffer();
  for (final character in title.characters) {
    if (result.length + character.length > 120) break;
    result.write(character);
  }
  return result.toString().trimRight();
}

class MapTrackUploadError implements Exception {}

/// Owned by one calendar event or one staffing section, never by a slot.
/// Cache a completed upload across failed publication attempts.
class MapTrackDraft {
  MapTrackDraft({String? existingId}) : _id = existingId;
  String? _id;
  PlatformFile? _file;
  String _title = '';
  String _info = '';
  bool get attached => _id != null || _file != null;
  bool get selected => _file != null;

  void clear() {
    _id = null;
    _file = null;
    _title = '';
    _info = '';
  }

  Future<String?> upload(FirebaseService service, {String? bandId}) async {
    final file = _file;
    if (file == null || _id != null) return _id;
    try {
      final id = await service.uploadMapTrack(
        bytes: file.bytes!,
        fileName: file.name,
        contentType: _formats[file.extension!.toLowerCase()]!,
        title: _title.trim().isEmpty ? 'Audio Track' : _title.trim(),
        info: _info.trim(),
        bandId: bandId,
      );
      if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) throw MapTrackUploadError();
      return _id = id;
    } catch (_) {
      throw MapTrackUploadError();
    }
  }
}

class MapTrackField extends StatefulWidget {
  final MapTrackDraft draft;
  final bool enabled;
  final Future<bool> Function() checkSupport;
  // Edit Band hands the local selection to one new request. Saving band
  // settings never stores the bytes or grants playback access.
  final ValueChanged<MapTrackDraft>? startSubstitute;
  const MapTrackField({
    super.key,
    required this.draft,
    required this.enabled,
    required this.checkSupport,
    this.startSubstitute,
  });

  @override
  State<MapTrackField> createState() => _MapTrackFieldState();
}

class _MapTrackFieldState extends State<MapTrackField> {
  bool _picking = false;
  bool _available = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _checkSupport();
  }

  Future<void> _checkSupport() async {
    try {
      if (await widget.checkSupport() && mounted) {
        setState(() => _available = true);
      }
    } catch (_) {
      // Older backends reject this query. Publishing without audio still works.
    }
  }

  Future<void> _pick() async {
    if (_picking) return;
    final draft = widget.draft;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: _formats.keys.toList(),
        withData: true,
      );
      if (!mounted ||
          !widget.enabled ||
          draft != widget.draft ||
          result == null ||
          result.files.isEmpty) {
        return;
      }
      final file = result.files.single;
      final bytes = file.bytes;
      if (!_formats.containsKey(file.extension?.toLowerCase()) ||
          bytes == null ||
          bytes.isEmpty ||
          bytes.length != file.size ||
          file.size > 10 * 1024 * 1024) {
        setState(() => _error = 'Choose a valid audio file up to 10 MB.');
        return;
      }
      final start = widget.startSubstitute;
      final target = start == null ? draft : MapTrackDraft();
      target.clear();
      target._file = file;
      target._title = _suggestedTrackTitle(file.name);
      start?.call(target);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not open this file. Try again.');
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    if (!_available && !draft.attached) return const SizedBox.shrink();
    final enabled = widget.enabled && !_picking;
    const hint = TextStyle(color: AppTheme.textSecondary, fontSize: 12);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (draft._file case final file?) ...[
          Semantics(
            liveRegion: true,
            child: Row(
              children: [
                const Icon(Icons.check_circle_outline, color: AppTheme.success, size: 18),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Audio selected · ${file.extension!.toUpperCase()}',
                    style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            key: ObjectKey(file),
            enabled: enabled,
            initialValue: draft._title,
            maxLength: 120,
            decoration: const InputDecoration(
              labelText: 'Track Title (Optional)',
            ),
            onChanged: (v) {
              draft._title = v;
              draft._id = null;
            },
          ),
          TextFormField(
            key: ObjectKey(file.bytes),
            enabled: enabled,
            initialValue: draft._info,
            maxLength: 500,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Track Info (Optional)',
            ),
            onChanged: (v) {
              draft._info = v;
              draft._id = null;
            },
          ),
          const Text(
            'Only upload music you have permission to share. Audio is available on this pin after review.',
            style: hint,
          ),
        ] else if (draft.attached)
          const Text(
            'Track attached. Only approved audio plays on the map.',
            style: hint,
          )
        else ...[
          if (widget.startSubstitute != null)
            const Text(
              'Choose audio for a new Substitute request. The file uploads when '
              'you publish the request with Show in Map View on.',
              style: hint,
            ),
          OutlinedButton.icon(
            onPressed: enabled ? _pick : null,
            icon: const Icon(Icons.audio_file_outlined, size: 18),
            label: const Text('Upload Audio'),
          ),
          const Text(
            'Optional · MP3, M4A, WAV, AAC or OGG · Up to 10 MB',
            style: hint,
          ),
        ],
        if (_error != null)
          Text(_error!, style: const TextStyle(color: AppTheme.danger)),
        if (draft.attached)
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: enabled && _available ? _pick : null,
                child: const Text('Replace Audio'),
              ),
              TextButton(
                onPressed: !enabled
                    ? null
                    : () => setState(() {
                        draft.clear();
                        _error = null;
                      }),
                child: const Text('Remove Audio'),
              ),
            ],
          ),
      ],
    );
  }
}

/// Ask for metadata only for the open card. No tokenized audio URL is stored
/// in a feed. The same audience checks apply to metadata and every file part.
class MapTrackPlayer extends StatefulWidget {
  final String id;
  final String source;
  final String targetId;
  final bool autoPlay;
  final StorageMediaService? service;
  const MapTrackPlayer({
    super.key,
    required this.id,
    required this.source,
    required this.targetId,
    required this.autoPlay,
    this.service,
  });

  @override
  State<MapTrackPlayer> createState() => _MapTrackPlayerState();
}

class _MapTrackPlayerState extends State<MapTrackPlayer> {
  late final _service = widget.service ?? StorageMediaService();
  Map<String, dynamic>? _metadata;
  Uint8List? _bytes;
  bool _checking = true;
  bool _loading = false;
  bool _failed = false;
  bool _play = false;

  bool get _approved => _metadata != null &&
      (_metadata!['reviewStatus'] == null || _metadata!['reviewStatus'] == 'approved');

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    if (!_checking) {
      setState(() {
        _checking = true;
        _failed = false;
      });
    }
    try {
      final meta = await _service.trackMetadata(
        widget.id,
        widget.source,
        widget.targetId,
      );
      if (!mounted) return;
      setState(() {
        _checking = false;
        _metadata = meta;
      });
      if (_approved && widget.autoPlay) await _load();
    } on MapTrackAccessDenied {
      _hide();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _metadata = null;
        _checking = false;
        _failed = true;
      });
    }
  }

  void _hide() {
    if (!mounted) return;
    setState(() {
      _metadata = null;
      _bytes = null;
      _checking = false;
      _failed = false;
    });
  }

  @override
  void didUpdateWidget(MapTrackPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.autoPlay && oldWidget.autoPlay) _play = false;
    if (widget.autoPlay &&
        !oldWidget.autoPlay &&
        _approved &&
        _bytes == null) {
      _load();
    }
  }

  Future<void> _load() async {
    if (_loading || !_approved) return;
    setState(() {
      _loading = true;
      _play = true;
      _failed = false;
    });
    try {
      final bytes = await _service.download(
        widget.id,
        source: widget.source,
        targetId: widget.targetId,
      ).timeout(const Duration(seconds: 60));
      if (mounted) setState(() => _bytes = bytes);
    } on MapTrackAccessDenied {
      _hide();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final meta = _metadata;
    if (meta == null && !_checking && !_failed) return const SizedBox.shrink();
    final controls = _controls(meta);
    if (!kIsWeb) return controls;
    // Keep web taps on playback and retry from dismissing the pin through
    // the native Google Maps surface beneath the Flutter card.
    return Stack(
      children: [
        Positioned.fill(
          child: ExcludeSemantics(
            child: HtmlElementView.fromTagName(tagName: 'div', isVisible: false),
          ),
        ),
        controls,
      ],
    );
  }

  Widget _controls(Map<String, dynamic>? meta) {
    if (_checking) return const LinearProgressIndicator();
    if (meta == null || !_approved) {
      final status = meta?['reviewStatus'];
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(
            switch (status) {
              'pending' => 'Audio uploaded · Awaiting approval',
              'rejected' => 'Audio not approved',
              _ => 'Could not load audio.',
            },
            style: const TextStyle(color: AppTheme.textSecondary),
          ),
          if (status != 'rejected')
            TextButton.icon(
              onPressed: _check,
              icon: const Icon(Icons.refresh),
              label: Text(status == 'pending' ? 'Check status' : 'Retry Audio'),
            ),
        ],
      );
    }
    final info = meta['trackInfo'] as String? ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (meta['reviewStatus'] == 'approved')
          const Text('Audio approved', style: TextStyle(color: AppTheme.textSecondary)),
        Text(
          meta['trackTitle'] as String? ?? 'Audio Track',
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (info.isNotEmpty)
          Text(info, style: const TextStyle(color: AppTheme.textSecondary)),
        if (_bytes != null)
          AudioSnippetPlayer(
            audioUrl: widget.id,
            bytes: _bytes,
            mimeType: meta['contentType'] as String?,
            autoPlay: _play,
          )
        else if (_loading)
          const LinearProgressIndicator()
        else
          TextButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.play_arrow),
            label: Text(_failed ? 'Retry Audio' : 'Play Audio'),
          ),
      ],
    );
  }
}
