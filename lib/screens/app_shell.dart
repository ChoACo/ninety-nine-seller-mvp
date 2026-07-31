import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../models/product_analysis_workspace.dart';
import '../services/product_recognition_learning_service.dart';
import 'excel_export_screen.dart';
import 'main_screen.dart';
import 'product_analysis_screen.dart';
import 'settings_screen.dart';

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.darkModeEnabled,
    required this.onDarkModeChanged,
  });

  final bool darkModeEnabled;
  final ValueChanged<bool> onDarkModeChanged;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _selectedIndex = 0;
  late final ProductAnalysisWorkspace _productWorkspace;
  late final LocalProductRecognitionLearningService _productLearning;
  late final List<Widget> _pages;

  @override
  void initState() {
    super.initState();
    _productWorkspace = ProductAnalysisWorkspace();
    _productLearning = LocalProductRecognitionLearningService();
    _pages = <Widget>[
      MainScreen(
        productWorkspace: _productWorkspace,
        onOpenProductAnalysis: () => _select(1),
      ),
      ProductAnalysisScreen(
        workspace: _productWorkspace,
        onOpenExport: () => _select(2),
        learningRepository: _productLearning,
      ),
      ExcelExportScreen(
        workspace: _productWorkspace,
        onOpenProductAnalysis: () => _select(1),
        learningRepository: _productLearning,
      ),
      const SettingsScreen(),
    ];
  }

  @override
  void dispose() {
    _productWorkspace.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: Row(
        children: [
          SizedBox(
            width: 240,
            child: Material(
              color: colors.surface,
              child: SafeArea(
                child: Column(
                  children: [
                    _buildBrandHeader(context),
                    const Divider(height: 1),
                    const SizedBox(height: 12),
                    _NavigationItem(
                      key: const Key('main-navigation-tab'),
                      selected: _selectedIndex == 0,
                      icon: Icons.home_outlined,
                      selectedIcon: Icons.home,
                      label: '메인',
                      onTap: () => _select(0),
                    ),
                    _NavigationItem(
                      key: const Key('product-analysis-navigation-tab'),
                      selected: _selectedIndex == 1,
                      icon: Icons.fact_check_outlined,
                      selectedIcon: Icons.fact_check,
                      label: '상품 분석',
                      onTap: () => _select(1),
                    ),
                    _NavigationItem(
                      key: const Key('excel-export-navigation-tab'),
                      selected: _selectedIndex == 2,
                      icon: Icons.table_view_outlined,
                      selectedIcon: Icons.table_view,
                      label: '엑셀 내보내기',
                      onTap: () => _select(2),
                    ),
                    _NavigationItem(
                      key: const Key('settings-navigation-tab'),
                      selected: _selectedIndex == 3,
                      icon: Icons.settings_outlined,
                      selectedIcon: Icons.settings,
                      label: '설정',
                      onTap: () => _select(3),
                    ),
                    const Spacer(),
                    const Divider(height: 1),
                    SwitchListTile(
                      key: const Key('dark-mode-toggle'),
                      value: widget.darkModeEnabled,
                      onChanged: widget.onDarkModeChanged,
                      secondary: Icon(
                        widget.darkModeEnabled
                            ? Icons.dark_mode
                            : Icons.light_mode,
                      ),
                      title: const Text('다크 모드'),
                      subtitle: Text(widget.darkModeEnabled ? '활성화됨' : '비활성화됨'),
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
          ),
          VerticalDivider(width: 1, thickness: 1, color: colors.outline),
          Expanded(
            child: IndexedStack(index: _selectedIndex, children: _pages),
          ),
        ],
      ),
    );
  }

  Widget _buildBrandHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 16, 18),
      child: Row(
        children: [
          Image.asset(
            'assets/branding/app-icon.png',
            width: 36,
            height: 36,
            errorBuilder: (_, _, _) =>
                const Icon(Icons.inventory_2_outlined, size: 32),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              AppConfig.appName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  void _select(int index) {
    if (_selectedIndex == index) return;
    setState(() => _selectedIndex = index);
  }
}

class _NavigationItem extends StatelessWidget {
  const _NavigationItem({
    super.key,
    required this.selected,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: Material(
        color: selected ? colors.surfaceContainerHighest : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Icon(selected ? selectedIcon : icon),
                const SizedBox(width: 12),
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
