import 'config/feature_flags.dart';
import 'config/feature_toggles.dart';
import 'package:google_fonts/google_fonts.dart';
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';

import 'providers/app_state.dart';
import 'theme/app_theme.dart';
import 'models/user_profile.dart';
import 'models/sub_request.dart';
import 'services/route_observer.dart';

import 'views/login_screen.dart';
import 'views/register_screen.dart';
import 'views/main_navigation_wrapper.dart';
import 'views/inbox_screen.dart';
import 'views/chat_detail_screen.dart';
import 'views/edit_profile_screen.dart';
import 'views/calendar_screen.dart';
import 'views/musician_profile_screen.dart';
import 'views/find_sub_screen.dart';
import 'views/create_band_screen.dart';
import 'views/browse_musicians_screen.dart';
import 'views/find_gigs_screen.dart';
import 'views/band_room_chat_screen.dart';
import 'views/profile_tab_screen.dart';
import 'views/sub_request_responses_screen.dart';
import 'views/sub_request_response_details_screen.dart';
import 'views/receipt_screen.dart';
import 'views/producer_search_screen.dart';
import 'views/gig_map_page.dart';
import 'utils/sub_request_map_target.dart';
import 'views/sub_request_details_screen.dart';
import 'views/marketplace_page.dart';
import 'views/create_listing_page.dart';
import 'views/listing_details_page.dart';
import 'views/my_listings_page.dart';
import 'models/band.dart';
import 'views/edit_band_info_screen.dart';
import 'models/listing.dart';
import 'models/collab_session.dart';
import 'models/collab_studio.dart';
import 'views/collabs_landing_screen.dart';
import 'views/find_collabs_screen.dart';
import 'views/find_studios_screen.dart';
import 'views/studio_details_screen.dart';
import 'views/edit_studio_screen.dart';
import 'views/find_sessions_screen.dart';
import 'views/create_session_screen.dart';
import 'views/session_details_screen.dart';
import 'views/band_section_chat_screen.dart';
import 'views/public_event_calendar_screen.dart';
import 'views/public_event_details_screen.dart';
import 'models/public_calendar_event.dart';
import 'views/push_sound_admin_screen.dart';
import 'views/notification_center_screen.dart';
import 'views/manage_events_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Custom error handler to present errors on screen in release mode
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    runApp(ErrorApp(error: details.toString()));
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    runApp(ErrorApp(error: "$error\n$stack"));
    return true;
  };

  try {
    if (kIsWeb) {
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: "AIzaSyDsIItykulJQ-Nw0lg_DCZvCUxyD_Z1HYo",
          authDomain: "musiciansapp-35f70.firebaseapp.com",
          databaseURL: "https://musiciansapp-35f70-default-rtdb.europe-west1.firebasedatabase.app",
          projectId: "musiciansapp-35f70",
          storageBucket: "musiciansapp-35f70.firebasestorage.app",
          messagingSenderId: "674065132924",
          appId: "1:674065132924:web:e4e3bd93847249b68488f9",
        ),
      );
    } else {
      await Firebase.initializeApp();
    }
  } catch (e, stack) {
    debugPrint("Firebase initialization error: $e");
    runApp(ErrorApp(error: "Firebase Init Error: $e\n$stack"));
    return;
  }
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  static final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  const MyApp({super.key});

  static Route<void>? buildDiscoveryRoute(RouteSettings settings) {
    final name = Uri.tryParse(settings.name ?? '')?.path;
    final isMap = name == '/gig-map';
    final isLive = name == '/live' ||
        name == '/go-live' ||
        name == '/live-broadcast' ||
        (name?.startsWith('/live-broadcast/') ?? false);
    if (!isMap && !isLive) return null;
    final target = settings.arguments;
    if (isMap && target is SubRequestMapTarget) {
      return MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => GigMapPage(requestTarget: target),
      );
    }

    final enabled = FeatureToggles.enableMapView &&
        (isMap || FeatureFlags.enableRealLiveBroadcasts);
    final title = isMap ? 'Map View' : 'Live broadcasts';
    return MaterialPageRoute<void>(
      settings: settings,
      builder: (context) => enabled
          ? GigMapPage(
              initialPublicEventId: target is PublicCalendarEvent
                  ? target.id
                  : null,
            )
          : Scaffold(
              appBar: AppBar(title: Text(title)),
              body: Center(child: Text('$title currently unavailable.')),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<AppState>(
      create: (_) => AppState(),
      child: MaterialApp(
        navigatorKey: navigatorKey,
        navigatorObservers: [appRouteObserver],
        title: 'Musicians Only',
        builder: (context, child) {
          if (child == null) return const SizedBox.shrink();

          final screenWidth = MediaQuery.of(context).size.width;
          if (screenWidth <= 500) {
            return child;
          }

          // Responsive Desktop Web: Keep mobile viewport centered with modern frame
          const double maxAppWidth = 460.0;
          final double mediaHeight = MediaQuery.of(context).size.height;
          return Container(
            color: const Color(0xFF070512),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: maxAppWidth,
                ),
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F0C20),
                    border: const Border.symmetric(
                      vertical: BorderSide(color: Color(0xFF28234D), width: 1.5),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.7),
                        blurRadius: 35,
                        spreadRadius: 4,
                        offset: const Offset(0, 10),
                      ),
                      BoxShadow(
                        color: const Color(0xFF6C5CE7).withValues(alpha: 0.12),
                        blurRadius: 50,
                      ),
                    ],
                  ),
                  child: ClipRect(
                    child: MediaQuery(
                      data: MediaQuery.of(context).copyWith(
                        size: Size(
                          screenWidth > maxAppWidth ? maxAppWidth : screenWidth,
                          mediaHeight,
                        ),
                      ),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
        theme: AppTheme.darkTheme,
        debugShowCheckedModeBanner: false,
        initialRoute: '/',
        routes: {
          '/': (context) => const AuthGate(),
          '/login': (context) => const LoginScreen(),
          '/register': (context) => const RegisterScreen(),
          '/main-nav': (context) => const MainNavigationWrapper(),
          '/inbox': (context) => const InboxScreen(),
          '/edit-profile': (context) => const EditProfileScreen(),
          '/find-sub': (context) => const FindSubScreen(),
          '/create-band': (context) => const CreateBandScreen(),
          '/browse-musicians': (context) => const BrowseMusiciansScreen(),
          '/favorites': (context) => const BrowseMusiciansScreen(favoritesOnly: true),
          '/find-gigs': (context) => const FindGigsScreen(),
          '/band-room': (context) => const BandRoomChatScreen(),
          '/profile': (context) => const ProfileTabScreen(),
          '/producer-search': (context) => const ProducerSearchScreen(),
          '/marketplace': (context) => const MarketplacePage(),
          '/create-listing': (context) => const CreateListingPage(),
          '/my-listings': (context) => const MyListingsPage(),
          '/collabs': (context) => const CollabsLandingScreen(),
          '/find-studios': (context) => const FindStudiosScreen(),
          '/edit-studio': (context) => const EditStudioScreen(),
          '/find-sessions': (context) => const FindSessionsScreen(),
          '/create-session': (context) => const CreateSessionScreen(),
          if (FeatureFlags.enableDebugTools)
            '/admin-push-sounds': (context) => const PushSoundAdminScreen(),
          '/notifications': (context) => const NotificationCenterScreen(),
          '/manage-events': (context) => const ManageEventsScreen(),
        },
        onGenerateRoute: (settings) {
          final discoveryRoute = buildDiscoveryRoute(settings);
          if (discoveryRoute != null) return discoveryRoute;

          if (settings.name == '/edit-band') {
            final band = settings.arguments as Band;
            return MaterialPageRoute(
              builder: (context) => EditBandInfoScreen(
                band: band,
              ),
              settings: settings,
            );
          }

          if (settings.name == '/listing-details') {
            final listing = settings.arguments as Listing;
            return MaterialPageRoute(
              builder: (context) => ListingDetailsPage(
                listing: listing,
              ),
              settings: settings,
            );
          }

          if (settings.name == '/find-collabs') {
            final role = settings.arguments as String? ?? 'songwriter';
            return MaterialPageRoute(
              builder: (context) => FindCollabsScreen(
                role: role,
              ),
              settings: settings,
            );
          }

          if (settings.name == '/studio-details') {
            final studio = settings.arguments as CollabStudio;
            return MaterialPageRoute(
              builder: (context) => StudioDetailsScreen(
                studio: studio,
              ),
              settings: settings,
            );
          }

          if (settings.name == '/session-details') {
            final session = settings.arguments as CollabSession;
            return MaterialPageRoute(
              builder: (context) => SessionDetailsScreen(
                session: session,
              ),
              settings: settings,
            );
          }

          // Dynamic Routing with specific custom arguments
          if (settings.name == '/chat-detail') {
            final args = settings.arguments as Map<String, dynamic>? ?? {};
            return MaterialPageRoute(
              builder: (context) => ChatDetailScreen(
                conversationId: args['conversationId'] ?? '',
                receiverId: args['receiverId'] ?? '',
                receiverName: args['receiverName'] ?? 'Chat',
                expectAgreement: args['expectAgreement'] == true,
              ),
              settings: settings,
            );
          }

          if (settings.name == '/messages-group-chat') {
            final args = settings.arguments as Map<String, dynamic>? ?? {};
            return MaterialPageRoute(
              builder: (_) => BandSectionChatScreen.messagesGroup(
                conversationId: args['conversationId'] ?? '',
              ),
              settings: settings,
            );
          }

          if (settings.name == '/band-section-chat') {
            final args = settings.arguments as Map<String, dynamic>? ?? {};
            return MaterialPageRoute(
              builder: (context) => BandSectionChatScreen(
                conversationId: args['conversationId'] ?? '',
                bandId: args['bandId'],
                initialGroupName: args['groupName'],
              ),
              settings: settings,
            );
          }

          if (settings.name == '/event-calendar') {
            return MaterialPageRoute(
              builder: (context) => const PublicEventCalendarScreen(),
              settings: settings,
            );
          }

          if (settings.name == '/public-event-details') {
            final event = settings.arguments is PublicCalendarEvent
                ? settings.arguments as PublicCalendarEvent
                : null;
            return MaterialPageRoute(
              builder: (context) => PublicEventDetailsScreen(
                event: event,
              ),
              settings: settings,
            );
          }

          if (settings.name == '/calendar') {
            final bandId = settings.arguments as String?;
            return MaterialPageRoute(
              builder: (context) => CalendarScreen(
                bandId: bandId,
              ),
              settings: settings,
            );
          }

          if (settings.name == '/profile-detail') {
            final musician = settings.arguments as UserProfile;
            return MaterialPageRoute(
              builder: (context) => MusicianProfileScreen(
                musician: musician,
              ),
              settings: settings,
            );
          }

          if (settings.name == '/sub-request-responses') {
            final args = settings.arguments as Map<String, dynamic>? ?? {};
            return MaterialPageRoute(
              builder: (context) => SubRequestResponsesScreen(
                bandId: args['bandId'] ?? '',
              ),
              settings: settings,
            );
          }

          if (settings.name == '/sub-request-response-details') {
            final args = settings.arguments as Map<String, dynamic>? ?? {};
            return MaterialPageRoute(
              builder: (context) => SubRequestResponseDetailsScreen(
                subRequest: args['subRequest'] as SubRequest,
              ),
              settings: settings,
            );
          }

          if (settings.name == '/gig-details') {
            final subRequest = settings.arguments as SubRequest;
            return MaterialPageRoute(
              builder: (context) => SubRequestDetailsScreen(
                subRequest: subRequest,
              ),
              settings: settings,
            );
          }

          if (settings.name == '/receipt') {
            final args = settings.arguments as Map<String, dynamic>? ?? {};
            return MaterialPageRoute(
              builder: (context) => ReceiptScreen(
                name: args['name'] ?? '',
                voicePart: args['voicePart'] ?? '',
                date: args['date'] ?? '',
                startTime: args['startTime'] ?? '',
                endTime: args['endTime'] ?? '',
                conversationId: args['conversationId'] ?? '',
                receiverUserId: args['receiverUserId'] ?? '',
              ),
              settings: settings,
            );
          }

          return null; // Let initialRoute / routes handle standard declarations
        },
      ),
    );
  }
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);

    if (appState.isLoading) {
      return Scaffold(
        body: Container(
          decoration: const BoxDecoration(
            gradient: AppTheme.backgroundGradient,
          ),
          child: const Center(
            child: CircularProgressIndicator(
              color: AppTheme.primaryAccent,
            ),
          ),
        ),
      );
    }

    if (appState.currentUserProfile != null) {
      return const MainNavigationWrapper();
    } else {
      return const LoginScreen();
    }
  }
}

class ErrorApp extends StatelessWidget {
  final String error;
  const ErrorApp({super.key, required this.error});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        backgroundColor: Color(0xFF1E0B36),
        body: SafeArea(
          child: Padding(
            padding: EdgeInsets.all(24.0),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Initialization/Runtime Error Details:",
                    style: GoogleFonts.inter(
                      color: Colors.redAccent,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.black45,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.redAccent.withOpacity(0.3)),
                    ),
                    child: Text(
                      error,
                      style: GoogleFonts.inter(
                        color: Colors.white70,
                        fontSize: 14,
                        
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
