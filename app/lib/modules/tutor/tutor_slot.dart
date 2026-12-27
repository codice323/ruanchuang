import 'package:material_ui/material_ui.dart';

import '../../core/models/physics_scene.dart';

/// Extension slot mounted inside `LabScreen` for the Tutor plugin (Owner: Member 4).
///
/// Member 4 can implement Reverse Physics Knowledge Tree, Guided Walkthrough Acts,
/// or Predict-Test-Explain challenges entirely inside `app/lib/modules/tutor/`
/// without modifying `lab_ui/lab_screen.dart`.
class TutorSlot extends StatelessWidget {
  final PhysicsSceneDSL scene;
  final ValueChanged<PhysicsSceneDSL> onApplyScene;

  const TutorSlot({
    super.key,
    required this.scene,
    required this.onApplyScene,
  });

  @override
  Widget build(BuildContext context) {
    // Placeholder until Member 4 plugs in the Knowledge Tree / Guided Acts UI.
    return const SizedBox.shrink();
  }
}
