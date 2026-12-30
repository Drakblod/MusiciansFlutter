import 'config/feature_flags.dart';
import 'config/feature_toggles.dart';
import 'dart:async';
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';

import 'providers/app_state.dart';
import 'theme/app_theme.dart';
import 'widgets/ios_keyboard_dismiss.dart';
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

void main() {
  if (kDebugMode) {
    _startApp();
  } else {
    guardRuntimeErrors(_startApp);
  }
}

// Web does not dispatch all uncaught futures to PlatformDispatcher.onError.
// Keep binding initialization and runApp in the same zone.
void guardRuntimeErrors(VoidCallback start) {
  runZonedGuarded(start, (_, _) => _showRuntimeError());
}

void _startApp() {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kDebugMode) {
    // Don't tear down a signed-in session for an isolated widget or async error.
    FlutterError.onError = (_) {
      FlutterError.presentError(
        const FlutterErrorDetails(exception: 'A Flutter operation failed.'),
      );
    };
    ErrorWidget.builder = safeBuildError;
    PlatformDispatcher.instance.onError = (_, _) {
      _showRuntimeError();
      return true;
    };
  }
  runApp(const AppStartup(initialize: _initializeFirebase, child: MyApp()));
}

Future<void> _initializeFirebase() async {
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
    if (isMap && target is SubRequestMapTarget &&
        (target.request != null || FeatureToggles.enableMapView)) {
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
        title: 'Musicians',
        scaffoldMessengerKey: appMessengerKey,
        builder: (context, navigator) {
          if (navigator == null) return const SizedBox.shrink();
          final child = IosKeyboardDismiss(child: navigator);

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
            // A web reload restores the route but not the assignment result.
            // Never fabricate a confirmation or a chat target from an empty URL.
            final args = settings.arguments;
            if (args is! Map<String, dynamic> || args.isEmpty) {
              return MaterialPageRoute(
                builder: (_) => const AuthGate(),
                settings: const RouteSettings(name: '/'),
              );
            }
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

final appMessengerKey = GlobalKey<ScaffoldMessengerState>();
bool _runtimeErrorVisible = false;

void _showRuntimeError() {
  if (_runtimeErrorVisible) return;
  final messenger = appMessengerKey.currentState;
  if (messenger == null) return;
  _runtimeErrorVisible = true;
  messenger.showSnackBar(
    const SnackBar(content: Text('Something went wrong. Please try again.')),
  ).closed.whenComplete(() => _runtimeErrorVisible = false);
}

Widget safeBuildError(FlutterErrorDetails _) =>
    ErrorWidget.withDetails(message: 'This part of the screen could not load.');

class AppStartup extends StatefulWidget {
  const AppStartup({super.key, required this.initialize, required this.child});

  final Future<void> Function() initialize;
  final Widget child;

  @override
  State<AppStartup> createState() => _AppStartupState();
}

class _AppStartupState extends State<AppStartup> {
  late Future<void> _attempt = Future.sync(widget.initialize);

  @override
  Widget build(BuildContext context) {
    final current = _attempt;
    return FutureBuilder<void>(
      future: current,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const ColoredBox(color: Color(0xFF1E0B36));
        }
        if (!snapshot.hasError) return widget.child;
        if (kDebugMode) {
          debugPrint('Startup failed: ${snapshot.error}\n${snapshot.stackTrace}');
        }
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData.dark(),
          home: Scaffold(
            backgroundColor: const Color(0xFF1E0B36),
            body: SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Musicians could not start. Please try again.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () {
                          if (identical(current, _attempt)) {
                            final next = Future<void>.sync(widget.initialize);
                            setState(() {
                              _attempt = next;
                            });
                          }
                        },
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
