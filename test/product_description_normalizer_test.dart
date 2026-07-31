import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/models/product_auto_fill.dart';
import 'package:ninety_nine_seller_mvp/services/product_description_normalizer.dart';

void main() {
  group('open-set brand resolution', () {
    test('normalizes a known label alias', () {
      final result = ProductDescriptionNormalizer.resolveBrand(
        brand: 'Stone Island',
        rawBrand: 'STONE ISLAND',
        modelConfidence: 0.98,
      );

      expect(result.displayName, '스톤아일랜드');
      expect(result.status, ProductBrandStatus.canonical);
      expect(result.evidence, ProductBrandEvidence.labelText);
      expect(result.needsReview, isFalse);
    });

    test('preserves a clear unknown label instead of discarding it', () {
      final result = ProductDescriptionNormalizer.resolveBrand(
        brand: null,
        rawBrand: 'eider',
        modelConfidence: 0.98,
      );

      expect(result.displayName, 'eider');
      expect(result.status, ProductBrandStatus.readableUnverified);
      expect(result.confidence, 0.89);
      expect(result.needsReview, isFalse);
    });

    test('does not auto-confirm a visual-only brand guess', () {
      final result = ProductDescriptionNormalizer.resolveBrand(
        brand: 'Polo Ralph Lauren',
        rawBrand: null,
        modelConfidence: 0.99,
      );

      expect(result.displayName, '폴로 랄프로렌');
      expect(result.status, ProductBrandStatus.visualOnly);
      expect(result.confidence, 0.69);
      expect(result.needsReview, isTrue);
    });

    test('keeps unknown and explicit unbranded states separate', () {
      final unknown = ProductDescriptionNormalizer.resolveBrand(
        brand: null,
        rawBrand: null,
        modelConfidence: 0.99,
      );
      final unbranded = ProductDescriptionNormalizer.resolveBrand(
        brand: '노브랜드',
        rawBrand: 'NO BRAND',
        modelConfidence: 0.95,
      );

      expect(unknown.status, ProductBrandStatus.unknown);
      expect(unknown.displayName, '브랜드 확인 필요');
      expect(unbranded.status, ProductBrandStatus.unbranded);
      expect(unbranded.displayName, '노브랜드');
      expect(unbranded.needsReview, isFalse);
    });

    test('known brand labels still require sufficient OCR confidence', () {
      final result = ProductDescriptionNormalizer.resolveBrand(
        brand: 'Stone Island',
        rawBrand: 'STONE ISLAND',
        modelConfidence: 0.41,
      );

      expect(result.status, ProductBrandStatus.canonical);
      expect(result.needsReview, isTrue);
    });

    test('conflicting normalized and raw brands are never auto-confirmed', () {
      final result = ProductDescriptionNormalizer.resolveBrand(
        brand: 'Stone Island',
        rawBrand: 'LACOSTE',
        modelConfidence: 0.99,
      );

      expect(result.displayName, 'LACOSTE');
      expect(result.status, ProductBrandStatus.conflicting);
      expect(result.confidence, 0.59);
      expect(result.needsReview, isTrue);
    });

    test('manufacturer and contact text cannot become an open-set brand', () {
      final result = ProductDescriptionNormalizer.resolveBrand(
        brand: null,
        rawBrand: '수입원 02-1234-5678',
        modelConfidence: 0.99,
      );

      expect(result.status, ProductBrandStatus.readableUnverified);
      expect(result.confidence, 0.59);
      expect(result.needsReview, isTrue);
    });
  });
}
