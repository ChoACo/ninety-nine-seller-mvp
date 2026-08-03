import '../models/product_auto_fill.dart';
import '../models/product_listing.dart';

enum ProductTextGenerationMode { alwaysGenerate, skipWhenAllCopyIsManual }

final class ProductTextGenerationPolicy {
  const ProductTextGenerationPolicy({
    this.mode = ProductTextGenerationMode.alwaysGenerate,
  });

  final ProductTextGenerationMode mode;

  bool shouldCallOpenAi(ProductListing product) => switch (mode) {
    ProductTextGenerationMode.alwaysGenerate => true,
    ProductTextGenerationMode.skipWhenAllCopyIsManual => !{
      ProductListingField.productName,
      ProductListingField.description,
      ProductListingField.tags,
    }.every(product.manuallyEditedFields.contains),
  };
}
