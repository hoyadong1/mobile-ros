import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform, visibleForTesting;
import 'package:flutter/services.dart';

/// Speaking an instruction to the assistant (Android): the system's speech recogniser shows its own screen,
/// asks for the microphone itself, and hands back the words. Nothing is recorded by the app.
class VoiceInput {
  VoiceInput._();
  static const _channel = MethodChannel('mobile_ros/voice');
  static bool? _available;

  /// For tests: what [listen] returns, instead of the system.
  @visibleForTesting
  static Future<String?> Function(String language)? debugListen;

  /// Whether a speech recogniser is on this phone (asked once).
  static Future<bool> available() async {
    if (debugListen != null) return true;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return _available ??= await _channel.invokeMethod<bool>('available') ?? false;
    } catch (_) {
      return _available = false;
    }
  }

  /// The words spoken, in [language] (a BCP 47 tag such as ko-KR), or null when nothing was said.
  static Future<String?> listen(String language, {String? prompt}) async {
    final fake = debugListen;
    if (fake != null) return fake(language);
    try {
      final text = await _channel.invokeMethod<String>('listen', {'language': language, 'prompt': ?prompt});
      return text == null || text.trim().isEmpty ? null : text.trim();
    } catch (_) {
      return null;
    }
  }

  /// The speech language for an app language code.
  static String languageTag(String code) => switch (code) {
        'ko' => 'ko-KR', 'ja' => 'ja-JP', 'zh' => 'zh-CN', 'es' => 'es-ES', _ => 'en-US',
      };
}
