import '../catalog/bunjang_clothing_category.dart';
import 'photo_asset.dart';
import 'product_auto_fill.dart';

class ProductListing {
  const ProductListing({
    required this.id,
    required this.sourceSignature,
    required this.displayOrder,
    required this.photos,
    required this.productName,
    required this.categoryId,
    required this.gender,
    required this.category,
    required this.item,
    required this.categoryDisplayPath,
    required this.size,
    required this.condition,
    required this.description,
    required this.priceKrw,
    required this.tags,
    this.userContext = '',
    this.detectedProductType,
    this.manuallyEditedFields = const <ProductListingField>{},
    this.autoFillStatus = ProductAutoFillStatus.notRun,
    this.autoFillConfidence,
    this.autoFillMessage,
    this.suggestedCategoryIds = const <String>[],
    this.genderTieBreaker = false,
  });

  final String id;
  final String sourceSignature;
  final int displayOrder;
  final List<PhotoAsset> photos;
  final String productName;
  final String? categoryId;
  final String? gender;
  final String? category;
  final String? item;
  final String? categoryDisplayPath;
  final String size;
  final int condition;
  final String description;
  final int priceKrw;
  final String tags;
  final String userContext;
  final String? detectedProductType;
  final Set<ProductListingField> manuallyEditedFields;
  final ProductAutoFillStatus autoFillStatus;
  final double? autoFillConfidence;
  final String? autoFillMessage;
  final List<String> suggestedCategoryIds;

  /// The classifier assigned the required male category only as the final
  /// fallback because no gender evidence was available.
  final bool genderTieBreaker;

  ProductListing copyWith({
    String? id,
    String? sourceSignature,
    int? displayOrder,
    List<PhotoAsset>? photos,
    String? productName,
    String? categoryId,
    String? gender,
    String? category,
    String? item,
    String? categoryDisplayPath,
    String? size,
    int? condition,
    String? description,
    int? priceKrw,
    String? tags,
    String? userContext,
    String? detectedProductType,
    Set<ProductListingField>? manuallyEditedFields,
    ProductAutoFillStatus? autoFillStatus,
    double? autoFillConfidence,
    String? autoFillMessage,
    List<String>? suggestedCategoryIds,
    bool? genderTieBreaker,
  }) {
    return ProductListing(
      id: id ?? this.id,
      sourceSignature: sourceSignature ?? this.sourceSignature,
      displayOrder: displayOrder ?? this.displayOrder,
      photos: List<PhotoAsset>.unmodifiable(photos ?? this.photos),
      productName: productName ?? this.productName,
      categoryId: categoryId ?? this.categoryId,
      gender: gender ?? this.gender,
      category: category ?? this.category,
      item: item ?? this.item,
      categoryDisplayPath: categoryDisplayPath ?? this.categoryDisplayPath,
      size: size ?? this.size,
      condition: condition ?? this.condition,
      description: description ?? this.description,
      priceKrw: priceKrw ?? this.priceKrw,
      tags: tags ?? this.tags,
      userContext: userContext ?? this.userContext,
      detectedProductType: detectedProductType ?? this.detectedProductType,
      manuallyEditedFields: Set<ProductListingField>.unmodifiable(
        manuallyEditedFields ?? this.manuallyEditedFields,
      ),
      autoFillStatus: autoFillStatus ?? this.autoFillStatus,
      autoFillConfidence: autoFillConfidence ?? this.autoFillConfidence,
      autoFillMessage: autoFillMessage ?? this.autoFillMessage,
      suggestedCategoryIds: List<String>.unmodifiable(
        suggestedCategoryIds ?? this.suggestedCategoryIds,
      ),
      genderTieBreaker: genderTieBreaker ?? this.genderTieBreaker,
    );
  }

  ProductListing withCategory(
    BunjangClothingCategory selected, {
    required int priceKrw,
  }) {
    return ProductListing(
      id: id,
      sourceSignature: sourceSignature,
      displayOrder: displayOrder,
      photos: photos,
      productName: productName,
      categoryId: selected.categoryId,
      gender: selected.gender,
      category: selected.category,
      item: selected.item,
      categoryDisplayPath: selected.displayPath,
      size: size,
      condition: condition,
      description: description,
      priceKrw: priceKrw,
      tags: tags,
      userContext: userContext,
      detectedProductType: detectedProductType,
      manuallyEditedFields: manuallyEditedFields,
      autoFillStatus: autoFillStatus,
      autoFillConfidence: autoFillConfidence,
      autoFillMessage: autoFillMessage,
      suggestedCategoryIds: suggestedCategoryIds,
      genderTieBreaker: genderTieBreaker,
    );
  }

  BunjangClothingCategory? get categoryMetadata {
    final id = categoryId;
    final categoryGender = gender;
    final categoryGroup = category;
    final categoryItem = item;
    final displayPath = categoryDisplayPath;
    if (id == null ||
        categoryGender == null ||
        categoryGroup == null ||
        categoryItem == null ||
        displayPath == null) {
      return null;
    }
    return BunjangClothingCategory(
      categoryId: id,
      gender: categoryGender,
      category: categoryGroup,
      item: categoryItem,
      displayPath: displayPath,
    );
  }

  String? get manuallyProvidedSize {
    if (!manuallyEditedFields.contains(ProductListingField.size)) return null;
    final normalized = size.replaceAll(RegExp(r'\s+'), ' ').trim();
    return normalized.isEmpty ? null : normalized;
  }

  List<String> get validationMessages {
    final messages = <String>[];
    final trimmedName = productName.trim();
    if (trimmedName.length < 2 || trimmedName.length > 40) {
      messages.add('상품명은 2~40자로 입력해 주세요.');
    }
    if (categoryId == null) messages.add('카테고리를 선택해 주세요.');
    if (size.trim().isEmpty) messages.add('사이즈를 입력해 주세요.');
    final trimmedDescription = description.trim();
    if (trimmedDescription.length < 10 || trimmedDescription.length > 2000) {
      messages.add('상품 설명은 10~2000자로 입력해 주세요.');
    }
    if (condition < 1 || condition > 5) {
      messages.add('상품 상태는 1~5 중에서 선택해 주세요.');
    }
    if (priceKrw < 500 || priceKrw > 999999999) {
      messages.add('가격은 500원 이상으로 입력해 주세요.');
    }
    if (photos.isEmpty) messages.add('상품 사진이 없습니다.');
    if (photos.length > 12) messages.add('사진은 상품당 최대 12장까지 내보낼 수 있습니다.');
    if (photos.any((photo) {
      final lower = photo.fileName.toLowerCase();
      return !lower.endsWith('.jpg') &&
          !lower.endsWith('.jpeg') &&
          !lower.endsWith('.png');
    })) {
      messages.add('엑셀 이미지 업로드는 JPG, JPEG, PNG만 지원합니다.');
    }
    if (userContext.length > 500) {
      messages.add('추가 정보는 500자 이내로 입력해 주세요.');
    }
    return List<String>.unmodifiable(messages);
  }

  bool get isExportReady => validationMessages.isEmpty;
}
