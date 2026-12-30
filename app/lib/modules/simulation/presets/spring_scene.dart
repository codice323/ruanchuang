import '../../../core/models/physics_scene.dart';

/// 竖直弹簧振子（胡克定律 & 简谐振动）场景：
/// 由引擎在每个子步施加精确胡克弹力 F = -k·(L - L₀)，并渲染螺旋弹簧线圈与平衡位置线。
const PhysicsSceneDSL kSpringScene = PhysicsSceneDSL(
  sceneId: 'preset_spring_01',
  title: '弹簧振子胡克定律与简谐振动实验',
  category: 'spring',
  engine: 'mechanics_2d',
  problemSummary: '劲度系数 25N/m 的轻质弹簧悬挂 2kg 振子（原长 1.8m），向下拉伸释放，观察弹力与简谐周期 T = 2π√(m/k)。',
  world: WorldConfig(gravity: 9.8),
  bodies: [
    PhysicsBody(
      id: 'spring_ceiling',
      label: '固定支架',
      shape: 'box',
      bodyType: 'static',
      x: 0.0,
      y: 3.1,
      width: 2.0,
      height: 0.26,
      mass: 0.0,
      color: '#475569',
    ),
    PhysicsBody(
      id: 'oscillator',
      label: '振子 (2kg)',
      shape: 'box',
      bodyType: 'dynamic',
      x: 0.0,
      y: -0.35,
      width: 0.95,
      height: 0.75,
      mass: 2.0,
      friction: 0.0,
      restitution: 0.2,
      color: '#8B5CF6',
    ),
  ],
  joints: [
    PhysicsJoint(
      id: 'coil_spring',
      type: 'spring',
      bodyA: 'spring_ceiling',
      bodyB: 'oscillator',
      anchorA: [0.0, -0.13],
      anchorB: [0.0, 0.375],
      ratio: 25.0, // Stores stiffness k (N/m) cleanly in DSL
      length: 1.8, // Natural rest length L0 (m)
    ),
  ],
  controls: [
    ParameterControl(
      id: 'ctrl_k',
      label: '劲度系数 k',
      targetId: 'coil_spring',
      property: 'stiffness',
      minValue: 5.0,
      maxValue: 80.0,
      step: 5.0,
      currentValue: 25.0,
      unit: 'N/m',
    ),
    ParameterControl(
      id: 'ctrl_spring_m',
      label: '振子质量 m',
      targetId: 'oscillator',
      property: 'mass',
      minValue: 0.5,
      maxValue: 10.0,
      step: 0.5,
      currentValue: 2.0,
      unit: 'kg',
    ),
    ParameterControl(
      id: 'ctrl_spring_g',
      label: '重力加速度 g',
      targetId: 'world',
      property: 'gravity',
      minValue: 0.0,
      maxValue: 20.0,
      step: 0.5,
      currentValue: 9.8,
      unit: 'm/s²',
    ),
  ],
  keyFormulas: [
    'F_弹 = -k · Δx   (胡克定律)',
    'T = 2π · √(m / k)',
    'Δx_平衡 = m · g / k',
  ],
);
