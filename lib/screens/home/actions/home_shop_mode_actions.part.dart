part of '../../home_screen.dart';

mixin _HomeShopModeActions on _HomeStateBase {
  @override
  Future<void> _loadSaleProfile() async {
    try {
      final profile = await _saleProfileStorage.load();
      if (mounted) setState(() => _saleProfile = profile);
    } catch (error, stackTrace) {
      debugPrint('가격 모드 불러오기 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  Future<void> _changeSaleProfile(SaleProfile profile) async {
    if (_busy || _reanalysisBusy || profile == _saleProfile) return;
    try {
      await _saleProfileStorage.save(profile);
      if (!mounted) return;
      setState(() => _saleProfile = profile);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('가격 모드를 ${profile.label}(으)로 저장했습니다.')),
      );
    } catch (error, stackTrace) {
      debugPrint('가격 모드 저장 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('가격 모드 저장 실패: $error')));
      }
    }
  }

  @override
  Future<void> _loadShopMode() async {
    try {
      final mode = await _analysisCoordinator.loadMode();
      if (!mounted) return;
      setState(() {
        _shopMode = mode;
        _shopModeLoading = false;
      });
      await _loadSaved();
    } catch (error, stackTrace) {
      debugPrint('판매처 모드 불러오기 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) setState(() => _shopModeLoading = false);
    }
  }

  Future<void> _changeShopMode(ShopMode mode) async {
    if (_busy || _reanalysisBusy || _shopModeLoading || mode == _shopMode) {
      return;
    }
    try {
      await _analysisCoordinator.setMode(mode);
      if (!mounted) return;
      setState(() {
        _shopMode = mode;
        _selectedReviewProductId = null;
      });
      await _loadSaved();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${mode.displayName} 모드로 전환했습니다.')),
      );
    } catch (error, stackTrace) {
      debugPrint('판매처 모드 저장 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('모드 저장 실패: $error')));
      }
    }
  }
}
