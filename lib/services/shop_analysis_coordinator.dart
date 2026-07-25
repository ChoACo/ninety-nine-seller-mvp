import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import '../config/shop_mode.dart';
import '../models/product_draft.dart';
import '../models/product_repository.dart';
import '../models/workflow_models.dart';
import 'bunjang_listing_text.dart';
import 'gateway_product_analysis_service.dart';

/// 저장된 판매처 모드에 따라 완전히 분리된 분석 서비스를 선택하는 진입점입니다.
class ShopAnalysisCoordinator extends ChangeNotifier {
  ShopAnalysisCoordinator({
    GatewayProductAnalysisService? gatewayService,
    ShopModeStorage? storage,
  }) : _gatewayService = gatewayService ?? GatewayProductAnalysisService(),
       _storage = storage ?? const ShopModeStorage();

  final GatewayProductAnalysisService _gatewayService;
  final ShopModeStorage _storage;

  ShopMode _currentMode = ShopMode.myShop;
  bool _initialized = false;

  ShopMode get currentMode => _currentMode;
  ShopMode get mode => _currentMode;
  bool get isInitialized => _initialized;

  Future<void> initialize() async {
    await loadMode();
  }

  Future<ShopMode> loadMode() async {
    final savedMode = await _storage.load();
    final changed = !_initialized || savedMode != _currentMode;
    _currentMode = savedMode;
    _initialized = true;
    if (changed) notifyListeners();
    return savedMode;
  }

  Future<void> setMode(ShopMode mode) async {
    if (_currentMode == mode && _initialized) return;
    await _storage.save(mode);
    _currentMode = mode;
    _initialized = true;
    notifyListeners();
  }

  Future<void> changeMode(ShopMode mode) => setMode(mode);

  String buildBunjangBodyText({
    required String name,
    required String size,
    required String color,
    required int price,
    required String caution,
  }) {
    return generateBunjangBodyText(
      name: name,
      size: size,
      color: color,
      price: price,
      caution: caution,
    );
  }

  Future<List<ProductDraft>> analyze(
    List<XFile> images,
    int productCount, {
    ProductRepository? repository,
    SaleProfile saleProfile = SaleProfile.general,
    String? targetProductId,
    bool forceReanalysis = false,
  }) async {
    if (!_initialized) await loadMode();
    final selectedMode = _currentMode;

    final drafts = await _gatewayService.analyze(
      images,
      productCount,
      shopMode: selectedMode,
      repository: repository,
      saleProfile: saleProfile,
      targetProductId: targetProductId,
      forceReanalysis: forceReanalysis,
    );
    for (final draft in drafts) {
      draft.shopMode = selectedMode;
      draft.manualApproved = false;
      if (selectedMode == ShopMode.damiShop) {
        draft.description = draft.description.replaceFirst(
          '#Ninety_nine',
          '#다미네_옷가게',
        );
      }
    }
    return drafts;
  }

  Future<String> testConnection() async {
    if (!_initialized) await loadMode();
    return _gatewayService.testConnection();
  }
}
