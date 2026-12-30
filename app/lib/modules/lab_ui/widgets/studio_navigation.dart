import 'package:material_ui/material_ui.dart';

import '../../../core/theme/manim_theme.dart';

class StudioAppBar extends AppBar {
  StudioAppBar({super.key, String subtitle = 'PHYSICS STUDIO', super.actions})
    : super(
        backgroundColor: ManimColors.bg,
        foregroundColor: ManimColors.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 14,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: ManimColors.line),
        ),
        title: _StudioBrand(subtitle: subtitle),
      );
}

class _StudioBrand extends StatelessWidget {
  final String subtitle;

  const _StudioBrand({required this.subtitle});

  @override
  Widget build(BuildContext context) {
    const markStyle = TextStyle(
      fontSize: 17,
      fontWeight: FontWeight.w700,
      color: ManimColors.ink,
      letterSpacing: -0.8,
    );

    return Row(
      children: [
        const Text('P', style: markStyle),
        const Icon(Icons.north_east, size: 14, color: ManimColors.gold),
        const Text('S', style: markStyle),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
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
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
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
}

class StudioCategoryTab {
  final String label;
  final int? number;
  final bool selected;
  final VoidCallback onTap;

  const StudioCategoryTab({
    required this.label,
    this.number,
    required this.selected,
    required this.onTap,
  });
}

class StudioCategoryRail extends StatelessWidget {
  final List<StudioCategoryTab> tabs;

  const StudioCategoryRail({super.key, required this.tabs});

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 46,
    child: ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      scrollDirection: Axis.horizontal,
      itemCount: tabs.length,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (_, index) => _CategoryButton(tab: tabs[index]),
    ),
  );
}

class _CategoryButton extends StatelessWidget {
  final StudioCategoryTab tab;

  const _CategoryButton({required this.tab});

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(ManimTheme.radius));
    return Semantics(
      selected: tab.selected,
      button: true,
      child: Material(
        type: MaterialType.transparency,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            color: tab.selected
                ? ManimColors.activeSurface
                : Colors.transparent,
            border: Border.all(
              color: tab.selected ? ManimColors.activeBorder : ManimColors.line,
            ),
            borderRadius: radius,
          ),
          child: InkWell(
            onTap: tab.onTap,
            borderRadius: radius,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (tab.number case final number?) ...[
                    Text(
                      number.toString().padLeft(2, '0'),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: tab.selected
                            ? ManimColors.teal
                            : ManimColors.muted.withValues(alpha: 0.7),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    tab.label,
                    style: TextStyle(
                      fontSize: 12,
                      color: tab.selected ? ManimColors.ink : ManimColors.muted,
                      fontWeight: tab.selected
                          ? FontWeight.w600
                          : FontWeight.normal,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
