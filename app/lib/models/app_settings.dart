import '../services/api_service.dart';

/// In-memory global settings for the prototype iteration.
/// Persistence (shared_preferences) and wiring into live API calls
/// are explicitly out of scope for this preview build.
class AppSettings {
  AppSettings._();

  static String backendUrl = PhysSnapApiService.defaultBaseUrl();
  static String modelApiBaseUrl =
      'https://dashscope.aliyuncs.com/compatible-mode/v1';
  static String modelApiKey = '';
  static String modelName = 'qwen3-vl-plus';

  /// Restore every field to its default value (test isolation).
  static void reset() {
    backendUrl = PhysSnapApiService.defaultBaseUrl();
    modelApiBaseUrl = 'https://dashscope.aliyuncs.com/compatible-mode/v1';
    modelApiKey = '';
    modelName = 'qwen3-vl-plus';
  }
}
