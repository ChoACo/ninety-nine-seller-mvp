import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../models/product_analysis_workspace.dart';
import '../models/seller_work_mode.dart';
import '../services/product_pricing_policy.dart';
import '../services/image_processing/image_worker_pool.dart';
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
    required this.workMode,
    required this.onWorkModeChanged,
    required this.imageWorkerPool,
  });

  final bool darkModeEnabled;
  final ValueChanged<bool> onDarkModeChanged;
  final SellerWorkMode workMode;
  final ValueChanged<SellerWorkMode> onWorkModeChanged;
  final ImageWorkerPool imageWorkerPool;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _bandSelectedIndex = 0;
  int _bunjangSelectedIndex = 0;
  late final ProductAnalysisWorkspace _bandProductWorkspace;
  late final ProductAnalysisWorkspace _bunjangProductWorkspace;
  late final LocalProductRecognitionLearningService _productLearning;
  late final List<Widget> _pages;

  @override
  void initState() {
    super.initState();
    _bandProductWorkspace = ProductAnalysisWorkspace(
      pricingPolicy: const BandProductPricingPolicy(),
      workMode: SellerWorkMode.band,
    );
    _bunjangProductWorkspace = ProductAnalysisWorkspace(
      pricingPolicy: const BunjangProductPricingPolicy(),
      workMode: SellerWorkMode.bunjang,
    );
    _productLearning = LocalProductRecognitionLearningService();
    _pages = <Widget>[
      MainScreen(
        key: const PageStorageKey<String>('band-photo-classification'),
        screenTitle: '밴드 사진 분류',
        productWorkspace: _bandProductWorkspace,
        onOpenProductAnalysis: () => _select(1),
        imageWorkerPool: widget.imageWorkerPool,
      ),
      ProductAnalysisScreen(
        workspace: _bandProductWorkspace,
        onOpenExport: () => _select(2),
        learningRepository: _productLearning,
        screenTitle: '밴드 상품 분석',
        exportActionLabel: '밴드 엑셀 내보내기',
        imageWorkerPool: widget.imageWorkerPool,
      ),
      ExcelExportScreen(
        workspace: _bandProductWorkspace,
        onOpenProductAnalysis: () => _select(1),
        learningRepository: _productLearning,
        screenTitle: '밴드 엑셀 내보내기',
      ),
      MainScreen(
        key: const PageStorageKey<String>('bunjang-photo-classification'),
        screenTitle: '번장 사진 분류',
        productWorkspace: _bunjangProductWorkspace,
        onOpenProductAnalysis: () => _select(1),
        imageWorkerPool: widget.imageWorkerPool,
      ),
      ProductAnalysisScreen(
        workspace: _bunjangProductWorkspace,
        onOpenExport: () => _select(2),
        learningRepository: _productLearning,
        screenTitle: '번장 상품 분석',
        exportActionLabel: '번장 엑셀 내보내기',
        imageWorkerPool: widget.imageWorkerPool,
      ),
      ExcelExportScreen(
        workspace: _bunjangProductWorkspace,
        onOpenProductAnalysis: () => _select(1),
        learningRepository: _productLearning,
        screenTitle: '번장 엑셀 내보내기',
      ),
      const SettingsScreen(),
    ];
  }

  @override
  void dispose() {
    _bandProductWorkspace.dispose();
    _bunjangProductWorkspace.dispose();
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
                    _buildWorkModeSelector(context),
                    const Divider(height: 1),
                    const SizedBox(height: 12),
                    _NavigationItem(
                      key: const Key('main-navigation-tab'),
                      selected: _selectedIndex == 0,
                      icon: Icons.photo_library_outlined,
                      selectedIcon: Icons.photo_library,
                      label: '사진 분류',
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
            child: IndexedStack(index: _pageIndex, children: _pages),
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

  Widget _buildWorkModeSelector(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '작업 모드',
              style: textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 8),
          SegmentedButton<SellerWorkMode>(
            key: const Key('work-mode-selector'),
            segments: const [
              ButtonSegment<SellerWorkMode>(
                value: SellerWorkMode.band,
                icon: Icon(Icons.groups_outlined),
                label: Text('밴드'),
              ),
              ButtonSegment<SellerWorkMode>(
                value: SellerWorkMode.bunjang,
                icon: Icon(Icons.storefront_outlined),
                label: Text('번장'),
              ),
            ],
            selected: <SellerWorkMode>{widget.workMode},
            showSelectedIcon: false,
            onSelectionChanged: (selection) {
              widget.onWorkModeChanged(selection.single);
            },
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              widget.workMode.description,
              key: const Key('work-mode-description'),
              style: textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }

  int get _selectedIndex => widget.workMode == SellerWorkMode.band
      ? _bandSelectedIndex
      : _bunjangSelectedIndex;

  int get _pageIndex {
    if (_selectedIndex == 3) return 6;
    return widget.workMode == SellerWorkMode.band
        ? _bandSelectedIndex
        : _bunjangSelectedIndex + 3;
  }

  void _select(int index) {
    if (_selectedIndex == index) return;
    setState(() {
      if (widget.workMode == SellerWorkMode.band) {
        _bandSelectedIndex = index;
      } else {
        _bunjangSelectedIndex = index;
      }
    });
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
