import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:physsnap/core/models/app_settings.dart';
import 'package:physsnap/core/services/api_service.dart';
import 'package:physsnap/modules/simulation/presets/preset_scenes.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppSettings.reset();
  });

  test('analyzeProblem attaches model overrides when api key present',
      () async {
    AppSettings.modelApiKey = 'sk-1';
    AppSettings.modelApiBaseUrl = 'http://ov:1/v1';
    AppSettings.modelName = 'm-ov';

    http.MultipartRequest? captured;
    final service = PhysSnapApiService(
      baseUrl: 'http://10.0.2.2:8000',
      client: MockClient.streaming((request, _) async {
        captured = request as http.MultipartRequest;
        final scene = buildDefaultPresetScenes().first;
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode(scene.toJson()))),
          200,
        );
      }),
    );

    final scene = await service.analyzeProblem(hintText: '斜面');
    expect(scene.sceneId, buildDefaultPresetScenes().first.sceneId);
    expect(captured, isNotNull);
    expect(captured!.fields['model_base_url'], 'http://ov:1/v1');
    expect(captured!.fields['model_api_key'], 'sk-1');
    expect(captured!.fields['model_name'], 'm-ov');
  });

  test('analyzeProblem omits model overrides when api key empty', () async {
    http.MultipartRequest? captured;
    final service = PhysSnapApiService(
      baseUrl: 'http://10.0.2.2:8000',
      client: MockClient.streaming((request, _) async {
        captured = request as http.MultipartRequest;
        final scene = buildDefaultPresetScenes().first;
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode(scene.toJson()))),
          200,
        );
      }),
    );

    await service.analyzeProblem(hintText: '斜面');
    expect(captured, isNotNull);
    expect(captured!.fields.containsKey('model_api_key'), isFalse);
    expect(captured!.fields.containsKey('model_base_url'), isFalse);
    expect(captured!.fields.containsKey('model_name'), isFalse);
  });

  test('explainParameterChange attaches model overrides', () async {
    AppSettings.modelApiKey = 'sk-2';
    AppSettings.modelApiBaseUrl = 'http://ov:2/v1';
    AppSettings.modelName = 'm2';

    Map<String, dynamic>? capturedBody;
    final service = PhysSnapApiService(
      baseUrl: 'http://10.0.2.2:8000',
      client: MockClient((request) async {
        capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'explanation': 'ok',
            'next_suggestion': 'ok',
          }),
          200,
        );
      }),
    );

    final scene = buildDefaultPresetScenes().first;
    final reply = await service.explainParameterChange(
      scene: scene,
      changedParam: '测试',
      telemetry: const {},
    );
    expect(reply.explanation, 'ok');
    expect(capturedBody!['model_base_url'], 'http://ov:2/v1');
    expect(capturedBody!['model_api_key'], 'sk-2');
    expect(capturedBody!['model_name'], 'm2');
  });

  test('fetchPresets falls back to local presets on server error', () async {
    final service = PhysSnapApiService(
      baseUrl: 'http://10.0.2.2:8000',
      client: MockClient((request) async => http.Response('boom', 500)),
    );

    final scenes = await service.fetchPresets();
    expect(scenes.length, 9);
  });
}
