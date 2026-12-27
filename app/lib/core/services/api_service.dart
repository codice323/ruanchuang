import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../../modules/simulation/presets/preset_scenes.dart';
import '../models/app_settings.dart';
import '../models/physics_scene.dart';

class PhysSnapApiService {
  /// Auto-selects `http://10.0.2.2:8000` on Android Emulator and
  /// `http://127.0.0.1:8000` on macOS / Web / iOS Simulator.
  /// On a real Android phone over Wi-Fi, change in Settings to `http://<Mac-LAN-IP>:8000`.
  String baseUrl;
  final http.Client _client;

  static String defaultBaseUrl() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:8000';
    }
    return 'http://127.0.0.1:8000';
  }

  PhysSnapApiService({String? baseUrl, http.Client? client})
      : baseUrl = baseUrl ?? defaultBaseUrl(),
        _client = client ?? http.Client();

  /// Per-request model overrides from global settings; empty when no API key
  /// is configured (the backend then falls back to its own env config).
  Map<String, String> _modelOverrideFields() {
    if (AppSettings.modelApiKey.trim().isEmpty) return const {};
    final fields = <String, String>{'model_api_key': AppSettings.modelApiKey.trim()};
    final base = AppSettings.modelApiBaseUrl.trim();
    final name = AppSettings.modelName.trim();
    if (base.isNotEmpty) fields['model_base_url'] = base;
    if (name.isNotEmpty) fields['model_name'] = name;
    return fields;
  }

  Uri _uri(String path) {
    final cleaned = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    return Uri.parse('$cleaned$path');
  }

  Future<bool> checkHealth() async {
    try {
      final resp = await _client
          .get(_uri('/health'))
          .timeout(const Duration(seconds: 3));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<List<PhysicsSceneDSL>> fetchPresets() async {
    try {
      final resp = await _client
          .get(_uri('/api/v1/presets'))
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(resp.bodyBytes)) as List<dynamic>;
        final scenes = decoded
            .whereType<Map<String, dynamic>>()
            .map(PhysicsSceneDSL.fromJson)
            .toList();
        if (scenes.isNotEmpty) return scenes;
      }
    } catch (_) {
      // Fall back to local offline presets below.
    }
    return buildDefaultPresetScenes();
  }

  Future<PhysicsSceneDSL> analyzeProblem({
    Uint8List? imageBytes,
    String? fileName,
    String hintText = '',
    String fallbackCategory = 'inclined_plane',
  }) async {
    try {
      final request = http.MultipartRequest('POST', _uri('/api/v1/analyze'))
        ..fields['hint_text'] = hintText
        ..fields['fallback_category'] = fallbackCategory
        ..fields.addAll(_modelOverrideFields());

      if (imageBytes != null && imageBytes.isNotEmpty) {
        final name = fileName ?? 'problem.jpg';
        request.files.add(
          http.MultipartFile.fromBytes(
            'image',
            imageBytes,
            filename: name,
            contentType: _detectImageMediaType(name),
          ),
        );
      }

      final streamed = await _client.send(request).timeout(const Duration(seconds: 45));
      final body = await streamed.stream.bytesToString();
      if (streamed.statusCode == 200) {
        final jsonMap = jsonDecode(body) as Map<String, dynamic>;
        return PhysicsSceneDSL.fromJson(jsonMap);
      }
    } catch (_) {
      // Offline fallback below
    }

    final inferredCategory = _inferCategoryFromHint(hintText, fallbackCategory);
    final presets = buildDefaultPresetScenes();
    final matched = presets.firstWhere(
      (s) => s.category == inferredCategory,
      orElse: () => presets.first,
    );
    return matched.copyWith(
      validationNotes: [
        ...matched.validationNotes,
        '后端未连接，已启用端侧离线智能匹配模板（${kCategoryLabels[inferredCategory] ?? inferredCategory}）',
      ],
    );
  }

  Future<ExplainResponse> explainParameterChange({
    required PhysicsSceneDSL scene,
    required String changedParam,
    required Map<String, dynamic> telemetry,
  }) async {
    try {
      final body = <String, dynamic>{
        'scene': scene.toJson(),
        'changed_param': changedParam,
        'telemetry': telemetry,
      };
      body.addAll(_modelOverrideFields());
      final resp = await _client
          .post(
            _uri('/api/v1/explain'),
            headers: {'Content-Type': 'application/json; charset=utf-8'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final decoded =
            jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
        return ExplainResponse.fromJson(decoded);
      }
    } catch (_) {
      // Fallback to local physics mentor explanation
    }

    return _buildLocalExplanation(scene, changedParam, telemetry);
  }

  MediaType _detectImageMediaType(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.png')) return MediaType('image', 'png');
    if (lower.endsWith('.webp')) return MediaType('image', 'webp');
    if (lower.endsWith('.gif')) return MediaType('image', 'gif');
    return MediaType('image', 'jpeg');
  }

  String _inferCategoryFromHint(String hint, String fallback) {
    final lower = hint.toLowerCase();
    if (lower.contains('滑轮') || lower.contains('pulley')) return 'pulley';
    if (lower.contains('斜面') || lower.contains('倾角') || lower.contains('incline')) {
      return 'inclined_plane';
    }
    if (lower.contains('杠杆') || lower.contains('力矩') || lower.contains('lever')) {
      return 'lever';
    }
    if (lower.contains('碰撞') || lower.contains('动量') || lower.contains('collision')) {
      return 'collision';
    }
    if (lower.contains('单摆') || lower.contains('摆球') || lower.contains('pendulum')) {
      return 'pendulum';
    }
    if (lower.contains('电路') || lower.contains('电阻') || lower.contains('欧姆') || lower.contains('circuit')) {
      return 'circuit';
    }
    return fallback;
  }

  ExplainResponse _buildLocalExplanation(
    PhysicsSceneDSL scene,
    String changedParam,
    Map<String, dynamic> telemetry,
  ) {
    final formulas = scene.keyFormulas.isNotEmpty
        ? scene.keyFormulas.join('；')
        : 'F = m · a';

    switch (scene.category) {
      case 'inclined_plane':
        return ExplainResponse(
          explanation:
              '你刚刚调整了【$changedParam】。根据 $formulas，当倾角 θ 增大或摩擦因数 μ 减小时，下滑分力超过摩擦力导致加速度增大；注意下滑加速度 a 与物块质量 m 本身无关（m 在等式两边消去）。',
          nextSuggestion: '试试把摩擦因数 μ 调到 tan(θ) ≈ 0.58 附近，观察物块恰好静止或匀速下滑的临界状态！',
        );
      case 'pulley':
        return ExplainResponse(
          explanation:
              '你刚刚调整了【$changedParam】。根据 $formulas，定滑轮两侧物块由质量差驱动：当 m_B > m_A 时 B 下落、A 上升；质量差越大，系统加速度越大。',
          nextSuggestion: '试试把物块 A 与物块 B 的质量调到相等，验证系统是否处于受力平衡状态！',
        );
      case 'lever':
        return ExplainResponse(
          explanation:
              '你刚刚调整了【$changedParam】。根据力矩平衡公式 $formulas，哪一侧的力与力臂乘积更大，横梁就会向哪一侧偏转。',
          nextSuggestion: '左右力臂约为 1.5m 与 2.5m，试试调整砝码质量使 F1·L1 = F2·L2，让杠杆保持水平平衡！',
        );
      case 'collision':
        return ExplainResponse(
          explanation:
              '你刚刚调整了【$changedParam】。光滑水平面上碰撞过程总动量守恒（$formulas）：e=1 为完全弹性碰撞，动能几乎无损失；e=0 为完全非弹性碰撞，两球碰后共速运动。',
          nextSuggestion: '对比 e = 1.0 与 e = 0.0 两次碰撞后两球的速度矢量，观察动能损失差异！',
        );
      case 'pendulum':
        return ExplainResponse(
          explanation:
              '你刚刚调整了【$changedParam】。单摆小角度摆动周期 $formulas 只与摆长 L 和重力加速度 g 有关，而与摆球质量无关。',
          nextSuggestion: '把重力加速度 g 调到月球重力 1.6 m/s²，感受单摆周期显著变慢的现象！',
        );
      case 'circuit':
        final current = telemetry['total_current_a'];
        final power = telemetry['total_power_w'];
        final metrics = (current != null && power != null)
            ? '当前总电流 I = ${current}A，总功率 P = ${power}W。'
            : '';
        return ExplainResponse(
          explanation:
              '你刚刚调整了【$changedParam】。$metrics 根据欧姆定律 $formulas，闭合开关后串联电阻阻值增大将降低回路总电流，且各电阻按阻值比例分担电源电压。',
          nextSuggestion: '点击画布上的开关断开/闭合电路，或把某个电阻调小观察电流粒子流速加快！',
        );
      default:
        return ExplainResponse(
          explanation: '已更新【$changedParam】。结合公式 $formulas 观察画布中的实时受力箭头与速度曲线变化。',
          nextSuggestion: '尝试继续拖动滑块或直接用手指拖拽画布中的物体进行互动实验！',
        );
    }
  }
}
