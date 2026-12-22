import '../widgets/user_safety_actions.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../models/event_room.dart';
import '../models/message.dart';
import '../widgets/gradient_scaffold.dart';
import '../widgets/custom_top_bar.dart';

class EventRoomChatScreen extends StatefulWidget {
  final String bandId;
  final EventRoom eventRoom;
  final bool canManage;

  const EventRoomChatScreen({
    super.key,
    required this.bandId,
    required this.eventRoom,
    required this.canManage,
  });

  @override
  State<EventRoomChatScreen> createState() => _EventRoomChatScreenState();
}

class _EventRoomChatScreenState extends State<EventRoomChatScreen> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  List<Message> _messages = [];
  bool _isLoading = true;
  bool _loadFailed = false;
  bool _sending = false;
  bool _changingRoom = false;
  bool _closed = false;
  bool _deleted = false;
  StreamSubscription<bool?>? _roomSubscription;
  StreamSubscription? _chatSubscription;

  @override
  void initState() {
    super.initState();
    _initChat();
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    _roomSubscription?.cancel();
    _chatSubscription?.cancel();
    super.dispose();
  }

  void _initChat() {
    final service = context.read<AppState>().firebaseService;
    _roomSubscription?.cancel();
    _chatSubscription?.cancel();
    _roomSubscription = service
        .watchEventRoomClosed(widget.bandId, widget.eventRoom.roomId)
        .listen((closed) {
      if (!mounted) return;
      if (closed != false) {
        _chatSubscription?.cancel();
        setState(() {
          _closed = true;
          _deleted = closed == null;
          _messages = [];
          _isLoading = false;
        });
        return;
      }
      _chatSubscription = service.subscribeToEventMessages(widget.eventRoom)
          .listen((msgs) {
        if (!mounted || _closed) return;
        setState(() {
          _messages = msgs;
          _isLoading = false;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
      }, onError: _onLoadError);
    }, onError: _onLoadError);
  }

  void _onLoadError(Object error) {
    if (!mounted || _closed) return;
    _chatSubscription?.cancel();
    setState(() {
      _messages = [];
      _isLoading = false;
      _loadFailed = true;
    });
  }

  Future<void> _changeRoom(String action) async {
    if (_changingRoom || _deleted) return;
    final delete = action == 'delete';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(delete ? 'Delete Room?' : 'Close Event Room?'),
        content: Text(delete
            ? 'Delete this chat and all its messages for everyone? The event will remain.'
            : 'No one will be able to read or send messages in this chat. The messages will be kept.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(delete ? 'Delete Room' : 'Close Room'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true || _deleted) return;
    setState(() => _changingRoom = true);
    try {
      await context.read<AppState>().firebaseService.closeOrDeleteEventRoomAsync(
        widget.eventRoom, deleteRoom: delete,
      );
      if (mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(delete ? 'Could not delete the chat.' : 'Could not close the chat.'),
        ));
      }
    } finally {
      if (mounted) setState(() => _changingRoom = false);
    }
  }

  void _scrollToBottom() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _closed || _changingRoom || _sending || _loadFailed || _isLoading) return;
    final appState = Provider.of<AppState>(context, listen: false);
    final userProfile = appState.currentUserProfile;
    final senderName = userProfile?.displayName ?? userProfile?.nickname ?? 'Member';

    setState(() => _sending = true);
    try {
      await appState.firebaseService.sendEventMessageAsync(widget.eventRoom, text, senderName);
      if (mounted && _messageController.text.trim() == text) _messageController.clear();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Message could not be sent. Please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final currentUserId = appState.currentUserId;
    final canManage = widget.canManage && widget.eventRoom.createdBy == currentUserId;

    return GradientScaffold(
      appBar: CustomTopBar(
        title: widget.eventRoom.name,
        showBack: true,
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Event Room Header Banner
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              color: AppTheme.cardBackground,
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryAccent.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.forum_rounded, color: AppTheme.primaryAccent, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(child: Text(
                              widget.eventRoom.name,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
                            )),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryAccent.withOpacity(0.2),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'EVENT ROOM',
                                style: GoogleFonts.inter(fontSize: 9, color: AppTheme.primaryAccent, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Band members invited to this event',
                          style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  if (canManage && !_deleted && !_changingRoom && !_isLoading && (!_loadFailed || _closed))
                    PopupMenuButton<String>(
                      icon: const Icon(Icons.more_vert_rounded, color: Colors.white70),
                      color: const Color(0xFF16132D),
                      onSelected: _changeRoom,
                      itemBuilder: (ctx) => [
                        if (!_closed)
                          PopupMenuItem(value: 'close', child: Text('Close Event Room', style: GoogleFonts.inter(color: Colors.white))),
                        PopupMenuItem(value: 'delete', child: Text('Delete Room', style: GoogleFonts.inter(color: Colors.redAccent))),
                      ],
                    ),
                ],
              ),
            ),

            // Messages List
            Expanded(
              child: _closed
                  ? Center(child: Text(
                      _deleted ? 'This event chat was deleted.' : 'This event chat is closed.',
                      style: const TextStyle(color: Colors.white),
                    ))
                  : _loadFailed
                  ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Text('Could not open this event chat.'),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _loadFailed = false;
                            _isLoading = true;
                          });
                          _initChat();
                        },
                        child: const Text('Retry'),
                      ),
                    ]))
                  : _isLoading
                  ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryAccent))
                  : _messages.isEmpty
                      ? Center(
                          child: Text(
                            'No messages in this event room yet.\nStart the conversation!',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.inter(color: AppTheme.textMuted, fontSize: 13),
                          ),
                        )
                      : ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.all(16),
                          itemCount: _messages.length,
                          itemBuilder: (context, index) {
                            final msg = _messages[index];
                            final isMe = msg.senderId == currentUserId;
                            return Align(
                              alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(12),
                                constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
                                decoration: BoxDecoration(
                                  color: isMe ? AppTheme.primaryAccent : AppTheme.cardBackground,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: isMe ? AppTheme.primaryAccent : const Color(0xFF2E2A4E),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                                  children: [
                                    if (!isMe)
                                      ReportAction(
                                        kind: 'event_message',
                                        itemId: msg.id,
                                        containerId: widget.bandId,
                                        eventId: widget.eventRoom.eventId,
                                        compact: true,
                                      ),
                                    if (!isMe)
                                      Text(
                                        msg.senderName ?? 'Member',
                                        style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.primaryAccent),
                                      ),
                                    Text(
                                      msg.text ?? '',
                                      style: GoogleFonts.inter(fontSize: 14, color: Colors.white),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      DateFormat('HH:mm').format(msg.timestamp ?? DateTime.now()),
                                      style: GoogleFonts.inter(fontSize: 10, color: Colors.white60),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
            ),

            if (!_closed && !_loadFailed) Container(
              padding: const EdgeInsets.all(12),
              color: const Color(0xFF0F0C20),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      style: GoogleFonts.inter(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'Type a message in event room...',
                        hintStyle: GoogleFonts.inter(color: AppTheme.textMuted, fontSize: 13),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                        filled: true,
                        fillColor: AppTheme.cardBackground,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      ),

                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.send_rounded, color: AppTheme.primaryAccent),
                    onPressed: _sending || _isLoading || _changingRoom ? null : _sendMessage,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
