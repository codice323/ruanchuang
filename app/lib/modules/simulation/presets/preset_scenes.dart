import '../../../core/models/physics_scene.dart';
import 'collision_scene.dart';
import 'inclined_plane_scene.dart';
import 'lever_scene.dart';
import 'parallel_circuit_scene.dart';
import 'pendulum_scene.dart';
import 'projectile_scene.dart';
import 'pulley_scene.dart';
import 'series_circuit_scene.dart';
import 'spring_scene.dart';

const Map<String, String> kCategoryLabels = {
  'inclined_plane': '斜面受力',
  'pulley': '滑轮组',
  'lever': '杠杆原理',
  'collision': '碰撞运动',
  'pendulum': '单摆运动',
  'projectile': '平抛斜抛',
  'spring': '弹簧振子',
  'circuit': '电路连接',
  'parallel_circuit': '混联电路',
  'composite': '组合仿真',
};

/// Built-in 9 classic physics & circuit labs (one file per scenario for easy team scaling).
List<PhysicsSceneDSL> buildDefaultPresetScenes() {
  return const [
    kInclinedPlaneScene,
    kPulleyScene,
    kLeverScene,
    kCollisionScene,
    kPendulumScene,
    kProjectileScene,
    kSpringScene,
    kSeriesCircuitScene,
    kParallelCircuitScene,
  ];
}

/// Merges backend-fetched presets with any local-only scenarios (such as newly added
/// projectile / spring / parallel_circuit labs) so all 9 experiments remain available
/// even before backend presets catch up.
List<PhysicsSceneDSL> mergeWithLocalPresets(List<PhysicsSceneDSL> remoteScenes) {
  final defaults = buildDefaultPresetScenes();
  if (remoteScenes.isEmpty) return defaults;
  final byCategory = <String, PhysicsSceneDSL>{
    for (final s in remoteScenes) s.category: s,
  };
  final merged = <PhysicsSceneDSL>[];
  for (final local in defaults) {
    merged.add(byCategory.remove(local.category) ?? local);
  }
  merged.addAll(byCategory.values);
  return merged;
}
