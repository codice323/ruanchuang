import '../../../core/models/physics_scene.dart';

/// 典型串并联（混联）直流电路：
/// 12V 电源 -> 开关 S1 -> 干路电阻 R1(60Ω) -> 并联支路 R2(120Ω) // R3(240Ω)
/// R_并 = 80Ω，R_总 = 140Ω，干路电流 I ≈ 85.7mA，I2 ≈ 57.1mA，I3 ≈ 28.6mA。
const PhysicsSceneDSL kParallelCircuitScene = PhysicsSceneDSL(
  sceneId: 'preset_parallel_circuit_01',
  title: '串并联混联电路与基尔霍夫分流实验',
  category: 'parallel_circuit',
  engine: 'circuit_js',
  problemSummary: '12V 电源经开关与 60Ω 干路电阻 R1 后接入 120Ω(R2) 与 240Ω(R3) 并联支路，验证干路电流 I = I₂ + I₃ 与并联等压。',
  circuitNetlist:
      '\$ 1 0.000005 10.20027730826997 50 5 43 5e-11\n'
      'v 120 320 120 140 0 0 40 12 0 0 0.5\n'
      's 120 140 240 140 0 0 false\n'
      'r 240 140 360 140 0 60\n'
      'r 360 140 360 320 0 120\n'
      'w 360 140 480 140 0\n'
      'r 480 140 480 320 0 240\n'
      'w 480 320 360 320 0\n'
      'w 360 320 120 320 0',
  keyFormulas: [
    '1 / R_并 = 1 / R₂ + 1 / R₃',
    'I_总 = I₂ + I₃   (基尔霍夫电流定律)',
    'U_总 = U₁ + U_并   (U₂ = U₃)',
  ],
);
