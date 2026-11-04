import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassQuality, GlassTab, GlassTabBar;

class AppBottomNavigation extends StatelessWidget {
  const AppBottomNavigation({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  // Scaffold.extendBody includes the measured navigation height in this padding.
  static double contentBottomPadding(BuildContext context) =>
      MediaQuery.paddingOf(context).bottom + 16;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    minimum: const EdgeInsets.only(bottom: 8),
    maintainBottomViewPadding: true,
    child: Padding(
      padding: const EdgeInsets.only(top: 8),
      child: GlassTabBar.bottom(
        tabs: [
          GlassTab(icon: const Icon(Icons.dashboard_outlined), label: '工作台'),
          GlassTab(icon: const Icon(Icons.people_outline), label: '客户'),
          GlassTab(icon: const Icon(Icons.view_column_outlined), label: '商机'),
          GlassTab(icon: const Icon(Icons.insights_outlined), label: '统计'),
          GlassTab(icon: const Icon(Icons.settings_outlined), label: '设置'),
        ],
        selectedIndex: selectedIndex,
        onTabSelected: onSelected,
        quality: GlassQuality.premium,
        backgroundQuality: GlassQuality.standard,
        barHeight: 64,
        horizontalPadding: 8,
        verticalPadding: 0,
        indicatorBorderRadius: 999,
        indicatorExpansion: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        magnification: 1.02,
        enableBlend: true,
        adaptiveBrightness: true,
      ),
    ),
  );
}
