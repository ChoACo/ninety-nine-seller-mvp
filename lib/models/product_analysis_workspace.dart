// ignore_for_file: curly_braces_in_flow_control_structures

import 'package:flutter/foundation.dart';

import '../catalog/bunjang_clothing_category.dart';
import '../services/product_description_composer.dart';
import '../services/product_description_normalizer.dart';
import '../services/product_pricing_policy.dart';
import '../services/product_tag_generator.dart';
import 'product_auto_fill.dart';
import 'product_listing.dart';
import 'product_photo_group.dart';
import 'seller_work_mode.dart';

class ProductAnalysisWorkspace extends ChangeNotifier {
  ProductAnalysisWorkspace({
    this.pricingPolicy = const BandProductPricingPolicy(),
    this.workMode = SellerWorkMode.band,
  });

  final ProductPricingPolicy pricingPolicy;
  final SellerWorkMode workMode;
  List<ProductListing> _items = const <ProductListing>[];
  final Set<String> _deletedSourceSignatures = <String>{};
  String? _sourceFolderPath;
  String _sellerNotice = '';

  List<ProductListing> get items => _items;
  String? get sourceFolderPath => _sourceFolderPath;
  String get sellerNotice => _sellerNotice;
  String get pricingDescription => pricingPolicy.description;
  int get exportReadyCount => _items.where((item) => item.isExportReady).length;
  int get autoFillAppliedCount => _items
      .where((item) => item.autoFillStatus == ProductAutoFillStatus.applied)
      .length;
  int get autoFillReviewCount => _items
      .where(
        (item) =>
            !item.genderTieBreaker &&
            (item.autoFillStatus == ProductAutoFillStatus.reviewRequired ||
                item.autoFillStatus == ProductAutoFillStatus.failed),
      )
      .length;

  int suggestedPriceFor(
    BunjangClothingCategory? category, {
    String? productType,
  }) {
    return pricingPolicy.priceFor(category, productType: productType);
  }

  void syncGroups(
    List<ProductPhotoGroup> groups, {
    required String? sourceFolderPath,
  }) {
    if (_sourceFolderPath != sourceFolderPath) {
      _items = const <ProductListing>[];
      _deletedSourceSignatures.clear();
      _sourceFolderPath = sourceFolderPath;
    }

    final existingBySignature = <String, ProductListing>{
      for (final item in _items) item.sourceSignature: item,
    };
    final next = <ProductListing>[];
    for (final group in groups) {
      final signature = _signatureFor(group);
      if (_deletedSourceSignatures.contains(signature)) continue;
      final existing = existingBySignature[signature];
      if (existing != null) {
        next.add(
          existing.copyWith(
            id: group.groupId,
            displayOrder: group.displayOrder,
            photos: group.photos,
          ),
        );
        continue;
      }
      next.add(
        ProductListing(
          id: group.groupId,
          sourceSignature: signature,
          displayOrder: group.displayOrder,
          photos: List.unmodifiable(group.photos),
          productName: '상품 ${group.displayOrder}',
          categoryId: null,
          gender: null,
          category: null,
          item: null,
          categoryDisplayPath: null,
          size: '',
          condition: 3,
          description: '중고 의류 상품입니다. 사진으로 상태를 확인해 주세요.',
          // A price is not known until a category is confirmed by automatic
          // analysis or a user. Keep it empty in the UI instead of showing a
          // mode default on products that still need review.
          priceKrw: 0,
          tags: '',
        ),
      );
    }

    if (_sameItems(_items, next)) return;
    _items = List<ProductListing>.unmodifiable(next);
    notifyListeners();
  }

  void updateItem(ProductListing updated) {
    final index = _items.indexWhere((item) => item.id == updated.id);
    if (index < 0) return;
    final next = List<ProductListing>.of(_items)..[index] = updated;
    _items = List<ProductListing>.unmodifiable(next);
    notifyListeners();
  }

  void setSellerNotice(String value) {
    final normalized = value.trim();
    final bounded = normalized.length <= 1000
        ? normalized
        : normalized.substring(0, 1000);
    if (_sellerNotice == bounded) return;
    _sellerNotice = bounded;
    notifyListeners();
  }

  void markAutoFillRunning(String id) {
    _replaceById(
      id,
      (item) => item.copyWith(
        autoFillStatus: ProductAutoFillStatus.running,
        autoFillMessage: '사진을 확인하고 있습니다.',
        suggestedCategoryIds: const <String>[],
      ),
    );
  }

  void applyAutoFill(
    String id,
    ProductAutoFillResult result,
    List<BunjangClothingCategory> allowedCategories,
  ) {
    final allowedById = <String, BunjangClothingCategory>{
      for (final category in allowedCategories) category.categoryId: category,
    };
    _replaceById(id, (item) {
      final suggestions = <String>[
        for (final categoryId in result.suggestedCategoryIds)
          if (allowedById.containsKey(categoryId)) categoryId,
      ];
      final selected = result.categoryId == null
          ? null
          : allowedById[result.categoryId];
      final categoryIsManual = item.manuallyEditedFields.contains(
        ProductListingField.category,
      );
      final categoryConfidence = result.confidenceFor('category');
      final categoryMatchesGender =
          selected != null && _categoryMatchesGender(selected, result);
      final canApplyCategory =
          selected != null &&
          (result.strictCategoryAssignment ||
              categoryConfidence >=
                  ProductAutoFillResult.autoApplyFieldConfidence);
      final effectiveCategory = categoryIsManual
          ? allowedById[item.categoryId]
          : canApplyCategory
          ? selected
          : null;

      final detectedProductType =
          effectiveCategory != null &&
              result.confidenceFor('productType') >=
                  ProductAutoFillResult.autoApplyFieldConfidence
          ? ProductDescriptionNormalizer.productType(
              result.productType,
              effectiveCategory,
            )
          : null;

      var updated = detectedProductType == null
          ? item
          : item.copyWith(detectedProductType: detectedProductType);
      if (!categoryIsManual && canApplyCategory) {
        final price =
            item.manuallyEditedFields.contains(ProductListingField.price)
            ? item.priceKrw
            : pricingPolicy.priceFor(
                selected,
                productType: detectedProductType,
              );
        updated = updated.withCategory(selected, priceKrw: price);
      }
      final size = _validSize(result.reliableNormalizedSize);
      final sizeIsManual = item.manuallyEditedFields.contains(
        ProductListingField.size,
      );
      if (!sizeIsManual) {
        updated = updated.copyWith(size: size ?? '');
      }
      final brandResolution = ProductDescriptionNormalizer.resolveBrand(
        brand: result.brand,
        rawBrand: result.rawBrand,
        modelConfidence: result.fieldConfidences['brand'],
      );
      if (!item.manuallyEditedFields.contains(ProductListingField.tags) &&
          (result.hasMediumConfidence || result.genderTieBreaker)) {
        updated = updated.copyWith(
          tags: effectiveCategory == null
              ? ProductTagGenerator.generateFromFacts(
                  result,
                  acceptedBrand: brandResolution.needsReview
                      ? null
                      : brandResolution.displayName,
                  acceptedSize: _validSize(updated.size),
                )
              : ProductTagGenerator.generate(
                  result,
                  effectiveCategory,
                  acceptedBrand: brandResolution.needsReview
                      ? null
                      : brandResolution.displayName,
                  acceptedSize: _validSize(updated.size),
                ),
        );
      }
      final condition = _conditionValue(result);
      if (!item.manuallyEditedFields.contains(ProductListingField.condition) &&
          result.confidenceFor('condition') >=
              ProductAutoFillResult.autoApplyFieldConfidence &&
          condition != null) {
        updated = updated.copyWith(condition: condition);
      }
      if (result.hasMediumConfidence || result.genderTieBreaker) {
        final draft = effectiveCategory == null
            ? null
            : ProductDescriptionComposer.compose(
                product: updated,
                result: result,
                category: effectiveCategory,
                sellerNotice: _sellerNotice,
              );
        updated = updated.copyWith(
          productName:
              item.manuallyEditedFields.contains(
                ProductListingField.productName,
              )
              ? item.productName
              // Keep the established seller title rule (brand + color +
              // category + size). AI facts feed the composer, but its
              // free-form title draft must never replace that stable format.
              : draft?.productName ?? item.productName,
          description:
              item.manuallyEditedFields.contains(
                ProductListingField.description,
              )
              ? item.description
              // Restore the established DETAIL / SIZE / PRICE / NOTICE
              // format. Gemini/OpenAI facts are used by the composer, but a
              // free-form model draft must not replace the seller template.
              : draft?.description ?? item.description,
        );
      }

      final issues = <String>[
        if (!categoryIsManual && selected == null)
          '허용된 카테고리를 확정하지 못했습니다.'
        else if (!categoryIsManual && !categoryMatchesGender)
          '카테고리와 성별 근거가 충돌합니다.'
        else if (!categoryIsManual && !canApplyCategory)
          '카테고리 신뢰도가 낮습니다.',
        if (!sizeIsManual && size == null)
          if (_validSize(result.normalizedSize) case final candidate?)
            '사이즈 후보 $candidate은(는) 라벨 근거 확인이 필요합니다.'
          else
            '사이즈 라벨을 확인하지 못했습니다.',
        if (brandResolution.needsReview)
          switch (brandResolution.status) {
            ProductBrandStatus.readableUnverified =>
              '브랜드 라벨 ${brandResolution.displayName}의 판독 신뢰도가 낮습니다.',
            ProductBrandStatus.visualOnly => '브랜드가 라벨 원문 없이 추정되었습니다.',
            ProductBrandStatus.conflicting => '브랜드 정규화 결과와 라벨 원문이 충돌합니다.',
            ProductBrandStatus.unknown => '브랜드를 확인하지 못했습니다.',
            ProductBrandStatus.canonical || ProductBrandStatus.unbranded => '',
          },
        if (result.genderTieBreaker) '성별 단서가 없어 남성복으로 강제 할당했습니다.',
        if (!result.hasMediumConfidence) '상품 상태와 특징의 전체 신뢰도가 낮습니다.',
      ]..removeWhere((issue) => issue.isEmpty);
      final needsReview = issues.isNotEmpty;
      final preserved = <String>[
        if (categoryIsManual) '카테고리',
        if (sizeIsManual) '사이즈',
        if (item.manuallyEditedFields.contains(ProductListingField.productName))
          '상품명',
        if (item.manuallyEditedFields.contains(ProductListingField.description))
          '설명',
        if (item.manuallyEditedFields.contains(ProductListingField.tags)) '태그',
      ];
      final baseMessage = needsReview
          ? _reviewMessage(
              '자동 입력 가능한 항목은 반영했습니다. ${issues.join(' ')}',
              suggestions,
              allowedById,
            )
          : '브랜드·카테고리·사이즈·태그·상품 설명 자동 입력을 완료했습니다.';
      return updated.copyWith(
        autoFillStatus: needsReview
            ? ProductAutoFillStatus.reviewRequired
            : ProductAutoFillStatus.applied,
        autoFillConfidence: result.confidence,
        autoFillMessage: preserved.isEmpty
            ? baseMessage
            : '$baseMessage 수동 ${preserved.join('·')} 값은 유지했습니다.',
        suggestedCategoryIds: suggestions,
        genderTieBreaker: result.genderTieBreaker,
      );
    });
  }

  void markAutoFillFailed(String id, Object error) {
    _replaceById(
      id,
      (item) => item.copyWith(
        autoFillStatus: ProductAutoFillStatus.failed,
        autoFillMessage: error.toString(),
      ),
    );
  }

  void deleteItem(String id) {
    final item = _items.cast<ProductListing?>().firstWhere(
      (candidate) => candidate?.id == id,
      orElse: () => null,
    );
    if (item == null) return;
    _deletedSourceSignatures.add(item.sourceSignature);
    _items = List<ProductListing>.unmodifiable(
      _items.where((candidate) => candidate.id != id),
    );
    notifyListeners();
  }

  void restoreDeletedGroups(List<ProductPhotoGroup> groups) {
    _deletedSourceSignatures.clear();
    syncGroups(groups, sourceFolderPath: _sourceFolderPath);
  }

  void clear() {
    if (_items.isEmpty && _deletedSourceSignatures.isEmpty) return;
    _items = const <ProductListing>[];
    _deletedSourceSignatures.clear();
    notifyListeners();
  }

  void _replaceById(
    String id,
    ProductListing Function(ProductListing item) update,
  ) {
    final index = _items.indexWhere((item) => item.id == id);
    if (index < 0) return;
    final next = List<ProductListing>.of(_items);
    next[index] = update(next[index]);
    _items = List<ProductListing>.unmodifiable(next);
    notifyListeners();
  }

  static String? _validSize(String? value) {
    final normalized = value?.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized == null || normalized.isEmpty || normalized.length > 20) {
      return null;
    }
    return normalized;
  }

  static int? _conditionValue(ProductAutoFillResult result) {
    return switch (result.detectedCondition) {
      ProductDetectedCondition.nearUnused || ProductDetectedCondition.good => 2,
      ProductDetectedCondition.lightWear => 3,
      ProductDetectedCondition.normalWear => 4,
      ProductDetectedCondition.defect => 5,
      ProductDetectedCondition.review => null,
    };
  }

  static bool _categoryMatchesGender(
    BunjangClothingCategory category,
    ProductAutoFillResult result,
  ) {
    if (category.gender != '여성의류' && category.gender != '남성의류') {
      return true;
    }
    if (result.confidenceFor('gender') <
        ProductAutoFillResult.autoApplyFieldConfidence) {
      return true;
    }
    return switch (result.gender) {
      ProductDetectedGender.female => category.gender.contains('여성'),
      ProductDetectedGender.male => category.gender.contains('남성'),
      ProductDetectedGender.unisex || ProductDetectedGender.review => true,
    };
  }

  static String _reviewMessage(
    String message,
    List<String> suggestions,
    Map<String, BunjangClothingCategory> allowedById,
  ) {
    if (suggestions.isEmpty) return message;
    final labels = suggestions
        .map((id) => allowedById[id]?.displayPath)
        .whereType<String>()
        .take(3)
        .join(', ');
    return labels.isEmpty ? message : '$message 추천: $labels';
  }

  static String _signatureFor(ProductPhotoGroup group) {
    return group.photos.map((photo) => photo.path.toLowerCase()).join('|');
  }

  static bool _sameItems(
    List<ProductListing> left,
    List<ProductListing> right,
  ) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index].id != right[index].id ||
          left[index].sourceSignature != right[index].sourceSignature ||
          left[index].displayOrder != right[index].displayOrder) {
        return false;
      }
    }
    return true;
  }
}
