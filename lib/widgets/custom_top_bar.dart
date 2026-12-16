import 'user_safety_actions.dart';
import 'password_dialog.dart';
import 'dart:ui';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import '../providers/app_state.dart';
import '../utils/account_deletion_feedback.dart';
import '../theme/app_theme.dart';
import 'animated_tap_detector.dart';
import '../config/feature_flags.dart';
import '../config/feature_toggles.dart';
import '../views/edit_band_info_screen.dart';
import '../views/notification_center_screen.dart';
import '../services/mock_rehearsal_audio_controller.dart';

class CustomTopBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final bool showBack;
  final bool transparent;
  final VoidCallback? onBack;

  const CustomTopBar({
    super.key,
    this.title = '',
    this.showBack = false,
    this.transparent = false,
    this.onBack,
  });

  @override
  Size get preferredSize => const Size.fromHeight(60.0);

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final canPop = Navigator.of(context).canPop();

    return ClipRect(
      child: BackdropFilter(
        filter: transparent
            ? ImageFilter.blur(sigmaX: 0, sigmaY: 0)
            : ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          decoration: BoxDecoration(
            color: transparent ? Colors.transparent : const Color(0xCC0F0C22),
            image: (FeatureToggles.useExperimentalHomeView && !transparent)
                ? const DecorationImage(
                    image: AssetImage('assets/images/header_base.png'),
                    fit: BoxFit.cover,
                  )
                : null,
            border: transparent
                ? null
                : const Border(
                    bottom: BorderSide(color: Color(0xFF231F45), width: 1.5),
                  ),
          ),
          child: SafeArea(
            bottom: false,
            child: SizedBox(
              height: 60,
              child: Row(
                children: [
                  // Column 0: Back Button or Profile Avatar
                  Expanded(
                    child: _buildProfileOrBack(context, appState, canPop),
                  ),
                  // Column 1: Notifications Bell
                  Expanded(
                    child: _buildNotificationBell(context, appState),
                  ),
                  // Column 2: Home Logo
                  Expanded(
                    child: _buildHomeLogo(context, appState),
                  ),
                  // Column 3: Map View (Globe Icon)
                  if (FeatureToggles.enableMapView &&
                      FeatureToggles.showMapInTopBar)
                    Expanded(child: _buildMapGlobe(context)),
                  // Column 4: Inbox / Direct Messages
                  Expanded(
                    child: _buildInbox(context, appState),
                  ),
                  // Column 5: Settings Menu
                  Expanded(
                    child: _buildSettings(context, appState),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMapGlobe(BuildContext context) {
    return IconButton(
      tooltip: 'Map View',
      onPressed: () {
        if (ModalRoute.of(context)?.settings.name == '/gig-map') return;
        Navigator.pushNamed(context, '/gig-map');
      },
      icon: const SizedBox(
        width: 26,
        height: 26,
        child: SpinningGlobeIcon(),
      ),
    );
  }

  Widget _buildProfileOrBack(BuildContext context, AppState appState, bool canPop) {
    final userProfile = appState.currentUserProfile;

    if (showBack || canPop) {
      return AnimatedTapDetector(
        onTap: onBack ?? () => Navigator.pop(context),
        child: const Center(
          child: Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Colors.white,
            size: 20,
          ),
        ),
      );
    } else {
      return AnimatedTapDetector(
        onTap: () {
          MockRehearsalAudioController.pauseActiveAudio();
          Navigator.pushNamed(context, '/profile');
        },
        child: Center(
          child: CircleAvatar(
            radius: 16,
            backgroundColor: AppTheme.primaryAccent.withOpacity(0.2),
            backgroundImage: userProfile?.profilePictureUrl != null &&
                    userProfile!.profilePictureUrl!.isNotEmpty
                ? NetworkImage(userProfile.profilePictureUrl!)
                : null,
            child: userProfile?.profilePictureUrl == null ||
                    userProfile!.profilePictureUrl!.isEmpty
                ? Text(
                    (userProfile?.displayName != null && userProfile!.displayName!.isNotEmpty)
                        ? userProfile.displayName!.substring(0, 1).toUpperCase()
                        : 'U',
                    style: GoogleFonts.inter(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  )
                : null,
          ),
        ),
      );
    }
  }


  Widget _buildHomeLogo(BuildContext context, AppState appState) {
    return AnimatedTapDetector(
      onTap: () {
        Navigator.of(context).popUntil((route) => route.isFirst);
        appState.setTab(0); // Switch root screen to Home tab
      },
      child: Center(
        child: FeatureToggles.useExperimentalHomeView
            ? Image.asset(
                'assets/images/header_m.png',
                width: 24,
                height: 24,
                fit: BoxFit.contain,
              )
            : Text(
                'm',
                style: GoogleFonts.outfit(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.primaryAccent,
                ),
              ),
      ),
    );
  }

  Widget _buildInbox(BuildContext context, AppState appState) {
    return AnimatedTapDetector(
      onTap: () {
        MockRehearsalAudioController.pauseActiveAudio();
        Navigator.pushNamed(context, '/inbox');
      },
      child: Center(
        child: Stack(
          alignment: Alignment.center,
          children: [
            const Icon(
              Icons.chat_bubble_outline_rounded,
              color: Colors.white,
              size: 24,
            ),
            if (appState.hasUnreadMessages)
              Positioned(
                right: 0,
                top: 0,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Colors.redAccent,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotificationBell(BuildContext context, AppState appState) {
    return PulsingNotificationBell(
      unreadCount: appState.unreadNotificationCount,
      onTap: () => showNotificationPanel(context),
    );
  }

  Widget _buildSettings(BuildContext context, AppState appState) {
    return AnimatedTapDetector(
      onTap: () => _showSettingsMenu(context, appState),
      child: const Center(
        child: Icon(
          Icons.settings_outlined,
          color: Colors.white,
          size: 24,
        ),
      ),
    );
  }

  void _showSettingsMenu(BuildContext context, AppState appState) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 40),
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF0F0C20).withOpacity(0.95),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: const Color(0xFF2E2A4E), width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.5),
                  blurRadius: 20,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            padding: const EdgeInsets.all(24),
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'SETTINGS',
                  style: GoogleFonts.outfit(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: 2,
                  ),
                ),
                const SizedBox(height: 24),
                _buildMenuItem(
                  context,
                  icon: Icons.person_outline_rounded,
                  title: 'Edit Profile',
                  color: const Color(0xFF16C033),
                  onTap: () {
                    Navigator.pop(dialogContext); // Close dialog
                    Navigator.pushNamed(context, '/edit-profile');
                  },
                ),
                if (FeatureToggles.showEditBandInSettings) ...[
                  const SizedBox(height: 12),
                  _buildMenuItem(
                    context,
                    icon: Icons.edit_outlined,
                    title: 'Edit Band',
                    color: const Color(0xFFF39C12),
                    onTap: () async {
                      Navigator.pop(dialogContext); // Close dialog
                      final userId = appState.currentUserId;
                      if (userId == null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Please log in to edit bands.'),
                            backgroundColor: AppTheme.warning,
                          ),
                        );
                        return;
                      }

                      try {
                        final bands = await appState.firebaseService.getUserBandsAsync(userId);
                        if (!context.mounted) return;

                        if (bands.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('You are not a member of any bands.'),
                              backgroundColor: AppTheme.warning,
                            ),
                          );
                          return;
                        }

                        _showEditBandSelectorSheet(context, appState, bands);
                      } catch (e) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Error checking bands: $e'),
                            backgroundColor: AppTheme.danger,
                          ),
                        );
                      }
                    },
                  ),
                ],
                const SizedBox(height: 12),
                _buildMenuItem(
                  context,
                  icon: Icons.group_add_outlined,
                  title: 'Create Band',
                  color: const Color(0xFF3498DB),
                  onTap: () {
                    Navigator.pop(dialogContext); // Close dialog
                    Navigator.pushNamed(context, '/create-band');
                  },
                ),
                const SizedBox(height: 12),
                _buildMenuItem(
                  context,
                  icon: Icons.grid_view_rounded,
                  title: 'Home View Shortcuts',
                  color: Colors.purpleAccent,
                  onTap: () {
                    Navigator.pop(dialogContext); // Close settings menu
                    _showChooseBubblesDialog(context, appState);
                  },
                ),
                const SizedBox(height: 12),
                _buildMenuItem(
                  context,
                  icon: Icons.support_agent,
                  title: 'Help & Support',
                  color: AppTheme.primaryAccent,
                  onTap: () {
                    Navigator.pop(dialogContext);
                    Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => const SafetySettingsPage(),
                    ));
                  },
                ),
                const SizedBox(height: 12),
                Consumer<AppState>(
                  builder: (context, state, _) {
                    final isWhite = state.isWhiteMapTheme;
                    return _buildMenuItem(
                      context,
                      icon: Icons.map_outlined,
                      title: 'Map Theme: ${isWhite ? "White" : "Dark (Default)"}',
                      color: const Color(0xFF38BDF8),
                      onTap: () {
                        state.toggleMapTheme();
                      },
                    );
                  },
                ),
                const SizedBox(height: 12),
                if (appState.currentUserId case final String uid) ...[
                  _buildMenuItem(
                    context,
                    icon: Icons.lock_outline_rounded,
                    title: 'Change Password',
                    color: AppTheme.secondaryAccent,
                    onTap: () {
                      Navigator.pop(dialogContext);
                      showDialog<void>(
                        context: context,
                        barrierDismissible: false,
                        builder: (_) => PasswordDialog.change(
                          service: appState.firebaseService,
                          userId: uid,
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                _buildMenuItem(
                  context,
                  icon: Icons.logout_rounded,
                  title: 'Logout',
                  color: Colors.redAccent,
                  onTap: () {
                    Navigator.pop(dialogContext); // Close dialog
                    _showLogoutConfirmation(context, appState);
                  },
                ),
                const SizedBox(height: 12),
                if (FeatureFlags.enableDebugTools) ...[
                  _buildMenuItem(
                    context,
                    icon: Icons.notifications_active_outlined,
                    title: appState.unreadNotificationCount > 0
                        ? 'Test: Slå av notis-puls'
                        : 'Test: Pulsera notis-ikon',
                    color: const Color(0xFFF43F5E),
                    onTap: () {
                      Navigator.pop(dialogContext);
                      appState.toggleTestUnreadNotification();
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                _buildMenuItem(
                  context,
                  icon: Icons.delete_forever_rounded,
                  title: 'Delete Account',
                  color: const Color(0xFFEF4444),
                  onTap: () {
                    Navigator.pop(dialogContext); // Close dialog
                    _showDeleteAccountConfirmation(context, appState);
                  },
                ),
              ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _showEditBandSelectorSheet(
    BuildContext context,
    AppState appState,
    Map<String, String> bands,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) {
        return Container(
          decoration: BoxDecoration(
            color: const Color(0xFF0F0C22).withOpacity(0.95),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(24),
              topRight: Radius.circular(24),
            ),
            border: Border.all(color: const Color(0xFF2E2A4E), width: 1.5),
          ),
          padding: EdgeInsets.only(
            left: 24,
            right: 24,
            top: 16,
            bottom: MediaQuery.of(sheetContext).padding.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'SELECT BAND TO EDIT',
                style: GoogleFonts.outfit(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  letterSpacing: 2,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Choose which band you want to edit.',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 20),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(sheetContext).size.height * 0.4,
                ),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: bands.length,
                  itemBuilder: (itemContext, index) {
                    final bandId = bands.keys.elementAt(index);
                    final bandName = bands[bandId]!;
                    final isSelected = appState.activeBandId == bandId;

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: AnimatedTapDetector(
                        enableFocus: true,
                        semanticLabel: 'Select band $bandName',
                        onTap: () async {
                          Navigator.pop(sheetContext); // Close bottom sheet

                          try {
                            final band = await appState.firebaseService.getBandInfoAsync(bandId);
                            if (!context.mounted) return;

                            if (band == null) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Band not found.'),
                                  backgroundColor: AppTheme.danger,
                                ),
                              );
                              return;
                            }

                            bool canEdit = band.canUserEdit(appState.currentUserId);
                            if (!canEdit && appState.currentUserId != null) {
                              final role = await appState.firebaseService.getUserBandRoleAsync(bandId, appState.currentUserId!);
                              final r = (role ?? '').trim().toLowerCase();
                              if (r == 'leader' || r == 'admin') {
                                canEdit = true;
                              }
                            }

                            if (!canEdit) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Only Bandleaders or Admins can edit this band.'),
                                  backgroundColor: AppTheme.warning,
                                ),
                              );
                              return;
                            }

                            appState.selectBand(band.id ?? bandId, band.name ?? bandName);
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => EditBandInfoScreen(band: band),
                              ),
                            );
                          } catch (e) {
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Error loading band details: $e'),
                                backgroundColor: AppTheme.danger,
                              ),
                            );
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? AppTheme.primaryAccent.withOpacity(0.12)
                                : AppTheme.cardBackground,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isSelected
                                  ? AppTheme.primaryAccent
                                  : const Color(0xFF2E2A4E),
                              width: 1.5,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? AppTheme.primaryAccent.withOpacity(0.2)
                                      : Colors.white.withOpacity(0.05),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.groups_rounded,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Text(
                                  bandName,
                                  style: GoogleFonts.inter(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              if (isSelected)
                                const Icon(
                                  Icons.check_circle_rounded,
                                  color: AppTheme.primaryAccent,
                                  size: 20,
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showChooseBubblesDialog(BuildContext context, AppState appState) {
    List<String> tempSelected = List.from(appState.selectedBubbles);

    final List<Map<String, String>> options = [
      {'id': 'find_musicians', 'name': 'Find Musicians'},
      {'id': 'band_room', 'name': 'Band Room'},
      {'id': 'create_event', 'name': 'Create Event'},
      {'id': 'browse_musicians', 'name': 'Profiles'},
      {'id': 'find_gigs', 'name': 'Find Gigs'},
      {'id': 'collabs', 'name': 'Collabs'},
      {'id': 'event_calendar', 'name': 'Event Calendar'},
      {'id': 'marketplace', 'name': 'Marketplace'},
    ];

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return Dialog(
              backgroundColor: Colors.transparent,
              insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF0F0C20).withOpacity(0.98),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: const Color(0xFF2E2A4E), width: 1.5),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.6),
                      blurRadius: 24,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'HOME VIEW SHORTCUTS',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.outfit(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        letterSpacing: 2,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Choose exactly 3 shortcuts to show at the top of your Home screen.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          children: options.map((opt) {
                            final id = opt['id']!;
                            final name = opt['name']!;
                            final isChecked = tempSelected.contains(id);

                            return Theme(
                              data: ThemeData.dark().copyWith(
                                unselectedWidgetColor: Colors.white30,
                              ),
                              child: CheckboxListTile(
                                activeColor: AppTheme.primaryAccent,
                                checkboxShape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                title: Text(
                                  name,
                                  style: GoogleFonts.inter(
                                    fontSize: 14,
                                    fontWeight: isChecked ? FontWeight.bold : FontWeight.normal,
                                    color: isChecked ? Colors.white : Colors.white70,
                                  ),
                                ),
                                value: isChecked,
                                onChanged: (val) {
                                  setState(() {
                                    if (val == true) {
                                      if (tempSelected.length < 3) {
                                        tempSelected.add(id);
                                      } else {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('You can select exactly 3 shortcuts.'),
                                            duration: Duration(seconds: 1),
                                            backgroundColor: AppTheme.warning,
                                          ),
                                        );
                                      }
                                    } else {
                                      tempSelected.remove(id);
                                    }
                                  });
                                },
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Row(
                      children: [
                        Expanded(
                          child: TextButton(
                            child: Text(
                              'Cancel',
                              style: GoogleFonts.inter(color: AppTheme.textSecondary, fontWeight: FontWeight.w600),
                            ),
                            onPressed: () => Navigator.pop(context),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primaryAccent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              disabledBackgroundColor: AppTheme.primaryAccent.withOpacity(0.3),
                            ),
                            onPressed: tempSelected.length == 3
                                ? () async {
                                    await appState.updateSelectedBubbles(tempSelected);
                                    if (context.mounted) {
                                      Navigator.pop(context);
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text('Home View shortcuts updated successfully!'),
                                          backgroundColor: AppTheme.success,
                                        ),
                                      );
                                    }
                                  }
                                : null,
                            child: Text(
                              'Save (${tempSelected.length}/3)',
                              style: GoogleFonts.inter(
                                color: tempSelected.length == 3 ? Colors.white : Colors.white54,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildMenuItem(
    BuildContext context, {
    required IconData icon,
    required String title,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withOpacity(0.3), width: 1),
        ),
        child: Row(
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
            const Icon(Icons.arrow_forward_ios_rounded, color: Colors.white24, size: 14),
          ],
        ),
      ),
    );
  }

  void _showLogoutConfirmation(BuildContext context, AppState appState) {
    showDialog(
      context: context,
      builder: (context) {
        return Dialog(
          backgroundColor: Colors.transparent,
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF0F0C20).withOpacity(0.95),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFF2E2A4E), width: 1.5),
            ),
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.logout_rounded, color: Colors.redAccent, size: 48),
                const SizedBox(height: 16),
                Text(
                  'Logout',
                  style: GoogleFonts.outfit(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Are you sure you want to logout?',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    color: AppTheme.textSecondary,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Color(0xFF2E2A4E)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: () => Navigator.pop(context),
                        child: Text(
                          'No',
                          style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.redAccent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: () async {
                          Navigator.pop(context); // Close confirmation dialog
                          await appState.logout();
                          if (context.mounted) {
                            Navigator.pushNamedAndRemoveUntil(context, '/login', (route) => false);
                          }
                        },
                        child: Text(
                          'Yes',
                          style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showDeleteAccountConfirmation(BuildContext context, AppState appState) {
    showDialog(
      context: context,
      builder: (context) {
        bool isDeleting = false;
        String? deletionError;
        return StatefulBuilder(
          builder: (context, setState) {
            return Dialog(
              backgroundColor: Colors.transparent,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF0F0C20).withOpacity(0.98),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.5), width: 1.5),
                ),
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEF4444).withOpacity(0.15),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.delete_forever_rounded, color: Color(0xFFEF4444), size: 40),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Delete Account',
                      style: GoogleFonts.outfit(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Are you sure you want to permanently delete your account? This action cannot be undone and will delete all your profile data, notification feeds, and band memberships.',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppTheme.textSecondary,
                        height: 1.4,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    if (deletionError != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        deletionError!,
                        style: const TextStyle(color: AppTheme.danger, fontSize: 13),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    const SizedBox(height: 24),
                    if (isDeleting)
                      const Center(
                        child: CircularProgressIndicator(color: Color(0xFFEF4444)),
                      )
                    else
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: Color(0xFF2E2A4E)),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                padding: const EdgeInsets.symmetric(vertical: 12),
                              ),
                              onPressed: () => Navigator.pop(context),
                              child: Text(
                                'Cancel',
                                style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFEF4444),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                padding: const EdgeInsets.symmetric(vertical: 12),
                              ),
                              onPressed: () async {
                                setState(() {
                                  isDeleting = true;
                                  deletionError = null;
                                });
                                try {
                                  await appState.deleteCurrentAccount();
                                  if (context.mounted) {
                                    Navigator.pop(context); // Close dialog
                                    Navigator.pushNamedAndRemoveUntil(context, '/login', (route) => false);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('Account deleted successfully.'),
                                        backgroundColor: AppTheme.warning,
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (context.mounted) {
                                    setState(() {
                                      isDeleting = false;
                                      deletionError = accountDeletionMessage(e);
                                    });
                                  }
                                }
                              },
                              child: Text(
                                'Delete',
                                style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class PulsingNotificationBell extends StatefulWidget {
  final int unreadCount;
  final VoidCallback onTap;

  const PulsingNotificationBell({
    super.key,
    required this.unreadCount,
    required this.onTap,
  });

  @override
  State<PulsingNotificationBell> createState() => _PulsingNotificationBellState();
}

class _PulsingNotificationBellState extends State<PulsingNotificationBell>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _pulseAnimation;
  late Animation<double> _glowAnimation;

  bool get _isTestEnvironment =>
      WidgetsBinding.instance.runtimeType.toString().contains('Test');

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );

    _pulseAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOut,
    );

    _glowAnimation = Tween<double>(begin: 0.35, end: 0.95).animate(
      CurvedAnimation(
        parent: _controller,
        curve: Curves.easeInOut,
      ),
    );

    if (widget.unreadCount > 0) {
      _startPulse();
    }
  }

  void _startPulse() {
    if (_isTestEnvironment) {
      _controller.forward();
    } else {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant PulsingNotificationBell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.unreadCount > 0 && !_controller.isAnimating) {
      _startPulse();
    } else if (widget.unreadCount == 0 && _controller.isAnimating) {
      _controller.stop();
      _controller.reset();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasUnread = widget.unreadCount > 0;
    final badgeText = widget.unreadCount > 99 ? '99+' : '${widget.unreadCount}';

    return GestureDetector(
      onLongPress: FeatureFlags.enableDebugTools
          ? () => context.read<AppState>().toggleTestUnreadNotification()
          : null,
      child: AnimatedTapDetector(
        onTap: widget.onTap,
        child: Center(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            final t = hasUnread ? _pulseAnimation.value : 0.0;
            final glow = hasUnread ? _glowAnimation.value : 0.0;

            return Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                // Pulsing colored halo/aura behind bell when there are unread notifications
                if (hasUnread)
                  Positioned.fill(
                    child: Center(
                      child: Container(
                        width: 26 + (7 * t),
                        height: 26 + (7 * t),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFFE11D48).withOpacity(0.18 * glow),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFFF2E63).withOpacity(0.45 * glow),
                              blurRadius: 10 + (8 * t),
                              spreadRadius: 1 + (3 * t),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // Bell icon with subtle breathing scale
                Transform.scale(
                  scale: hasUnread ? 1.0 + (0.06 * t) : 1.0,
                  child: Icon(
                    Icons.notifications_outlined,
                    color: hasUnread
                        ? Color.lerp(Colors.white, const Color(0xFFFFD1DC), t)!
                        : Colors.white,
                    size: 24,
                  ),
                ),

                // Pulsing Badge
                if (hasUnread)
                  Positioned(
                    right: -4,
                    top: -2,
                    child: Transform.scale(
                      scale: 1.0 + (0.09 * t),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
                        constraints: const BoxConstraints(
                          minWidth: 16,
                          minHeight: 16,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE11D48),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF0F0C22), width: 1.5),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFFF2E63).withOpacity(0.6 * glow),
                              blurRadius: 6 + (4 * t),
                              spreadRadius: 0.5 + (1.5 * t),
                            ),
                          ],
                        ),
                        child: Center(
                          child: Text(
                            badgeText,
                            style: GoogleFonts.inter(
                              color: Colors.white,
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
}


/// Continuously rotating globe icon for Map View in top navigation bar.
class SpinningGlobeIcon extends StatefulWidget {
  const SpinningGlobeIcon({super.key});

  @override
  State<SpinningGlobeIcon> createState() => _SpinningGlobeIconState();
}

class _SpinningGlobeIconState extends State<SpinningGlobeIcon> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 26,
      height: 26,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 20,
            height: 20,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [Color(0xFF38BDF8), Color(0xFF0284C7)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
          ),
          AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              final angle = _controller.value * 2.0 * math.pi;
              return Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.001)
                  ..rotateY(angle),
                child: child,
              );
            },
            child: const Icon(
              Icons.public_rounded,
              color: Color(0xFF4ADE80),
              size: 24,
            ),
          ),
        ],
      ),
    );
  }
}
