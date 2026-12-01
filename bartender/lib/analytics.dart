import 'dart:async';

import 'package:posthog_flutter/posthog_flutter.dart';

/// Product events from the bartender app.
///
/// Events never carry guest data: no names, Staff IDs or QR contents. They
/// describe what happened (a check, a confirmation, a sync) and how long it
/// took, grouped by the event and the phone that sent them.
abstract interface class Analytics {
  void track(String event, [Map<String, Object> properties]);
}

/// Used for demo builds, tests and any build without a PostHog key.
class NoAnalytics implements Analytics {
  const NoAnalytics();

  @override
  void track(String event, [Map<String, Object> properties = const {}]) {}
}

class PostHogAnalytics implements Analytics {
  PostHogAnalytics._();

  /// Starts PostHog, or returns [NoAnalytics] if it can't. Analytics must
  /// never stop the bartender from scanning.
  static Future<Analytics> start({
    required String projectToken,
    required String host,
    required String eventId,
    required String deviceId,
    required bool live,
  }) async {
    try {
      final config = PostHogConfig(projectToken)
        ..host = host
        // Only the events below plus app open/close; nothing recorded on
        // screen, no surveys or feature flags.
        ..captureApplicationLifecycleEvents = true
        ..sessionReplay = false
        ..surveys = false
        ..preloadFeatureFlags = false
        ..sendFeatureFlagEvent = false
        ..personProfiles = PostHogPersonProfiles.never
        // Send in small batches; queued events survive going offline.
        ..flushAt = 10;
      config.rageClickConfig.enabled = false;
      final posthog = Posthog();
      await posthog.setup(config).timeout(const Duration(seconds: 3));
      // Attached to every event, so results can be split by event and phone.
      await posthog.registerOptions({
        'drink_pass_event_id': eventId,
        'drink_pass_device_id': deviceId,
        'live': live,
      });
      return PostHogAnalytics._();
    } on Object {
      return const NoAnalytics();
    }
  }

  @override
  void track(String event, [Map<String, Object> properties = const {}]) {
    unawaited(
      Posthog()
          .capture(eventName: event, properties: properties)
          .catchError((Object _) {}),
    );
  }
}
