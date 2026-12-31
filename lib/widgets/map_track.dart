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
    final file = draft._file;
    return _AudioPanel(
      children: [
        if (file != null) ...[
          Semantics(
            liveRegion: true,
            child: _AudioHeading(
              title: 'Audio selected · ${file.extension!.toUpperCase()}',
              detail: _fileSize(file.size),
              selected: true,
            ),
          ),
          const SizedBox(height: 16),
          TextFormField(
            key: ObjectKey(file),
            enabled: enabled,
            initialValue: draft._title,
            style: _fieldStyle,
            maxLength: 120,
            textInputAction: TextInputAction.next,
            decoration: _decoration('Track Name (Optional)', 'Audio Track'),
            onChanged: (v) {
              draft._title = v;
              draft._id = null;
            },
          ),
          const SizedBox(height: 6),
          TextFormField(
            key: ObjectKey(file.bytes),
            enabled: enabled,
            initialValue: draft._info,
            style: _fieldStyle,
            maxLength: 500,
            minLines: 2,
            maxLines: 4,
            decoration: _decoration(
              'Track Info (Optional)',
              'Add credits or a note about the recording',
            ),
            onChanged: (v) {
              draft._info = v;
              draft._id = null;
            },
          ),
          const Text(
            'Only upload music you have permission to share. Audio is available on this pin after review.',
            style: _caption,
          ),
        ] else if (draft.attached)
          const _AudioHeading(
            title: 'Track attached',
            detail: 'Only approved audio plays on the map.',
          )
        else ...[
          if (widget.startSubstitute != null) ...[
            const Text(
              'Choose audio for a new Substitute request. The file uploads when '
              'you publish the request with Show in Map View on.',
              style: _caption,
            ),
            const SizedBox(height: 10),
          ],
          _AudioButton(
            icon: Icons.audio_file_outlined,
            label: 'Upload Audio',
            onPressed: enabled ? _pick : null,
          ),
          const SizedBox(height: 8),
          const Text(
            'Optional · MP3, M4A, WAV, AAC or OGG · Up to 10 MB',
            style: _caption,
            textAlign: TextAlign.center,
          ),
        ],
        if (_error != null)
          Semantics(
            liveRegion: true,
            child: Text(_error!, style: const TextStyle(color: _rose)),
          ),
        if (draft.attached) ...[
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              TextButton(
                style: TextButton.styleFrom(foregroundColor: _lavender),
                onPressed: enabled && _available ? _pick : null,
                child: const Text('Replace Audio'),
              ),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: _rose),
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
      ],
    );
  }

  static const _fieldStyle = TextStyle(color: Colors.white, fontSize: 15);

  InputDecoration _decoration(String label, String hint) => InputDecoration(
    labelText: label,
    labelStyle: const TextStyle(color: _lavender, fontWeight: FontWeight.w600),
    floatingLabelBehavior: FloatingLabelBehavior.always,
    alignLabelWithHint: true,
    hintText: hint,
    hintMaxLines: 3,
    hintStyle: const TextStyle(color: Color(0xFFA8A4C1), fontSize: 13),
    filled: true,
    fillColor: AppTheme.surfaceDark,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFF504570)),
    ),
    counterStyle: _caption.copyWith(fontSize: 11),
  );

  String _fileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).ceil()} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

const _lavender = Color(0xFFCFC5FF);
const _rose = Color(0xFFFFA7BA);
const _caption = TextStyle(color: Color(0xFFC4BFD9), fontSize: 12, height: 1.4);

class _AudioPanel extends StatelessWidget {
  const _AudioPanel({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.symmetric(vertical: 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF2C2450), Color(0xFF19162F)],
      ),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFF483D70)),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

class _AudioHeading extends StatelessWidget {
  const _AudioHeading({
    required this.title,
    this.detail,
    this.selected = false,
  });
  final String title;
  final String? detail;
  final bool selected;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          gradient: AppTheme.primaryGradient,
          borderRadius: BorderRadius.circular(11),
        ),
        child: const Icon(
          Icons.graphic_eq_rounded,
          color: Colors.white,
          size: 25,
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w700,
                height: 1.25,
              ),
            ),
            if (detail != null) Text(detail!, style: _caption),
          ],
        ),
      ),
      if (selected)
        const Icon(
          Icons.check_circle_rounded,
          color: AppTheme.success,
          size: 18,
        ),
    ],
  );
}

class _AudioButton extends StatelessWidget {
  const _AudioButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    onPressed: onPressed,
    icon: Icon(icon, size: 20),
    label: Text(label, textAlign: TextAlign.center),
    style: FilledButton.styleFrom(
      backgroundColor: const Color(0xFF6549DE),
      foregroundColor: Colors.white,
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w600,
        fontSize: 14,
      ),
    ),
  );
}

/// Ask for metadata only for the open card. No tokenized audio URL is stored
/// in a feed. The same audience checks apply to metadata and every file part.
class MapTrackPlayer extends StatefulWidget {
  final String id;
  final String source;
  final String targetId;
  final bool autoPlay;
  final StorageMediaService? service;
  final Widget? reportAction;
  const MapTrackPlayer({
    super.key,
    required this.id,
    required this.source,
    required this.targetId,
    required this.autoPlay,
    this.service,
    this.reportAction,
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

  bool get _approved =>
      _metadata != null &&
      (_metadata!['reviewStatus'] == null ||
          _metadata!['reviewStatus'] == 'approved');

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
    if (widget.autoPlay && !oldWidget.autoPlay && _approved && _bytes == null) {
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
      final bytes = await _service
          .download(widget.id, source: widget.source, targetId: widget.targetId)
          .timeout(const Duration(seconds: 60));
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
            child: HtmlElementView.fromTagName(
              tagName: 'div',
              isVisible: false,
            ),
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
      return _AudioPanel(
        children: [
          Semantics(
            liveRegion: true,
            child: _AudioHeading(
              title: switch (status) {
                'pending' => 'Audio uploaded · Awaiting approval',
                'rejected' => 'Audio not approved',
                _ => 'Could not load audio.',
              },
            ),
          ),
          if (status != 'rejected') ...[
            const SizedBox(height: 10),
            _AudioButton(
              icon: Icons.refresh,
              label: status == 'pending' ? 'Check status' : 'Retry Audio',
              onPressed: _check,
            ),
          ],
        ],
      );
    }
    final title = (meta['trackTitle'] as String?)?.trim() ?? '';
    final info = (meta['trackInfo'] as String?)?.trim() ?? '';
    return _AudioPanel(
      children: [
        _AudioHeading(
          title: title.isEmpty ? 'Audio Track' : title,
          detail: meta['reviewStatus'] == 'approved' ? 'Audio approved' : null,
        ),
        if (info.isNotEmpty) ...[
          const SizedBox(height: 8),
          _TrackInfo(key: ValueKey(info), info: info),
        ],
        const SizedBox(height: 10),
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
          _AudioButton(
            icon: _failed ? Icons.refresh : Icons.play_arrow_rounded,
            label: _failed ? 'Retry Audio' : 'Play Audio',
            onPressed: _load,
          ),
        // Only the owner receives the explicit approval status.
        if (widget.reportAction != null && meta['reviewStatus'] != 'approved')
          Align(alignment: Alignment.centerRight, child: widget.reportAction),
      ],
    );
  }
}

/// Reserve space for playback on short pin cards. Only offer expansion when
/// text actually wraps beyond the preview at the current width and text scale.
class _TrackInfo extends StatefulWidget {
  const _TrackInfo({super.key, required this.info});
  final String info;

  @override
  State<_TrackInfo> createState() => _TrackInfoState();
}

class _TrackInfoState extends State<_TrackInfo> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final style = DefaultTextStyle.of(
        context,
      ).style.merge(_caption.copyWith(fontSize: 13));
      final painter = TextPainter(
        text: TextSpan(text: widget.info, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 2,
        ellipsis: '…',
      )..layout(maxWidth: constraints.maxWidth);
      final overflow = painter.didExceedMaxLines;
      painter.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.info,
            style: style,
            maxLines: _expanded ? null : 2,
            overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
          ),
          if (overflow)
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: _lavender,
                padding: EdgeInsets.zero,
                minimumSize: const Size(48, 36),
              ),
              onPressed: () => setState(() => _expanded = !_expanded),
              child: Text(_expanded ? 'Show less' : 'Show more'),
            ),
        ],
      );
    },
  );
}
