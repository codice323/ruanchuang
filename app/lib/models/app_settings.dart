import 'package:shared_preferences/shared_preferences.dart';

import '../services/api_service.dart';

/// Global app settings: in-memory values persisted to SharedPreferences.
/// Loaded once at startup in main(); every save writes through to storage.
class AppSettings {
  AppSettings._();

  static const _kBackendUrl = 'physsnap.backend_url';
  static const _kModelBaseUrl = 'physsnap.model_base_url';
  static const _kModelApiKey = 'physsnap.model_api_key';
  static const _kModelName = 'physsnap.model_name';

  static const defaultModelApiBaseUrl =
      'https://dashscope.aliyuncs.com/compatible-mode/v1';
  static const defaultModelName = 'qwen3-vl-plus';

  static String backendUrl = PhysSnapApiService.defaultBaseUrl();
  static String modelApiBaseUrl = defaultModelApiBaseUrl;
  static String modelApiKey = '';
  static String modelName = defaultModelName;

  /// Restore every field from SharedPreferences (missing keys keep defaults).
  /// Storage failures keep defaults instead of blocking app launch.
  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      backendUrl =
          prefs.getString(_kBackendUrl) ?? PhysSnapApiService.defaultBaseUrl();
      modelApiBaseUrl = prefs.getString(_kModelBaseUrl) ?? defaultModelApiBaseUrl;
      modelApiKey = prefs.getString(_kModelApiKey) ?? '';
      modelName = prefs.getString(_kModelName) ?? defaultModelName;
    } catch (_) {
      // e.g. platform channel unavailable: fall back to in-memory defaults.
    }
  }

  /// Write every field through to SharedPreferences.
  static Future<void> persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kBackendUrl, backendUrl);
    await prefs.setString(_kModelBaseUrl, modelApiBaseUrl);
    await prefs.setString(_kModelApiKey, modelApiKey);
    await prefs.setString(_kModelName, modelName);
  }

  /// Restore every field to its default value in memory (test isolation).
  static void reset() {
    backendUrl = PhysSnapApiService.defaultBaseUrl();
    modelApiBaseUrl = defaultModelApiBaseUrl;
    modelApiKey = '';
    modelName = defaultModelName;
  }
}
