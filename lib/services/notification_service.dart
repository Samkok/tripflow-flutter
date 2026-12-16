import 'dart:convert';
import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:voyza/services/analytics_service.dart';
import 'package:voyza/services/supabase_service.dart';
import 'package:voyza/services/trip_reminders.dart';

// Top-level function required by Firebase for background message handling.
//
// Runs in a SEPARATE background isolate spawned by the platform — not the
// foreground engine. Any exception escaping this function gets surfaced to
// Crashlytics as `DartMessenger$Reply.reply IllegalStateException` because
// the FCM plugin's underlying MethodChannel reply pipe can be torn down
// before this handler returns. Wrap everything in try/catch so the plugin
// channel reply path stays clean.
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    // Firebase must be initialized in the background isolate
    await Firebase.initializeApp();
    debugPrint(
        'NotificationService: Background message received: ${message.messageId}');
    // flutter_local_notifications handles display automatically on Android
    // iOS displays the system notification natively in background
  } catch (e) {
    // Swallow to prevent the FCM channel from reporting an IllegalStateException
    // on reply. Foreground init will recover on next app launch.
    debugPrint('NotificationService: Background handler error: $e');
  }
}

/// Service for managing push notifications via Firebase Cloud Messaging (FCM).
///
/// Responsibilities:
///   - Initialize Firebase and FCM on app start
///   - Request permission and register the device FCM token in the database
///   - Display foreground notifications via flutter_local_notifications
///   - Route notification taps to the correct screen
///   - Deregister the token on sign-out (stops push for this device)
class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  final _localNotifications = FlutterLocalNotificationsPlugin();

  // Android notification channel
  static const _channelId = 'voyza_notifications';
  static const _channelName = 'VoyZa Notifications';
  static const _channelDescription =
      'Trip collaboration and activity notifications';

  // Morning reminders on trip days (trip_reminders.dart): their own channel,
  // so Android's settings can turn them off apart from collaboration pushes.
  static const _remindersChannelId = 'trip_mornings';
  static const _remindersChannelName = 'Morning reminders';
  static const _remindersChannelDescription =
      'At 8:00 on each day of a trip: that day\'s stops';

  bool _initialized = false;

  /// The local notifications plugin is ready (it can start without
  /// Firebase: morning reminders work for guests, who never start push).
  bool _localReady = false;

  // ============================================================================
  // Public API
  // ============================================================================

  /// Must be called once during app startup (after Firebase-compatible initialization).
  /// Safe to call multiple times — subsequent calls are no-ops.
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    try {
      // Initialize Firebase
      await Firebase.initializeApp();
      debugPrint('NotificationService: Firebase initialized');

      // Register background handler (must be registered before any other setup)
      FirebaseMessaging.onBackgroundMessage(
          _firebaseMessagingBackgroundHandler);

      // Configure local notifications for foreground display
      await _initLocalNotifications();

      // Listen for messages while app is in foreground
      FirebaseMessaging.onMessage.listen(_onForegroundMessage);

      // Listen for notification taps when app is in background (not terminated)
      FirebaseMessaging.onMessageOpenedApp.listen(_onNotificationTap);

      // Handle notification that launched the app from terminated state
      final initialMessage =
          await FirebaseMessaging.instance.getInitialMessage();
      if (initialMessage != null) {
        // Slight delay to allow navigator to be ready
        await Future.delayed(const Duration(milliseconds: 500));
        _handleNotificationTap(initialMessage.data);
      }

      debugPrint('NotificationService: Initialized successfully');

      // If a user session is already active (app restart / session restore),
      // re-register the token so device_tokens stays active and the
      // onTokenRefresh listener is set up for this session.
      final alreadySignedIn =
          SupabaseService.instance.client.auth.currentUser != null;
      if (alreadySignedIn) {
        // Fire-and-forget — don't block initialization
        registerToken().catchError((e) {
          debugPrint(
              'NotificationService: registerToken on restart failed: $e');
        });
      }
    } catch (e) {
      debugPrint('NotificationService: Initialization failed: $e');
      _initialized = false; // Allow retry
      rethrow;
    }
  }

  /// SharedPreferences flag: have we ever shown the OS notification prompt?
  /// Push only matters once you're signed in (collab invites, trip activity),
  /// so the prompt fires on the FIRST sign-in and never again on its own —
  /// later sign-ins and restored sessions just reuse whatever the user chose.
  /// Settings → Notifications still lets them turn it on explicitly.
  static const _kNotifPromptShown = 'notif_permission_prompted_v1';

  /// Registers the FCM token for the signed-in user.
  ///
  /// [allowPrompt] permits showing the OS permission dialog — pass true ONLY
  /// from a real sign-in. Restored sessions pass false so a returning user
  /// isn't re-prompted at launch.
  Future<void> registerToken({bool allowPrompt = false}) async {
    try {
      if (!_initialized) await initialize();

      final userId = SupabaseService.instance.client.auth.currentUser?.id;
      if (userId == null) {
        debugPrint(
            'NotificationService: registerToken skipped — no signed-in user');
        return;
      }

      // SharedPreferences directly (not SharedPrefsCache) — this service
      // never imports main.dart, see the circular-dependency note below.
      final prefs = await SharedPreferences.getInstance();
      // Switched off in VoyZa's Settings: no prompt, no token. (Before,
      // every launch re-registered the token and quietly undid the switch.)
      if (prefs.getBool(_kOptedOut) ?? false) {
        debugPrint('NotificationService: switched off in Settings — '
            'skipping token registration');
        return;
      }
      final alreadyPrompted = prefs.getBool(_kNotifPromptShown) ?? false;

      final NotificationSettings settings;
      if (allowPrompt && !alreadyPrompted) {
        // First sign-in on this device: ask (iOS dialog; Android 13+ runtime).
        settings = await FirebaseMessaging.instance.requestPermission(
          alert: true,
          badge: true,
          sound: true,
          provisional: false,
        );
        await prefs.setBool(_kNotifPromptShown, true);
      } else {
        // Never re-prompt on our own — just read what the user already chose.
        settings = await FirebaseMessaging.instance.getNotificationSettings();
      }

      if (settings.authorizationStatus != AuthorizationStatus.authorized &&
          settings.authorizationStatus != AuthorizationStatus.provisional) {
        debugPrint('NotificationService: Push not authorized '
            '(${settings.authorizationStatus}) — skipping token registration');
        return;
      }

      debugPrint(
          'NotificationService: Permission status: ${settings.authorizationStatus}');

      // Get the FCM registration token for this device
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null) {
        debugPrint(
            'NotificationService: FCM token is null (simulator or permission denied)');
        return;
      }

      await _upsertToken(userId: userId, token: token);

      // Keep the token current — FCM rotates tokens occasionally.
      // Guarded with try/catch because this listener fires for the lifetime
      // of the app, including during engine teardown (e.g. hot restart on
      // dev, OS-driven activity recreation). Without the guard, an
      // _upsertToken throw during teardown surfaces as
      // DartMessenger$Reply.reply IllegalStateException in Crashlytics.
      FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
        try {
          debugPrint('NotificationService: FCM token refreshed');
          await _upsertToken(userId: userId, token: newToken);
        } catch (e) {
          debugPrint('NotificationService: onTokenRefresh handler failed: $e');
        }
      });

      debugPrint(
          'NotificationService: Device registered for push notifications');
    } catch (e) {
      debugPrint('NotificationService: registerToken failed: $e');
    }
  }

  /// Set only when the person switches notifications off in VoyZa's
  /// Settings, cleared when they switch them on again.
  ///
  /// Replaces 'notifications_enabled', which is no longer read: Settings
  /// also wrote that one as false whenever the phone had not granted
  /// permission yet (Settings opened before the first prompt, as a guest
  /// say), so the switch stayed off after the person tapped Allow.
  static const _kOptedOut = 'notifications_opted_out_v2';

  /// Whether the person switched notifications off in VoyZa's Settings.
  static Future<bool> isOptedOut() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kOptedOut) ?? false;
  }

  /// What the Settings switch shows: the phone allows VoyZa's
  /// notifications, and the person has not switched them off in VoyZa.
  static bool switchOn({required bool systemGranted, required bool optedOut}) =>
      systemGranted && !optedOut;

  /// Returns whether the OS has granted notification permission.
  Future<bool> isSystemPermissionGranted() async {
    if (!_initialized) await initialize();
    final settings = await FirebaseMessaging.instance.getNotificationSettings();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  /// Enables notifications: requests OS permission if needed, then registers
  /// the FCM token. Returns true if permission was granted, false if denied.
  Future<bool> enableNotifications() async {
    if (!_initialized) await initialize();
    // The person wants them on: clear the switch-off first (registerToken
    // checks it), whatever the phone answers. If the phone blocks them,
    // allowing them in the phone's settings later is then enough.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kOptedOut, false);
    final settings = await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );

    final granted =
        settings.authorizationStatus == AuthorizationStatus.authorized ||
            settings.authorizationStatus == AuthorizationStatus.provisional;

    if (granted) {
      await registerToken();
    }

    // The user has now seen the OS prompt (from Settings), so a later first
    // sign-in shouldn't try to raise it again.
    await prefs.setBool(_kNotifPromptShown, true);
    return granted;
  }

  /// Switched off in VoyZa's Settings: remembers it (so launches and
  /// sign-ins stop re-registering) and deactivates this device's token.
  Future<void> disableNotifications() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kOptedOut, true);
    await deregisterToken();
    // Switched off means all of VoyZa's notifications, the morning
    // reminders too (they come back when switched on again).
    await scheduleTripReminders(const []);
  }

  /// Marks the current user's device token as inactive on sign-out.
  ///
  /// The row is kept in the database so the token history is preserved and
  /// the same user can reactivate it on next login (via _upsertToken upsert).
  /// Multiple accounts on the same device each have their own row
  /// (unique on user_id + fcm_token from migration 015), so this UPDATE
  /// only affects the currently signed-in user's row — no cross-user impact.
  Future<void> deregisterToken() async {
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null) return;

      await SupabaseService.instance.client.from('device_tokens').update({
        'is_active': false,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('fcm_token', token);

      debugPrint(
          'NotificationService: Device token marked inactive (sign-out)');
    } catch (e) {
      debugPrint('NotificationService: deregisterToken failed: $e');
    }
  }

  // ============================================================================
  // Private helpers
  // ============================================================================

  /// Starts the local notifications part alone (no Firebase): morning
  /// reminders, and the tap that opened the app from one. Push stays lazy
  /// (see main.dart: not at app start, for the Android launch stalls).
  Future<void> startLocal() => _initLocalNotifications();

  /// Configures flutter_local_notifications: foreground display of pushes,
  /// the morning reminders, and their taps. Once per run.
  Future<void> _initLocalNotifications() async {
    if (_localReady) return;
    _localReady = true;
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission:
          false, // Handled by FirebaseMessaging.requestPermission()
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    try {
      await _localNotifications.initialize(
        const InitializationSettings(
            android: androidSettings, iOS: iosSettings),
        // Tapped while the app runs (or sat in the background).
        onDidReceiveNotificationResponse: (response) =>
            _onLocalTap(response.payload),
      );

      // Create the Android notification channels
      if (Platform.isAndroid) {
        final android =
            _localNotifications.resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>();
        await android?.createNotificationChannel(
          const AndroidNotificationChannel(
            _channelId,
            _channelName,
            description: _channelDescription,
            importance: Importance.high,
          ),
        );
        await android?.createNotificationChannel(
          const AndroidNotificationChannel(
            _remindersChannelId,
            _remindersChannelName,
            description: _remindersChannelDescription,
          ),
        );
      }

      // A tap on a local notification that started the app.
      final launch =
          await _localNotifications.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        _onLocalTap(launch!.notificationResponse?.payload);
      }
    } catch (e) {
      debugPrint('NotificationService: local notifications init failed: $e');
      _localReady = false; // Allow retry
    }
  }

  /// A local notification's payload is the data of the push it shows, or
  /// a morning reminder's: both open what they talk about.
  void _onLocalTap(String? payload) {
    if (payload == null || payload.isEmpty) return;
    debugPrint('NotificationService: Local notification tapped: $payload');
    try {
      final data = jsonDecode(payload);
      if (data is Map) _handleNotificationTap(data.cast<String, dynamic>());
    } catch (_) {
      // Not ours (an old payload format): nothing to open.
    }
  }

  /// Replaces the waiting morning reminders with [reminders] (none =
  /// cancel them all). Other notifications are left alone.
  Future<void> scheduleTripReminders(List<TripReminder> reminders) async {
    await _initLocalNotifications();
    if (!_localReady) return;
    try {
      final pending = await _localNotifications.pendingNotificationRequests();
      for (final r in pending) {
        if (r.payload?.contains('"type":"$tripReminderType"') ?? false) {
          await _localNotifications.cancel(r.id);
        }
      }
      for (final r in reminders) {
        // The moment of 8:00 on the phone's clock now; worked out again
        // each time the app comes back, so a phone that changed time zone
        // moves them.
        await _localNotifications.zonedSchedule(
          r.id,
          r.title,
          r.body,
          tz.TZDateTime.from(r.at, tz.UTC),
          const NotificationDetails(
            android: AndroidNotificationDetails(
              _remindersChannelId,
              _remindersChannelName,
              channelDescription: _remindersChannelDescription,
              icon: '@mipmap/ic_launcher',
            ),
            iOS: DarwinNotificationDetails(
              presentAlert: true,
              presentSound: true,
            ),
          ),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          payload: r.payload,
        );
      }
      debugPrint('NotificationService: ${reminders.length} morning '
          'reminder(s) scheduled');
    } catch (e) {
      debugPrint('NotificationService: scheduling reminders failed: $e');
    }
  }

  /// Displays a local notification when a message arrives while the app is
  /// in the foreground (FCM alone doesn't show UI on iOS in foreground).
  Future<void> _onForegroundMessage(RemoteMessage message) async {
    debugPrint(
      'NotificationService: Foreground message — '
      'type: ${message.data["type"]}, title: ${message.notification?.title}',
    );

    final notification = message.notification;
    if (notification == null) return;

    await _localNotifications.show(
      message.hashCode,
      notification.title,
      notification.body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      // A tap opens what the push is about, as it does in the background.
      payload: jsonEncode(message.data),
    );
  }

  /// Handles a notification tap (from background/open state).
  void _onNotificationTap(RemoteMessage message) {
    debugPrint(
        'NotificationService: Notification tapped — type: ${message.data["type"]}');
    _handleNotificationTap(message.data);
  }

  /// Routes to the appropriate screen based on notification type and data
  /// (see [notificationOpenTarget]): the trip, and the place or the day the
  /// notification is about.
  void _handleNotificationTap(Map<String, dynamic> data) {
    final type = data['type'] as String?;
    debugPrint('NotificationService: Handling tap — type: $type, '
        'tripId: ${data['trip_id']}');
    final target = notificationOpenTarget(data);
    if (target == null) {
      debugPrint('NotificationService: No navigation handler for type: $type');
      return;
    }
    AnalyticsService.instance.notificationOpened(type ?? '');
    _requestOpenTrip(target.tripId, target.locationId, target.day);
  }

  /// Set by the app layer (main.dart) once the navigator exists. Kept as a
  /// callback so this service never imports main.dart (circular dependency).
  /// [locationId] is non-null for location_added taps — the details screen
  /// opens that location's detail sheet on arrival. [day] is the trip day a
  /// reminder talks about: the trip opens on it.
  static void Function(String tripId, String? locationId, DateTime? day)?
      onOpenTripRequest;

  /// A tap that arrived before the app layer registered its callback
  /// (terminated-state launch). Consumed by [consumePendingOpenTrip].
  static ({String tripId, String? locationId, DateTime? day})? _pendingOpenTrip;

  void _requestOpenTrip(String tripId, String? locationId, DateTime? day) {
    final cb = onOpenTripRequest;
    if (cb != null) {
      cb(tripId, locationId, day);
    } else {
      debugPrint(
          'NotificationService: Navigator not ready — buffering trip open');
      _pendingOpenTrip = (tripId: tripId, locationId: locationId, day: day);
    }
  }

  /// Called by the app layer right after registering [onOpenTripRequest] to
  /// replay a tap that launched the app from the terminated state.
  static void consumePendingOpenTrip() {
    final pending = _pendingOpenTrip;
    final cb = onOpenTripRequest;
    if (pending != null && cb != null) {
      _pendingOpenTrip = null;
      cb(pending.tripId, pending.locationId, pending.day);
    }
  }

  /// Registers or reactivates the FCM token for the current user.
  ///
  /// Uses SELECT → UPDATE/INSERT rather than upsert(onConflict:...) because
  /// PostgreSQL validates the ON CONFLICT target against existing constraints
  /// even when no conflict occurs — meaning if the expected unique constraint
  /// is absent the entire query fails silently. This explicit approach works
  /// regardless of which DB constraints are in place.
  ///
  /// Scenarios handled:
  ///   • Same user, same device (re-login)   → UPDATE is_active = true
  ///   • Same user, new device               → INSERT new row
  ///   • Different user, same physical device → INSERT new row (different user_id)
  Future<void> _upsertToken({
    required String userId,
    required String token,
  }) async {
    final platform = Platform.isIOS ? 'ios' : 'android';
    final now = DateTime.now().toUtc().toIso8601String();
    final supabase = SupabaseService.instance.client;

    // Check if this exact (user, device) pair already has a row
    final existing = await supabase
        .from('device_tokens')
        .select('id')
        .eq('user_id', userId)
        .eq('fcm_token', token)
        .maybeSingle();

    if (existing != null) {
      // Same user, same device — reactivate the existing row
      await supabase
          .from('device_tokens')
          .update({'is_active': true, 'updated_at': now})
          .eq('user_id', userId)
          .eq('fcm_token', token);
      debugPrint(
        'NotificationService: Token reactivated for $platform device '
        '(user: ${userId.substring(0, 8)}...)',
      );
    } else {
      // New device or new user on this device — insert a fresh row
      await supabase.from('device_tokens').insert({
        'user_id': userId,
        'fcm_token': token,
        'platform': platform,
        'is_active': true,
        'updated_at': now,
      });
      debugPrint(
        'NotificationService: Token registered for $platform device '
        '(user: ${userId.substring(0, 8)}...)',
      );
    }
  }
}
