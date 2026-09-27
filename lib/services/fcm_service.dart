import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/material.dart';

/// ─── Background Handler ─────────────────────────────────────────────────────
/// MUST be a top-level function (outside any class)
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  debugPrint('[FCM] Background message received: ${message.messageId}');
  debugPrint('[FCM] Title: ${message.notification?.title}');
  debugPrint('[FCM] Body: ${message.notification?.body}');
  debugPrint('[FCM] Data: ${message.data}');
}

/// ─── FCM Service ────────────────────────────────────────────────────────────
class FCMService {
  FCMService._();
  static final FCMService instance = FCMService._();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  // Android notification channel — must match AndroidManifest.xml value
  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'high_importance_channel', // id
    'High Importance Notifications', // name
    description: 'Used for ride and driver notifications.',
    importance: Importance.high,
    playSound: true,
    enableVibration: true,
  );

  String? _fcmToken;
  String? get fcmToken => _fcmToken;

  // Optional: set this from your app to handle screen navigation on tap
  Function(Map<String, dynamic> data)? onNotificationTap;

  // ─── Initialize ─────────────────────────────────────────────────────────
  Future<void> initialize() async {
    await _requestPermission();
    await _setupLocalNotifications();
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    await _initToken();
    _listenForeground();
    _listenBackgroundTap();
    await _handleTerminatedAppMessage();
  }

  // ─── 1. Request Permission ───────────────────────────────────────────────
  Future<void> _requestPermission() async {
    final NotificationSettings settings = await _messaging.requestPermission(
      alert: true,
      announcement: false,
      badge: true,
      carPlay: false,
      criticalAlert: false,
      provisional: false,
      sound: true,
    );

    debugPrint('[FCM] Permission status: ${settings.authorizationStatus}');

    // iOS: show notification banner even when app is in foreground
    if (Platform.isIOS) {
      await _messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
    }
  }

  // ─── 2. Local Notifications Setup ───────────────────────────────────────
  Future<void> _setupLocalNotifications() async {
    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    const DarwinInitializationSettings iosSettings =
        DarwinInitializationSettings(
          requestAlertPermission: false, // handled by firebase_messaging above
          requestBadgePermission: false,
          requestSoundPermission: false,
        );

    // ✅ initialize() uses named `settings:` param per the package source
    await _localNotifications.initialize(
      settings: const InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      ),
      onDidReceiveNotificationResponse: _onLocalNotificationTapped,
    );

    // Create the Android high-importance channel
    await _localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(_channel);
  }

  // ─── 3. Get & Watch FCM Token ────────────────────────────────────────────
  Future<void> _initToken() async {
    _fcmToken = await _messaging.getToken();
    debugPrint('[FCM] Token: $_fcmToken');

    // Token can rotate after reinstall / restore — keep backend in sync
    _messaging.onTokenRefresh.listen((newToken) {
      _fcmToken = newToken;
      debugPrint('[FCM] Token refreshed: $newToken');
    });
  }

  /// The token to register with the backend when the driver signs in.
  ///
  /// The one fetched at startup when there is one. Otherwise Firebase is asked
  /// again: startup may have finished before a token was issued, and logout
  /// deletes it, so a driver who signs out and straight back in has none
  /// cached. Throws if none arrives within [timeout] (offline, no Play
  /// Services), so the caller decides how to sign in without push.
  Future<String?> currentToken({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final cached = _fcmToken;
    if (cached != null && cached.isNotEmpty) return cached;

    final token = await _messaging.getToken().timeout(timeout);
    if (token == null || token.isEmpty) return null;
    _fcmToken = token;
    return token;
  }

  // ─── 4. Foreground Messages ──────────────────────────────────────────────
  void _listenForeground() {
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      debugPrint('[FCM] Foreground message: ${message.notification?.title}');
      _showLocalNotification(message);
    });
  }

  // ─── 5. Background → Notification Tapped ────────────────────────────────
  void _listenBackgroundTap() {
    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      debugPrint('[FCM] Tapped from background: ${message.data}');
      _handleNavigation(message.data);
    });
  }

  // ─── 6. Terminated → Notification Tapped ────────────────────────────────
  Future<void> _handleTerminatedAppMessage() async {
    final RemoteMessage? initialMessage = await _messaging.getInitialMessage();
    if (initialMessage != null) {
      debugPrint('[FCM] Launched from terminated via notification');
      await Future.delayed(const Duration(milliseconds: 500));
      _handleNavigation(initialMessage.data);
    }
  }

  // ─── Show Local Notification (Android foreground) ───────────────────────
  Future<void> _showLocalNotification(RemoteMessage message) async {
    final RemoteNotification? notification = message.notification;
    if (notification == null) return;

    // ✅ show() uses ALL named params per the package source:
    //    id:, title:, body:, notificationDetails:, payload:
    await _localNotifications.show(
      id: notification.hashCode,
      title: notification.title,
      body: notification.body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
          playSound: true,
          enableVibration: true,
          styleInformation: BigTextStyleInformation(
            notification.body ?? '',
            contentTitle: notification.title,
          ),
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: message.data.toString(),
    );
  }

  // ─── Local Notification Tap ──────────────────────────────────────────────
  void _onLocalNotificationTapped(NotificationResponse response) {
    debugPrint('[FCM] Local notification tapped: ${response.payload}');
    // payload is message.data.toString() — parse and navigate as needed
  }

  // ─── Navigation Handler ──────────────────────────────────────────────────
  void _handleNavigation(Map<String, dynamic> data) {
    debugPrint('[FCM] Navigate with data: $data');
    onNotificationTap?.call(data);
    // e.g. navigatorKey.currentState?.pushNamed(data['screen']);
  }

  // ─── Topic Subscription ──────────────────────────────────────────────────
  Future<void> subscribeToTopic(String topic) async {
    await _messaging.subscribeToTopic(topic);
    debugPrint('[FCM] Subscribed: $topic');
  }

  Future<void> unsubscribeFromTopic(String topic) async {
    await _messaging.unsubscribeFromTopic(topic);
    debugPrint('[FCM] Unsubscribed: $topic');
  }

  // ─── Delete Token on Logout ──────────────────────────────────────────────
  Future<void> deleteToken() async {
    await _messaging.deleteToken();
    _fcmToken = null;
    debugPrint('[FCM] Token deleted');
  }
}
