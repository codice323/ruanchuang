import '../../../core/models/physics_scene.dart';

const PhysicsSceneDSL kSeriesCircuitScene = PhysicsSceneDSL(
  sceneId: 'preset_circuit_01',
  title: '串联电阻与欧姆定律电路实验',
  category: 'circuit',
  engine: 'circuit_js',
  problemSummary: '12V 直流电源连接开关、100Ω 串联电阻与 200Ω 负载电阻，点击开关观察电流表 A 与各电阻分压变化。',
  circuitNetlist:
      '\$ 1 0.000005 10.20027730826997 50 5 43 5e-11\n'
      'v 160 320 160 160 0 0 40 12 0 0 0.5\n'
      's 160 160 288 160 0 0 false\n'
      'r 288 160 416 160 0 100\n'
      'r 416 160 416 320 0 200\n'
      'w 416 320 160 320 0',
  keyFormulas: [
    'I = U / R_总',
    'U_i = I · R_i',
    'P = U · I = I² · R',
  ],
);
