/// Public contract for the Simulation module (Owner: Member 1).
///
/// Other modules (`lab_ui`, `home`, `snap`) should import from this barrel file
/// instead of reaching into internal implementation files under `simulation/`.
library;

export 'canvases/circuit_canvas.dart';
export 'canvases/mechanics_canvas.dart';
export 'engines/circuit_engine.dart';
export 'engines/mechanics_engine.dart';
export 'presets/preset_scenes.dart';
export 'primitives/atomic_primitive_catalog.dart';
export 'primitives/atomic_scene_compiler.dart';
