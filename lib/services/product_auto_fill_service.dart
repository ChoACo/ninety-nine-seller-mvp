import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../catalog/bunjang_clothing_category.dart';
import '../config/product_auto_fill_config.dart';
import '../models/photo_asset.dart';
import '../models/product_auto_fill.dart';
import '../models/product_listing.dart';
import 'openai_credential_store.dart';
import 'product_auto_fill_advanced_service.dart';
import 'product_description_normalizer.dart';
import 'thumbnail_service.dart';

abstract interface class ProductAutoFillAnalyzer {
  Future<ProductAutoFillResult> analyze(
    ProductListing product,
    List<BunjangClothingCategory> allowedCategories,
  );
}

final class ProductAutoFillImage {
  const ProductAutoFillImage({
    required this.id,
    required this.jpegBytes,
    required this.detail,
  });

  final String id;
  final Uint8List jpegBytes;
  final String detail;
}

final class ProductAutoFillRequest {
  const ProductAutoFillRequest({
    required this.productGroupId,
    required this.model,
    required this.allowedCategories,
    required this.images,
    this.currentCategoryId,
    this.userProductName = '',
    this.userSize,
    this.userCondition,
    this.userContext = '',
  });

  final String productGroupId;
  final String model;
  final List<BunjangClothingCategory> allowedCategories;
  final List<ProductAutoFillImage> images;
  final String? currentCategoryId;
  final String userProductName;
  final String? userSize;
  final int? userCondition;
  final String userContext;
}

abstract interface class ProductAutoFillApi {
  Future<ProductAutoFillResult> classify(
    ProductAutoFillRequest request, {
    required String apiKey,
  });
}

abstract interface class ProductAutoFillImageProvider {
  Future<Uint8List> compressedImage(PhotoAsset photo);
}

abstract interface class ProductAutoFillContactSheetProvider {
  Future<Uint8List> buildContactSheet(List<PhotoAsset> photos);
}

abstract interface class ProductAutoFillRecoveryImageProvider {
  Future<Uint8List> recoveryImage(PhotoAsset photo);
}

abstract interface class ProductAutoFillTemporaryCache {
  void clearTemporaryCache();
}

final class LocalProductAutoFillImageProvider
    implements
        ProductAutoFillImageProvider,
        ProductAutoFillContactSheetProvider,
        ProductAutoFillRecoveryImageProvider,
        ProductAutoFillTemporaryCache {
  LocalProductAutoFillImageProvider({
    PhotoThumbnailProvider? thumbnailProvider,
    PhotoThumbnailProvider? roleThumbnailProvider,
    PhotoThumbnailProvider? recoveryThumbnailProvider,
  }) : thumbnailProvider =
           thumbnailProvider ?? ThumbnailService(targetWidth: 1024),
       roleThumbnailProvider =
           roleThumbnailProvider ?? ThumbnailService(targetWidth: 320),
       recoveryThumbnailProvider =
           recoveryThumbnailProvider ?? ThumbnailService(targetWidth: 1600);

  final PhotoThumbnailProvider thumbnailProvider;
  final PhotoThumbnailProvider roleThumbnailProvider;
  final PhotoThumbnailProvider recoveryThumbnailProvider;
  static final _AsyncPermitPool _decodePool = _AsyncPermitPool(2);

  @override
  Future<Uint8List> compressedImage(PhotoAsset photo) =>
      _decodePool.run(() async {
        final png = await thumbnailProvider.loadThumbnail(photo);
        final decoded = img.decodePng(png);
        if (decoded == null) {
          throw const ProductAutoFillException('상품 자동 입력용 이미지를 만들지 못했습니다.');
        }
        final longest = math.max(decoded.width, decoded.height);
        final resized = longest <= 1024
            ? decoded
            : img.copyResize(
                decoded,
                width: decoded.width >= decoded.height ? 1024 : null,
                height: decoded.height > decoded.width ? 1024 : null,
                interpolation: img.Interpolation.average,
              );
        return Uint8List.fromList(img.encodeJpg(resized, quality: 76));
      });

  @override
  Future<Uint8List> recoveryImage(PhotoAsset photo) =>
      _decodePool.run(() async {
        final png = await recoveryThumbnailProvider.loadThumbnail(photo);
        final decoded = img.decodePng(png);
        if (decoded == null) {
          throw const ProductAutoFillException('상품 라벨 재분석 이미지를 만들지 못했습니다.');
        }
        final longest = math.max(decoded.width, decoded.height);
        final resized = longest <= 1600
            ? decoded
            : img.copyResize(
                decoded,
                width: decoded.width >= decoded.height ? 1600 : null,
                height: decoded.height > decoded.width ? 1600 : null,
                interpolation: img.Interpolation.average,
              );
        return Uint8List.fromList(img.encodeJpg(resized, quality: 84));
      });

  @override
  Future<Uint8List> buildContactSheet(List<PhotoAsset> photos) async {
    final sources = photos.take(12).toList(growable: false);
    if (sources.isEmpty) {
      throw const ProductAutoFillException('상품 사진 연락판을 만들 수 없습니다.');
    }
    final thumbnails = List<img.Image?>.filled(sources.length, null);
    var cursor = 0;

    Future<void> worker() async {
      while (cursor < sources.length) {
        final index = cursor++;
        thumbnails[index] = await _decodePool.run(() async {
          final png = await roleThumbnailProvider.loadThumbnail(sources[index]);
          final decoded = img.decodePng(png);
          if (decoded == null) {
            throw const ProductAutoFillException('상품 사진 연락판을 만들 수 없습니다.');
          }
          return decoded;
        });
      }
    }

    await Future.wait([
      for (var index = 0; index < math.min(2, sources.length); index++)
        worker(),
    ]);

    const tileWidth = 300;
    const tileHeight = 250;
    const labelHeight = 34;
    final columns = math.min(3, sources.length);
    final rows = (sources.length / columns).ceil();
    final sheet = img.Image(
      width: columns * tileWidth,
      height: rows * tileHeight,
      numChannels: 3,
    );
    img.fill(sheet, color: img.ColorRgb8(245, 245, 245));
    for (var index = 0; index < thumbnails.length; index++) {
      final source = thumbnails[index]!;
      final column = index % columns;
      final row = index ~/ columns;
      final originX = column * tileWidth;
      final originY = row * tileHeight;
      img.fillRect(
        sheet,
        x1: originX,
        y1: originY,
        x2: originX + tileWidth - 1,
        y2: originY + labelHeight - 1,
        color: img.ColorRgb8(30, 30, 30),
      );
      img.drawString(
        sheet,
        'photo-${index + 1}',
        font: img.arial24,
        x: originX + 8,
        y: originY + 5,
        color: img.ColorRgb8(255, 255, 255),
      );
      const maximumWidth = tileWidth - 12;
      const maximumHeight = tileHeight - labelHeight - 12;
      final scale = math.min(
        maximumWidth / source.width,
        maximumHeight / source.height,
      );
      final resized = img.copyResize(
        source,
        width: math.max(1, (source.width * scale).round()),
        height: math.max(1, (source.height * scale).round()),
        interpolation: img.Interpolation.average,
      );
      final imageX = originX + (tileWidth - resized.width) ~/ 2;
      final imageY =
          originY + labelHeight + (maximumHeight - resized.height) ~/ 2 + 6;
      img.compositeImage(sheet, resized, dstX: imageX, dstY: imageY);
    }
    return Uint8List.fromList(img.encodeJpg(sheet, quality: 78));
  }

  @override
  void clearTemporaryCache() {
    thumbnailProvider.clear();
    if (!identical(thumbnailProvider, roleThumbnailProvider)) {
      roleThumbnailProvider.clear();
    }
    if (!identical(thumbnailProvider, recoveryThumbnailProvider) &&
        !identical(roleThumbnailProvider, recoveryThumbnailProvider)) {
      recoveryThumbnailProvider.clear();
    }
  }
}

final class OpenAiProductAutoFillAnalyzer implements ProductAutoFillAnalyzer {
  OpenAiProductAutoFillAnalyzer({
    ProductAutoFillApi? api,
    ProductAutoFillAdvancedApi? advancedApi,
    OpenAiCredentialReader? credentialReader,
    ProductAutoFillImageProvider? imageProvider,
    String? model,
  }) : api = api ?? OpenAiProductAutoFillApi(),
       advancedApi =
           advancedApi ??
           (api == null ? OpenAiProductAutoFillAdvancedApi() : null),
       credentialReader =
           credentialReader ?? WindowsDpapiOpenAiCredentialStore(),
       imageProvider = imageProvider ?? LocalProductAutoFillImageProvider(),
       model = model ?? ProductAutoFillConfig.model;

  final ProductAutoFillApi api;
  final ProductAutoFillAdvancedApi? advancedApi;
  final OpenAiCredentialReader credentialReader;
  final ProductAutoFillImageProvider imageProvider;
  final String model;
  String? _sessionApiKey;

  @override
  Future<ProductAutoFillResult> analyze(
    ProductListing product,
    List<BunjangClothingCategory> allowedCategories,
  ) async {
    try {
      if (allowedCategories.isEmpty) {
        throw const ProductAutoFillException('사용 가능한 상품 카테고리가 없습니다.');
      }
      final key = await _readKey();
      final selections = await _selectEvidencePhotos(product, key);
      final prepared = await _prepareImages(selections);
      if (prepared.isEmpty) {
        throw const ProductAutoFillException('분석할 상품 사진이 없습니다.');
      }
      final initial = await api.classify(
        ProductAutoFillRequest(
          productGroupId: product.id,
          model: model,
          allowedCategories: allowedCategories,
          images: prepared.map((item) => item.image).toList(growable: false),
          currentCategoryId:
              product.manuallyEditedFields.contains(
                ProductListingField.category,
              )
              ? product.categoryId
              : null,
          userProductName:
              product.manuallyEditedFields.contains(
                ProductListingField.productName,
              )
              ? product.productName
              : '',
          userSize: product.manuallyProvidedSize,
          userCondition:
              product.manuallyEditedFields.contains(
                ProductListingField.condition,
              )
              ? product.condition
              : null,
          userContext: product.userContext,
        ),
        apiKey: key,
      );
      return _recoverMissingFields(product, initial, prepared, key);
    } finally {
      final Object provider = imageProvider;
      if (provider is ProductAutoFillTemporaryCache) {
        provider.clearTemporaryCache();
      }
    }
  }

  Future<String> _readKey() async {
    final cached = _sessionApiKey;
    if (cached != null) return cached;
    String? key;
    try {
      key = await credentialReader.read();
    } on Object {
      key = null;
    }
    if (key == null || key.trim().isEmpty) {
      throw const ProductAutoFillException('설정 탭에서 OpenAI API 키를 먼저 저장해 주세요.');
    }
    _sessionApiKey = key;
    return key;
  }

  Future<List<_PreparedEvidencePhoto>> _prepareImages(
    List<_EvidencePhotoSelection> selected,
  ) async {
    final prepared = List<_PreparedEvidencePhoto?>.filled(
      selected.length,
      null,
    );
    var cursor = 0;

    Future<void> worker() async {
      while (cursor < selected.length) {
        final index = cursor++;
        final selection = selected[index];
        final highDetail =
            selection.roles.contains(_ProductEvidenceRole.brand) ||
            selection.roles.contains(_ProductEvidenceRole.size);
        final roleLabel = selection.roles.map((role) => role.name).join('-');
        prepared[index] = _PreparedEvidencePhoto(
          selection: selection,
          image: ProductAutoFillImage(
            id: 'photo-${selection.sourceIndex + 1}-$roleLabel',
            jpegBytes: await imageProvider.compressedImage(selection.photo),
            detail: highDetail ? 'high' : 'low',
          ),
        );
      }
    }

    await Future.wait([
      for (var index = 0; index < math.min(2, selected.length); index++)
        worker(),
    ]);
    return List<_PreparedEvidencePhoto>.unmodifiable(
      prepared.whereType<_PreparedEvidencePhoto>(),
    );
  }

  Future<List<_EvidencePhotoSelection>> _selectEvidencePhotos(
    ProductListing product,
    String apiKey,
  ) async {
    final fallback = _fallbackSelections(product.photos);
    final selector = advancedApi;
    final contactProvider = imageProvider;
    if (product.photos.length <=
            ProductAutoFillConfig.maximumImagesPerProduct ||
        product.photos.length > 12 ||
        selector == null ||
        contactProvider is! ProductAutoFillContactSheetProvider) {
      return fallback;
    }
    final contactSheetProvider =
        contactProvider as ProductAutoFillContactSheetProvider;
    try {
      final photoIds = <String>[
        for (var index = 0; index < product.photos.length; index++)
          'photo-${index + 1}',
      ];
      final contactSheet = await contactSheetProvider.buildContactSheet(
        product.photos,
      );
      final roles = await selector.selectPhotoRoles(
        ProductPhotoRoleSelectionRequest(
          productGroupId: product.id,
          model: model,
          contactSheetJpegBytes: contactSheet,
          photoIds: photoIds,
        ),
        apiKey: apiKey,
      );
      final selected = <_EvidencePhotoSelection>[];

      void add(String? photoId, _ProductEvidenceRole role) {
        final sourceIndex = photoId == null ? -1 : photoIds.indexOf(photoId);
        if (sourceIndex < 0 || sourceIndex >= product.photos.length) return;
        final existingIndex = selected.indexWhere(
          (item) => item.sourceIndex == sourceIndex,
        );
        if (existingIndex >= 0) {
          selected[existingIndex] = selected[existingIndex].withRole(role);
          return;
        }
        selected.add(
          _EvidencePhotoSelection(
            photo: product.photos[sourceIndex],
            sourceIndex: sourceIndex,
            roles: <_ProductEvidenceRole>{role},
          ),
        );
      }

      add(roles.overallPhotoId, _ProductEvidenceRole.overall);
      add(roles.brandPhotoId, _ProductEvidenceRole.brand);
      add(roles.sizePhotoId, _ProductEvidenceRole.size);
      for (final role in _ProductEvidenceRole.values) {
        if (selected.any((item) => item.roles.contains(role))) continue;
        for (final candidate in fallback) {
          if (!candidate.roles.contains(role)) continue;
          add('photo-${candidate.sourceIndex + 1}', role);
          break;
        }
      }
      for (final candidate in fallback) {
        if (selected.length >= ProductAutoFillConfig.maximumImagesPerProduct) {
          break;
        }
        if (selected.any((item) => item.sourceIndex == candidate.sourceIndex)) {
          continue;
        }
        selected.add(candidate);
      }
      return List<_EvidencePhotoSelection>.unmodifiable(
        selected.take(ProductAutoFillConfig.maximumImagesPerProduct),
      );
    } on Object {
      return fallback;
    }
  }

  Future<ProductAutoFillResult> _recoverMissingFields(
    ProductListing product,
    ProductAutoFillResult initial,
    List<_PreparedEvidencePhoto> prepared,
    String apiKey,
  ) async {
    final recoveryApi = advancedApi;
    if (recoveryApi == null) return initial;
    final brandResolution = ProductDescriptionNormalizer.resolveBrand(
      brand: initial.brand,
      rawBrand: initial.rawBrand,
      modelConfidence: initial.fieldConfidences['brand'],
    );
    final recoverBrand = brandResolution.needsReview;
    final recoverSize =
        product.manuallyProvidedSize == null &&
        !initial.hasReliableNormalizedSize;
    if (!recoverBrand && !recoverSize) return initial;

    final candidates = <_PreparedEvidencePhoto>[];
    void addCandidate(_PreparedEvidencePhoto candidate) {
      if (candidates.any(
        (item) => item.selection.sourceIndex == candidate.selection.sourceIndex,
      )) {
        return;
      }
      candidates.add(candidate);
    }

    for (var index = 0; index < prepared.length; index++) {
      final candidate = prepared[index];
      final intended = candidate.selection.roles;
      final observedRole = index < initial.photoRoles.length
          ? initial.photoRoles[index]
          : 'unknown';
      final brandEvidence =
          intended.contains(_ProductEvidenceRole.brand) ||
          observedRole == 'brandLabel';
      final sizeEvidence =
          intended.contains(_ProductEvidenceRole.size) ||
          observedRole == 'sizeLabel' ||
          observedRole == 'careLabel';
      if ((recoverBrand && brandEvidence) || (recoverSize && sizeEvidence)) {
        addCandidate(candidate);
      }
    }
    if (candidates.isEmpty) return initial;

    try {
      final recoveryImages = await _prepareRecoveryImages(candidates.take(3));
      final recovered = await recoveryApi.recoverMissingFields(
        ProductAutoFillRecoveryRequest(
          productGroupId: product.id,
          model: model,
          images: recoveryImages,
          recoverBrand: recoverBrand,
          recoverSize: recoverSize,
          userContext: product.userContext,
        ),
        apiKey: apiKey,
      );
      final confidences = Map<String, double>.of(initial.fieldConfidences);
      String? brand;
      String? rawBrand;
      String? normalizedSize;
      String? rawSize;

      final recoveredBrandConfidence = recovered.fieldConfidences['brand'] ?? 0;
      final recoveredBrandResolution =
          ProductDescriptionNormalizer.resolveBrand(
            brand: recovered.brand,
            rawBrand: recovered.rawBrand,
            modelConfidence: recoveredBrandConfidence,
          );
      if (recoverBrand &&
          !recoveredBrandResolution.needsReview &&
          (recovered.brand != null || recovered.rawBrand != null)) {
        brand = recovered.brand ?? recovered.rawBrand;
        rawBrand = recovered.rawBrand;
        confidences['brand'] = recoveredBrandConfidence;
      }
      final recoveredRawSizeConfidence =
          recovered.fieldConfidences['rawSize'] ?? 0;
      final recoveredNormalizedSizeConfidence =
          recovered.fieldConfidences['normalizedSize'] ?? 0;
      if (recoverSize &&
          recovered.normalizedSize != null &&
          recovered.rawSize != null &&
          recoveredRawSizeConfidence >=
              ProductAutoFillResult.autoApplyFieldConfidence &&
          recoveredNormalizedSizeConfidence >=
              ProductAutoFillResult.autoApplyFieldConfidence) {
        normalizedSize = recovered.normalizedSize;
        rawSize = recovered.rawSize;
        confidences['rawSize'] = recoveredRawSizeConfidence;
        confidences['normalizedSize'] = recoveredNormalizedSizeConfidence;
      }
      if (brand == null &&
          rawBrand == null &&
          normalizedSize == null &&
          rawSize == null) {
        return initial;
      }
      return initial.copyWith(
        brand: brand,
        rawBrand: rawBrand,
        size: normalizedSize,
        rawSize: rawSize,
        fieldConfidences: Map<String, double>.unmodifiable(confidences),
      );
    } on Object {
      return initial;
    }
  }

  Future<List<ProductAutoFillRecoveryImage>> _prepareRecoveryImages(
    Iterable<_PreparedEvidencePhoto> candidates,
  ) async {
    final source = candidates.toList(growable: false);
    final Object provider = imageProvider;
    if (provider is! ProductAutoFillRecoveryImageProvider) {
      return <ProductAutoFillRecoveryImage>[
        for (final candidate in source)
          ProductAutoFillRecoveryImage(
            id: candidate.image.id,
            jpegBytes: candidate.image.jpegBytes,
          ),
      ];
    }
    final images = List<ProductAutoFillRecoveryImage?>.filled(
      source.length,
      null,
    );
    var cursor = 0;

    Future<void> worker() async {
      while (cursor < source.length) {
        final index = cursor++;
        final candidate = source[index];
        Uint8List bytes;
        try {
          bytes = await provider.recoveryImage(candidate.selection.photo);
        } on Object {
          bytes = candidate.image.jpegBytes;
        }
        images[index] = ProductAutoFillRecoveryImage(
          id: candidate.image.id,
          jpegBytes: bytes,
        );
      }
    }

    await Future.wait([
      for (var index = 0; index < math.min(2, source.length); index++) worker(),
    ]);
    return List<ProductAutoFillRecoveryImage>.unmodifiable(
      images.whereType<ProductAutoFillRecoveryImage>(),
    );
  }

  static List<_EvidencePhotoSelection> _fallbackSelections(
    List<PhotoAsset> photos,
  ) {
    if (photos.isEmpty) return const <_EvidencePhotoSelection>[];
    if (photos.length == 1) {
      return <_EvidencePhotoSelection>[
        _EvidencePhotoSelection(
          photo: photos.first,
          sourceIndex: 0,
          roles: const <_ProductEvidenceRole>{
            _ProductEvidenceRole.overall,
            _ProductEvidenceRole.brand,
            _ProductEvidenceRole.size,
          },
        ),
      ];
    }
    if (photos.length == 2) {
      return <_EvidencePhotoSelection>[
        _EvidencePhotoSelection(
          photo: photos.first,
          sourceIndex: 0,
          roles: const <_ProductEvidenceRole>{_ProductEvidenceRole.overall},
        ),
        _EvidencePhotoSelection(
          photo: photos.last,
          sourceIndex: 1,
          roles: const <_ProductEvidenceRole>{
            _ProductEvidenceRole.brand,
            _ProductEvidenceRole.size,
          },
        ),
      ];
    }
    final brandIndex = photos.length <= 3 ? 1 : photos.length - 2;
    final sizeIndex = photos.length <= 3 ? 2 : photos.length - 1;
    return <_EvidencePhotoSelection>[
      _EvidencePhotoSelection(
        photo: photos.first,
        sourceIndex: 0,
        roles: const <_ProductEvidenceRole>{_ProductEvidenceRole.overall},
      ),
      _EvidencePhotoSelection(
        photo: photos[brandIndex],
        sourceIndex: brandIndex,
        roles: const <_ProductEvidenceRole>{_ProductEvidenceRole.brand},
      ),
      _EvidencePhotoSelection(
        photo: photos[sizeIndex],
        sourceIndex: sizeIndex,
        roles: const <_ProductEvidenceRole>{_ProductEvidenceRole.size},
      ),
    ];
  }
}

enum _ProductEvidenceRole { overall, brand, size }

final class _EvidencePhotoSelection {
  const _EvidencePhotoSelection({
    required this.photo,
    required this.sourceIndex,
    required this.roles,
  });

  final PhotoAsset photo;
  final int sourceIndex;
  final Set<_ProductEvidenceRole> roles;

  _EvidencePhotoSelection withRole(_ProductEvidenceRole role) {
    return _EvidencePhotoSelection(
      photo: photo,
      sourceIndex: sourceIndex,
      roles: Set<_ProductEvidenceRole>.unmodifiable(<_ProductEvidenceRole>{
        ...roles,
        role,
      }),
    );
  }
}

final class _PreparedEvidencePhoto {
  const _PreparedEvidencePhoto({required this.selection, required this.image});

  final _EvidencePhotoSelection selection;
  final ProductAutoFillImage image;
}

final class _AsyncPermitPool {
  _AsyncPermitPool(this.maximumActive);

  final int maximumActive;
  final List<Completer<void>> _waiters = <Completer<void>>[];
  int _active = 0;

  Future<T> run<T>(Future<T> Function() action) async {
    await _acquire();
    try {
      return await action();
    } finally {
      if (_waiters.isNotEmpty) {
        _waiters.removeAt(0).complete();
      } else {
        _active--;
      }
    }
  }

  Future<void> _acquire() async {
    if (_active < maximumActive) {
      _active++;
      return;
    }
    final waiter = Completer<void>();
    _waiters.add(waiter);
    await waiter.future;
  }
}

final class OpenAiProductAutoFillApi implements ProductAutoFillApi {
  OpenAiProductAutoFillApi({
    Uri? endpoint,
    this.allowInsecureLoopbackForTests = false,
  }) : endpoint = endpoint ?? Uri.parse('https://api.openai.com/v1/responses');

  final Uri endpoint;
  final bool allowInsecureLoopbackForTests;

  @override
  Future<ProductAutoFillResult> classify(
    ProductAutoFillRequest request, {
    required String apiKey,
  }) async {
    _validateEndpoint();
    final key = validateOpenAiApiKey(apiKey);
    final client = HttpClient()..userAgent = 'BandSeller/product-autofill-v1';
    try {
      final httpRequest = await client
          .postUrl(endpoint)
          .timeout(const Duration(seconds: 15));
      httpRequest.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      httpRequest.headers.contentType = ContentType.json;
      httpRequest.write(jsonEncode(_body(request)));
      final response = await httpRequest.close().timeout(
        const Duration(seconds: 45),
      );
      final responseBody = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != HttpStatus.ok) {
        throw ProductAutoFillException(
          '상품 자동 입력 실패 (HTTP ${response.statusCode})',
        );
      }
      final decoded = jsonDecode(responseBody);
      if (decoded is! Map) {
        throw const ProductAutoFillException('상품 자동 입력 응답 형식이 올바르지 않습니다.');
      }
      return _parseOutput(
        _outputText(decoded),
        request.productGroupId,
        request.images.length,
      );
    } on ProductAutoFillException {
      rethrow;
    } on TimeoutException {
      throw const ProductAutoFillException('상품 자동 입력 시간이 초과되었습니다.');
    } on SocketException {
      throw const ProductAutoFillException('인터넷 연결을 확인해 주세요.');
    } on FormatException {
      throw const ProductAutoFillException('상품 자동 입력 응답을 검증하지 못했습니다.');
    } on Object catch (error) {
      throw ProductAutoFillException(
        redactSensitiveText(error).replaceAll(RegExp(r'\s+'), ' ').trim(),
      );
    } finally {
      client.close(force: true);
    }
  }

  Map<String, Object?> _body(ProductAutoFillRequest request) {
    final allowed = request.allowedCategories
        .map((category) => '${category.categoryId}|${category.displayPath}')
        .join('\n');
    final explicitUserValues = <String>[
      if (request.currentCategoryId != null)
        'categoryId=${request.currentCategoryId}',
      if (request.userProductName.trim().isNotEmpty)
        'productName=${request.userProductName.trim()}',
      if (request.userSize?.trim().isNotEmpty ?? false)
        'size=${request.userSize!.trim()}',
      if (request.userCondition != null) 'condition=${request.userCondition}',
      if (request.userContext.trim().isNotEmpty)
        'userContext=${request.userContext.trim()}',
    ].join(', ');
    return <String, Object?>{
      'model': request.model,
      'store': false,
      'reasoning': {'effort': 'none'},
      'max_output_tokens': ProductAutoFillConfig.maximumOutputTokens,
      'input': [
        {
          'role': 'developer',
          'content': [
            {
              'type': 'input_text',
              'text':
                  '한국 빈티지·중고 의류 한 상품의 판매 정보만 식별한다. '
                  '사진과 명시적인 사용자 정보에서 확인되는 사실만 반환하고, '
                  '읽을 수 없는 라벨이나 정품 여부·출시 연도·모델명·실측 치수·'
                  '인치 값을 추측하지 않는다. 가격을 계산하거나 검색하지 않는다. '
                  'categoryId는 null 또는 허용 목록의 ID 하나여야 하며, '
                  'suggestedCategoryIds는 가능성이 높은 순서로 최대 3개만 반환한다. '
                  'rawBrand와 rawSize에는 사진 라벨에서 실제로 읽힌 원문만 넣고, '
                  'brand와 size에는 정규화한 값을 넣는다. 읽지 못하면 null이다. '
                  'rawBrand를 읽었지만 변환표에 없는 브랜드라면 brand에 원문을 '
                  '그대로 유지하며, 미등록이라는 이유로 null로 버리지 않는다. '
                  'productType과 primaryColor는 자연스러운 한국어로 반환한다. '
                  'size는 라벨이나 사용자 정보로 확인될 때만 반환하고, '
                  '시스템 기본값은 사용자 정보가 아니며 rawSize는 사용자 입력이 '
                  '아니라 사진 라벨에서 실제로 읽은 값만 반환한다. '
                  'recommendedSize도 명확한 대응 근거가 있을 때만 반환한다. '
                  'brand는 아래 변환표를 우선 적용하고, 통용 한글명을 확신할 수 '
                  '없는 브랜드는 라벨 영문을 유지한다. 브랜드를 확인하지 못하면 '
                  'null, 브랜드가 없는 제품으로 명확할 때만 노브랜드로 반환한다. '
                  'gender는 디자인만으로 단정하지 말고 카테고리·라인·라벨·사용자 '
                  '정보·사이즈 체계를 종합한다. 뚜렷한 하자가 없으면 defects는 '
                  '빈 배열로 둔다. features와 defects는 짧고 사실적으로 작성한다. '
                  'fieldConfidences는 각 필드별 근거 확신도를 0~1로 따로 기록한다. '
                  'photoRoles는 입력 사진 순서대로 fullGarment, brandLabel, '
                  'sizeLabel, careLabel, defect, unknown 중 하나를 반환하며 마지막 '
                  '사진을 항상 라벨로 가정하지 않는다. '
                  '브랜드 변환표:\n'
                  '${ProductDescriptionNormalizer.brandAliasPrompt}\n'
                  '허용 카테고리:\n$allowed',
            },
          ],
        },
        {
          'role': 'user',
          'content': [
            {
              'type': 'input_text',
              'text':
                  '상품 그룹: ${request.productGroupId}. 사진 ID의 역할을 참고해 '
                  '전체 형태, 브랜드·로고, 사이즈·소재 라벨, 상태 정보를 종합한다. '
                  '사용자가 명시적으로 수정하거나 입력한 값: '
                  '${explicitUserValues.isEmpty ? '없음' : explicitUserValues}. '
                  '명시적인 사용자 값은 사진과 함께 근거로 사용하고 스키마 결과만 '
                  '반환한다.',
            },
            for (final image in request.images) ...[
              {'type': 'input_text', 'text': image.id},
              {
                'type': 'input_image',
                'image_url':
                    'data:image/jpeg;base64,${base64Encode(image.jpegBytes)}',
                'detail': image.detail,
              },
            ],
          ],
        },
      ],
      'text': {
        'format': {
          'type': 'json_schema',
          'name': 'product_auto_fill',
          'strict': true,
          'schema': {
            'type': 'object',
            'additionalProperties': false,
            'properties': {
              'productGroupId': {'type': 'string'},
              'categoryId': {
                'type': ['string', 'null'],
              },
              'suggestedCategoryIds': {
                'type': 'array',
                'items': {'type': 'string'},
                'maxItems': 3,
              },
              'size': {
                'type': ['string', 'null'],
              },
              'brand': {
                'type': ['string', 'null'],
              },
              'rawBrand': {
                'type': ['string', 'null'],
              },
              'rawSize': {
                'type': ['string', 'null'],
              },
              'productType': {
                'type': ['string', 'null'],
              },
              'gender': {
                'type': 'string',
                'enum': ['female', 'male', 'unisex', 'review'],
              },
              'primaryColor': {
                'type': ['string', 'null'],
              },
              'material': {
                'type': ['string', 'null'],
              },
              'recommendedSize': {
                'type': ['string', 'null'],
              },
              'condition': {
                'type': 'string',
                'enum': [
                  'near_unused',
                  'good',
                  'light_wear',
                  'normal_wear',
                  'defect',
                  'review',
                ],
              },
              'features': {
                'type': 'array',
                'items': {'type': 'string'},
                'maxItems': 3,
              },
              'defects': {
                'type': 'array',
                'items': {'type': 'string'},
                'maxItems': 3,
              },
              'confidence': {'type': 'number', 'minimum': 0, 'maximum': 1},
              'reviewReason': {
                'type': ['string', 'null'],
              },
              'fieldConfidences': {
                'type': 'object',
                'additionalProperties': false,
                'properties': {
                  'brand': {'type': 'number', 'minimum': 0, 'maximum': 1},
                  'productType': {'type': 'number', 'minimum': 0, 'maximum': 1},
                  'gender': {'type': 'number', 'minimum': 0, 'maximum': 1},
                  'category': {'type': 'number', 'minimum': 0, 'maximum': 1},
                  'rawSize': {'type': 'number', 'minimum': 0, 'maximum': 1},
                  'normalizedSize': {
                    'type': 'number',
                    'minimum': 0,
                    'maximum': 1,
                  },
                  'recommendedSize': {
                    'type': 'number',
                    'minimum': 0,
                    'maximum': 1,
                  },
                  'color': {'type': 'number', 'minimum': 0, 'maximum': 1},
                },
                'required': [
                  'brand',
                  'productType',
                  'gender',
                  'category',
                  'rawSize',
                  'normalizedSize',
                  'recommendedSize',
                  'color',
                ],
              },
              'photoRoles': {
                'type': 'array',
                'items': {
                  'type': 'string',
                  'enum': [
                    'fullGarment',
                    'brandLabel',
                    'sizeLabel',
                    'careLabel',
                    'defect',
                    'unknown',
                  ],
                },
                'minItems': request.images.length,
                'maxItems': request.images.length,
              },
            },
            'required': [
              'productGroupId',
              'categoryId',
              'suggestedCategoryIds',
              'size',
              'brand',
              'rawBrand',
              'rawSize',
              'productType',
              'gender',
              'primaryColor',
              'material',
              'recommendedSize',
              'condition',
              'features',
              'defects',
              'confidence',
              'reviewReason',
              'fieldConfidences',
              'photoRoles',
            ],
          },
        },
      },
    };
  }

  static ProductAutoFillResult _parseOutput(
    String source,
    String expectedProductGroupId,
    int expectedPhotoCount,
  ) {
    final decoded = jsonDecode(source);
    if (decoded is! Map) throw const FormatException('not an object');
    final productGroupId = decoded['productGroupId']?.toString() ?? '';
    final confidence = decoded['confidence'];
    if (productGroupId != expectedProductGroupId ||
        confidence is! num ||
        !confidence.toDouble().isFinite ||
        confidence < 0 ||
        confidence > 1) {
      throw const FormatException('invalid product auto fill response');
    }
    return ProductAutoFillResult(
      productGroupId: productGroupId,
      categoryId: _nullableText(decoded['categoryId']),
      suggestedCategoryIds: _stringList(
        decoded['suggestedCategoryIds'],
        maximumLength: 3,
      ),
      size: _nullableText(decoded['size'], maximumLength: 20),
      brand: _nullableText(decoded['brand'], maximumLength: 40),
      rawBrand: _nullableText(decoded['rawBrand'], maximumLength: 40),
      rawSize: _nullableText(decoded['rawSize'], maximumLength: 20),
      productType: _nullableText(decoded['productType'], maximumLength: 40),
      gender: _parseGender(decoded['gender']),
      primaryColor: _nullableText(decoded['primaryColor'], maximumLength: 20),
      material: _nullableText(decoded['material'], maximumLength: 40),
      recommendedSize: _nullableText(
        decoded['recommendedSize'],
        maximumLength: 30,
      ),
      detectedCondition: _parseCondition(decoded['condition']),
      features: _stringList(decoded['features'], maximumLength: 3),
      defects: _stringList(decoded['defects'], maximumLength: 3),
      confidence: confidence.toDouble(),
      reviewReason: _nullableText(decoded['reviewReason'], maximumLength: 120),
      fieldConfidences: _confidenceMap(decoded['fieldConfidences']),
      photoRoles: _photoRoles(decoded['photoRoles'], expectedPhotoCount),
    );
  }

  static String? _nullableText(Object? value, {int maximumLength = 40}) {
    if (value == null) return null;
    final text = value.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return null;
    if (text.length > maximumLength) {
      throw const FormatException('text too long');
    }
    return text;
  }

  static List<String> _stringList(Object? value, {required int maximumLength}) {
    if (value is! List || value.length > maximumLength) {
      throw const FormatException('invalid list');
    }
    return List<String>.unmodifiable(
      value.map((entry) {
        final text = entry.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
        if (text.isEmpty || text.length > 40) {
          throw const FormatException('invalid list entry');
        }
        return text;
      }),
    );
  }

  static ProductDetectedCondition _parseCondition(Object? value) {
    return switch (value?.toString()) {
      'near_unused' => ProductDetectedCondition.nearUnused,
      'good' => ProductDetectedCondition.good,
      'light_wear' => ProductDetectedCondition.lightWear,
      'normal_wear' => ProductDetectedCondition.normalWear,
      'defect' => ProductDetectedCondition.defect,
      'review' => ProductDetectedCondition.review,
      _ => throw const FormatException('invalid condition'),
    };
  }

  static ProductDetectedGender _parseGender(Object? value) {
    return switch (value?.toString()) {
      'female' => ProductDetectedGender.female,
      'male' => ProductDetectedGender.male,
      'unisex' => ProductDetectedGender.unisex,
      'review' => ProductDetectedGender.review,
      _ => throw const FormatException('invalid gender'),
    };
  }

  static Map<String, double> _confidenceMap(Object? value) {
    const requiredKeys = <String>{
      'brand',
      'productType',
      'gender',
      'category',
      'rawSize',
      'normalizedSize',
      'recommendedSize',
      'color',
    };
    if (value is! Map ||
        !value.keys
            .map((key) => key.toString())
            .toSet()
            .containsAll(requiredKeys)) {
      throw const FormatException('invalid field confidences');
    }
    final result = <String, double>{};
    for (final key in requiredKeys) {
      final raw = value[key];
      if (raw is! num ||
          !raw.toDouble().isFinite ||
          raw.toDouble() < 0 ||
          raw.toDouble() > 1) {
        throw const FormatException('invalid field confidence');
      }
      result[key] = raw.toDouble();
    }
    return Map<String, double>.unmodifiable(result);
  }

  static List<String> _photoRoles(Object? value, int expectedPhotoCount) {
    const allowed = <String>{
      'fullGarment',
      'brandLabel',
      'sizeLabel',
      'careLabel',
      'defect',
      'unknown',
    };
    if (value is! List || value.length != expectedPhotoCount) {
      throw const FormatException('invalid photo roles');
    }
    final roles = value.map((entry) => entry.toString()).toList();
    if (roles.any((role) => !allowed.contains(role))) {
      throw const FormatException('invalid photo role');
    }
    return List<String>.unmodifiable(roles);
  }

  static String _outputText(Map<dynamic, dynamic> response) {
    final output = response['output'];
    if (output is! List) throw const FormatException('output missing');
    for (final item in output) {
      if (item is! Map || item['type'] != 'message') continue;
      final content = item['content'];
      if (content is! List) continue;
      for (final part in content) {
        if (part is Map &&
            part['type'] == 'output_text' &&
            part['text'] is String) {
          return part['text'] as String;
        }
      }
    }
    throw const FormatException('output_text missing');
  }

  void _validateEndpoint() {
    final loopback =
        allowInsecureLoopbackForTests &&
        endpoint.scheme == 'http' &&
        (endpoint.host == 'localhost' || endpoint.host == '127.0.0.1');
    if (loopback) return;
    if (endpoint.scheme != 'https' ||
        endpoint.host != 'api.openai.com' ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.fragment.isNotEmpty) {
      throw const ProductAutoFillException('상품 자동 입력 요청 주소가 올바르지 않습니다.');
    }
  }
}

final class ProductAutoFillException implements Exception {
  const ProductAutoFillException(this.message);

  final String message;

  @override
  String toString() => message;
}
