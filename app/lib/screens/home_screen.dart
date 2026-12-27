import 'package:material_ui/material_ui.dart';

import '../theme/manim_theme.dart';
import 'lab_screen.dart';

/// Launch screen: two feature entries + global settings.
/// Prototype iteration — snap flow is a placeholder, settings are in-memory.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  void _openSnapTeaser() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: ManimColors.bg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '拍题 · 功能规划中',
                style: TextStyle(
                  fontFamily: 'serif',
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                  color: ManimColors.ink,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                '拍照识别题目并生成交互仿真的完整流程将在正式版本中提供。\n原型阶段建议先体验「仿真场景」。',
                style: TextStyle(
                  fontSize: 12.5,
                  color: ManimColors.muted,
                  height: 1.65,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openLab() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const LabScreen()),
    );
  }

  /// One-shot staggered entrance: fade + gentle rise, no looping motion.
  Widget _entrance(int index, Widget child) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 350 + index * 80),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - t)),
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ManimColors.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
          children: [
            _entrance(0, _buildBrandRow()),
            const SizedBox(height: 34),
            _entrance(1, _buildHero()),
            const SizedBox(height: 26),
            _entrance(
              2,
              _buildEntryCard(
                number: '01',
                title: '拍题',
                description: '拍照识别题目，自动生成解答',
                icon: Icons.camera_alt_outlined,
                accent: ManimColors.gold,
                onTap: _openSnapTeaser,
              ),
            ),
            const SizedBox(height: 10),
            _entrance(
              3,
              _buildEntryCard(
                number: '02',
                title: '仿真场景',
                description: '六大物理实验，实时交互仿真',
                icon: Icons.science_outlined,
                accent: ManimColors.teal,
                onTap: _openLab,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBrandRow() {
    return Row(
      children: [
        const Text(
          'P',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: ManimColors.ink,
            letterSpacing: -0.8,
          ),
        ),
        const Icon(Icons.north_east, size: 14, color: ManimColors.gold),
        const Text(
          'S',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: ManimColors.ink,
            letterSpacing: -0.8,
          ),
        ),
        const SizedBox(width: 8),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'PhysSnap 拍物成真',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: ManimColors.ink,
                ),
              ),
              Text(
                'PHYSICS STUDIO',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 8.5,
                  color: ManimColors.muted,
                  letterSpacing: 1.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHero() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'AI PHYSICS LAB · 拍题即仿真',
          style: TextStyle(
            fontSize: 9.5,
            letterSpacing: 2.0,
            fontWeight: FontWeight.w600,
            color: ManimColors.teal,
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          '拍物成真',
          style: TextStyle(
            fontFamily: 'serif',
            fontSize: 34,
            fontWeight: FontWeight.w500,
            color: ManimColors.ink,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          '拍下一道物理题，把它变成可以动手玩的实时实验。',
          style: TextStyle(
            fontSize: 12.5,
            color: ManimColors.muted,
            height: 1.55,
          ),
        ),
      ],
    );
  }

  Widget _buildEntryCard({
    required String number,
    required String title,
    required String description,
    required IconData icon,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(ManimTheme.radius),
      splashColor: accent.withValues(alpha: 0.10),
      highlightColor: accent.withValues(alpha: 0.06),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: ManimColors.activeSurface,
          border: Border.all(color: accent.withValues(alpha: 0.55)),
          borderRadius: BorderRadius.circular(ManimTheme.radius),
        ),
        child: Row(
          children: [
            Icon(icon, size: 21, color: accent),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        number,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: accent,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: ManimColors.ink,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    description,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: ManimColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.north_east, size: 14, color: accent.withValues(alpha: 0.8)),
          ],
        ),
      ),
    );
  }
}
