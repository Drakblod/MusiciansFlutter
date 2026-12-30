import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/app_notification.dart';
import '../providers/app_state.dart';
import '../services/firebase_service.dart';
import '../theme/app_theme.dart';
import '../widgets/custom_top_bar.dart';
import '../widgets/gradient_scaffold.dart';
import '../widgets/animated_tap_detector.dart';

/// Shows the compact notification panel as an overlay/dialog on desktop/tablet (>600px)
/// or a modal bottom sheet on mobile (<=600px).
Future<void> showNotificationPanel(
  BuildContext context, {
  void Function(AppNotification notification)? onNotificationTapForTest,
}) async {
  final mediaQuery = MediaQuery.of(context);
  final isDesktop = mediaQuery.size.width > 600;
  final appState = Provider.of<AppState>(context, listen: false);

  if (isDesktop) {
    await showDialog(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black54,
      builder: (dialogContext) {
        return ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: Align(
            alignment: Alignment.topRight,
            child: Container(
              margin: const EdgeInsets.only(top: 68, right: 24, bottom: 24),
              width: min(420.0, mediaQuery.size.width - 32),
              constraints: const BoxConstraints(
                maxHeight: 620,
                minHeight: 320,
              ),
              decoration: BoxDecoration(
                color: const Color(0xFF0F0C20).withValues(alpha: 0.98),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFF2E2A4E), width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.6),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                  BoxShadow(
                    color: AppTheme.primaryAccent.withValues(alpha: 0.12),
                    blurRadius: 30,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Material(
                color: Colors.transparent,
                child: NotificationPanelContent(
                  isCompact: true,
                  onClose: () => Navigator.of(dialogContext).pop(),
                  onNotificationTapForTest: onNotificationTapForTest,
                ),
              ),
            ),
          ),
        );
      },
    );
  } else {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: Container(
            constraints: BoxConstraints(
              maxHeight: mediaQuery.size.height * 0.75,
              minHeight: 300,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFF0F0C20).withValues(alpha: 0.98),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              border: const Border(
                top: BorderSide(color: Color(0xFF2E2A4E), width: 1.5),
                left: BorderSide(color: Color(0xFF2E2A4E), width: 1.5),
                right: BorderSide(color: Color(0xFF2E2A4E), width: 1.5),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.6),
                  blurRadius: 24,
                  offset: const Offset(0, -5),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Expanded(
                  child: Material(
                    color: Colors.transparent,
                    child: NotificationPanelContent(
                      isCompact: true,
                      onClose: () => Navigator.of(sheetContext).pop(),
                      onNotificationTapForTest: onNotificationTapForTest,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Fallback full-screen route for '/notifications'
class NotificationCenterScreen extends StatelessWidget {
  final void Function(AppNotification notification)? onNotificationTapForTest;

  const NotificationCenterScreen({
    super.key,
    this.onNotificationTapForTest,
  });

  @override
  Widget build(BuildContext context) {
    return GradientScaffold(
      appBar: const CustomTopBar(
        title: 'NOTIFICATIONS',
        showBack: true,
      ),
      body: SafeArea(
        child: NotificationPanelContent(
          isCompact: false,
          onNotificationTapForTest: onNotificationTapForTest,
        ),
      ),
    );
  }
}

/// Standalone panel content managing notification data, mark-as-read, and deep-linking
class NotificationPanelContent extends StatefulWidget {
  final bool isCompact;
  final VoidCallback? onClose;
  final void Function(AppNotification notification)? onNotificationTapForTest;

  const NotificationPanelContent({
    super.key,
    this.isCompact = false,
    this.onClose,
    this.onNotificationTapForTest,
  });

  @override
  State<NotificationPanelContent> createState() => _NotificationPanelContentState();
}

class _NotificationPanelContentState extends State<NotificationPanelContent> {
  bool _isMarkingAll = false;
  bool _isClearing = false;
  String? _feedUid;
  FirebaseService? _feedService;
  Stream<List<AppNotification>>? _feed;

  Future<void> _handleNotificationTap(
    BuildContext context,
    AppState appState,
    AppNotification notification,
  ) async {
    final onTapForTest = widget.onNotificationTapForTest;
    widget.onClose?.call();
    if (onTapForTest != null) {
      onTapForTest(notification);
      return;
    }
    await appState.notificationRouter.open(notification.id);
  }

  Future<void> _markAllAsRead(AppState appState) async {
    if (_isMarkingAll || _isClearing) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isMarkingAll = true);
    try {
      await appState.firebaseService.markAllNotificationsReadAsync();
      if (mounted) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('All notifications marked as read.'),
            backgroundColor: AppTheme.success,
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      debugPrint('[NotificationCenter] Error marking all read: $e');
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Failed to mark all as read. Please try again.'),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isMarkingAll = false);
    }
  }

  Future<void> _clearAll(AppState appState) async {
    final uid = appState.currentUserId;
    if (uid == null || _isClearing || _isMarkingAll) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isClearing = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Clear all notifications?'),
          content: const Text(
            'This clears all read and unread notifications in every category. '
            'Your events, requests and messages stay in place.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Clear all'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || appState.currentUserId != uid) return;
      await appState.firebaseService.clearNotificationFeedAsync(uid);
      if (mounted && appState.currentUserId == uid && messenger.mounted) {
        messenger.showSnackBar(const SnackBar(content: Text('Notifications cleared.')));
      }
    } catch (_) {
      if (mounted && appState.currentUserId == uid && messenger.mounted) {
        messenger.showSnackBar(const SnackBar(content: Text('Could not clear notifications. Try again.')));
      }
    } finally {
      if (mounted) setState(() => _isClearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final uid = appState.currentUserId;
    final service = appState.firebaseService;
    if (_feedUid != uid || _feedService != service || _feed == null) {
      _feedUid = uid;
      _feedService = service;
      _feed = service.subscribeToUserNotifications(uid);
    }

    return StreamBuilder<List<AppNotification>>(
      key: ValueKey(uid),
      stream: _feed,
      builder: (context, snapshot) {
        final notifications = snapshot.data ?? [];
        final unreadCount = notifications.where((n) => !n.isRead).length;

        return NotificationCenterView(
          notifications: notifications,
          isLoading: snapshot.connectionState == ConnectionState.waiting && notifications.isEmpty,
          unreadCount: unreadCount,
          isMarkingAll: _isMarkingAll,
          isClearing: _isClearing,
          onClose: widget.onClose,
          onMarkAllRead: () => _markAllAsRead(appState),
          onClearAll: uid == null ? null : () => _clearAll(appState),
          onNotificationTap: (notification) => _handleNotificationTap(context, appState, notification),
        );
      },
    );
  }
}

/// Standalone, reusable notification view widget
class NotificationCenterView extends StatefulWidget {
  final List<AppNotification> notifications;
  final bool isLoading;
  final int unreadCount;
  final bool isMarkingAll;
  final bool isClearing;
  final VoidCallback? onClose;
  final VoidCallback onMarkAllRead;
  final VoidCallback? onClearAll;
  final void Function(AppNotification notification) onNotificationTap;

  const NotificationCenterView({
    super.key,
    required this.notifications,
    this.isLoading = false,
    required this.unreadCount,
    this.isMarkingAll = false,
    this.isClearing = false,
    this.onClose,
    required this.onMarkAllRead,
    this.onClearAll,
    required this.onNotificationTap,
  });

  @override
  State<NotificationCenterView> createState() => _NotificationCenterViewState();
}

class _NotificationCenterViewState extends State<NotificationCenterView> {
  String _selectedFilter = 'all';

  final List<Map<String, String>> _filterOptions = const [
    {'id': 'all', 'label': 'All'},
    {'id': 'requests', 'label': 'Requests'},
    {'id': 'events', 'label': 'Events'},
    {'id': 'messages', 'label': 'Message'},
  ];

  void _handleShortcutTap(String id) {
    final navigator = Navigator.of(context, rootNavigator: true);
    if (widget.onClose != null) {
      widget.onClose!();
    }
    switch (id) {
      case 'requests':
        navigator.pushNamed('/find-gigs');
        break;
      case 'events':
        navigator.pushNamed('/manage-events');
        break;
      case 'messages':
      case 'message':
        navigator.pushNamed('/inbox');
        break;
    }
  }

  IconData _getCategoryIcon(String category) {
    switch (category.toLowerCase()) {
      case 'messages':
      case 'message':
        return Icons.chat_bubble_outline_rounded;
      case 'events':
        return Icons.event_available_rounded;
      case 'requests':
        return Icons.work_outline_rounded;
      case 'system':
      default:
        return Icons.notifications_none_rounded;
    }
  }

  Color _getCategoryColor(String category) {
    switch (category.toLowerCase()) {
      case 'messages':
      case 'message':
        return const Color(0xFF8B5CF6); // Violet
      case 'events':
        return const Color(0xFFF59E0B); // Amber/Orange
      case 'requests':
        return const Color(0xFF10B981); // Emerald Green
      case 'system':
      default:
        return AppTheme.primaryAccent;
    }
  }

  String _formatTimestamp(int epochMs) {
    final now = DateTime.now();
    final date = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final diff = now.difference(date);

    if (diff.inSeconds < 60) {
      return 'Just now';
    } else if (diff.inMinutes < 60) {
      return '${diff.inMinutes}m ago';
    } else if (diff.inHours < 24) {
      return '${diff.inHours}h ago';
    } else if (diff.inDays < 7) {
      return '${diff.inDays}d ago';
    } else {
      final hour = date.hour.toString().padLeft(2, '0');
      final min = date.minute.toString().padLeft(2, '0');
      return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} $hour:$min';
    }
  }

  @override
  Widget build(BuildContext context) {
    final filteredNotifications = _selectedFilter == 'all'
        ? widget.notifications
        : widget.notifications.where((n) => n.category.toLowerCase() == _selectedFilter).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header Bar: Page title summary & Mark all as read
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        'NOTIFICATIONS',
                        style: GoogleFonts.outfit(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                          letterSpacing: 1.2,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (widget.unreadCount > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryAccent,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          widget.unreadCount > 99 ? '99+' : '${widget.unreadCount}',
                          style: GoogleFonts.inter(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.unreadCount > 0) ...[
                const SizedBox(width: 8),
                AnimatedTapDetector(
                  onTap: widget.isMarkingAll || widget.isClearing
                      ? () {}
                      : widget.onMarkAllRead,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppTheme.cardBackground,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: AppTheme.primaryAccent.withValues(alpha: 0.5),
                        width: 1,
                      ),
                    ),
                    child: widget.isMarkingAll
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.primaryAccent,
                            ),
                          )
                        : Text(
                            'Mark all as read',
                            style: GoogleFonts.inter(
                              color: AppTheme.primaryAccent,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                ),
              ],
              if (widget.onClose != null) ...[
                const SizedBox(width: 8),
                AnimatedTapDetector(
                  onTap: widget.onClose!,
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.close_rounded,
                      color: Colors.white70,
                      size: 16,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),

        if (widget.notifications.isNotEmpty && widget.onClearAll != null)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 16),
              child: TextButton(
                onPressed: widget.isClearing || widget.isMarkingAll
                    ? null
                    : widget.onClearAll,
                child: Text(widget.isClearing ? 'Clearing…' : 'Clear all'),
              ),
            ),
          ),

        // Category Filter / Shortcut Pills
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Row(
            children: _filterOptions.map((opt) {
              final isSelected = opt['id'] == _selectedFilter;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: AnimatedTapDetector(
                  onTap: () {
                    if (opt['id'] == 'all') {
                      setState(() {
                        _selectedFilter = 'all';
                      });
                    } else {
                      _handleShortcutTap(opt['id']!);
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? AppTheme.primaryAccent
                          : AppTheme.cardBackground,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: isSelected
                          ? AppTheme.primaryAccent
                          : const Color(0xFF2E2A4E),
                        width: 1,
                      ),
                    ),
                    child: Text(
                      opt['label']!,
                      style: GoogleFonts.inter(
                        color: isSelected ? Colors.white : AppTheme.textSecondary,
                        fontSize: 13,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),

        const SizedBox(height: 8),

        // Notification Items List or Empty State
        Expanded(
          child: widget.isLoading && widget.notifications.isEmpty
              ? const Center(
                  child: CircularProgressIndicator(color: AppTheme.primaryAccent),
                )
              : filteredNotifications.isEmpty
                  ? _buildEmptyState()
                  : ListView.separated(
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                      itemCount: filteredNotifications.length,
                      separatorBuilder: (context, index) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final item = filteredNotifications[index];
                        return _buildNotificationCard(context, item);
                      },
                    ),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppTheme.cardBackground,
                shape: BoxShape.circle,
                border: Border.all(
                  color: const Color(0xFF2E2A4E),
                  width: 1,
                ),
              ),
              child: const Icon(
                Icons.notifications_off_outlined,
                size: 40,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              "You're all caught up!",
              style: GoogleFonts.outfit(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _selectedFilter == 'all'
                  ? 'No notifications at the moment.'
                  : 'No notifications in this category.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                color: AppTheme.textSecondary,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotificationCard(
    BuildContext context,
    AppNotification item,
  ) {
    final catColor = _getCategoryColor(item.category);
    final catIcon = _getCategoryIcon(item.category);
    final isUnread = !item.isRead;
    final isRequest = switch (item.type) {
      'sub_request_invite' || 'sub_request' || 'grouped_sub_request' => true,
      _ => false,
    };

    final isEventNotice = const {
      'event_published', 'event_reminder_sent',
      'event_invite', 'event_reminder', 'event_finalized', 'event_ready_to_finalize',
    }.contains(item.type);
    final wrapTitle = isRequest || isEventNotice;
    final title = Text(
      item.title,
      style: GoogleFonts.outfit(
        color: isUnread ? Colors.white : Colors.white70,
        fontSize: 15,
        fontWeight: isUnread ? FontWeight.bold : FontWeight.w600,
      ),
      maxLines: wrapTitle ? null : 1,
      overflow: wrapTitle ? TextOverflow.visible : TextOverflow.ellipsis,
    );
    final timestamp = Text(
      _formatTimestamp(item.createdAt),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: GoogleFonts.inter(
        color: isUnread
            ? AppTheme.textSecondary
            : AppTheme.textSecondary.withValues(alpha: 0.7),
        fontSize: 11,
      ),
    );

    return AnimatedTapDetector(
      onTap: () => widget.onNotificationTap(item),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isUnread
              ? AppTheme.cardBackground.withValues(alpha: 0.95)
              : AppTheme.cardBackground.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isUnread
                ? catColor.withValues(alpha: 0.4)
                : const Color(0xFF2E2A4E),
            width: isUnread ? 1.5 : 1,
          ),
          boxShadow: isUnread
              ? [
                  BoxShadow(
                    color: catColor.withValues(alpha: 0.12),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Category Icon Badge
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: catColor.withValues(alpha: isUnread ? 0.2 : 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: catColor.withValues(alpha: isUnread ? 0.5 : 0.2),
                  width: 1,
                ),
              ),
              child: Icon(
                catIcon,
                color: isUnread ? catColor : catColor.withValues(alpha: 0.7),
                size: 20,
              ),
            ),
            const SizedBox(width: 12),

            // Content
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (wrapTitle)
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 2,
                      children: [title, timestamp],
                    )
                  else
                    Row(
                      children: [
                        Expanded(flex: 2, child: title),
                        const SizedBox(width: 8),
                        Flexible(child: timestamp),
                      ],
                    ),
                  const SizedBox(height: 4),
                  Text(
                    item.body,
                    style: GoogleFonts.inter(
                      color: isUnread ? Colors.white.withValues(alpha: 0.85) : AppTheme.textSecondary,
                      fontSize: 13,
                      height: 1.3,
                    ),
                    // The remaining RSVP time is at the end of the reminder.
                    maxLines: isEventNotice ? null : 2,
                    overflow: isEventNotice ? TextOverflow.visible : TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),

            // Unread Dot & Navigation Chevron
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isUnread)
                  Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.only(bottom: 6, top: 4),
                    decoration: BoxDecoration(
                      color: catColor,
                      shape: BoxShape.circle,
                    ),
                  )
                else
                  const SizedBox(height: 12),
                Icon(
                  Icons.chevron_right_rounded,
                  color: isUnread ? Colors.white70 : Colors.white38,
                  size: 20,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

