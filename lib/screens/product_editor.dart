import 'package:flutter/material.dart';

import '../models/product_draft.dart';
import '../services/listing_text_service.dart';

class ProductEditor extends StatefulWidget {
  const ProductEditor({super.key, required this.product, required this.onSave});

  final ProductDraft product;
  final Future<void> Function(ProductDraft product, String reason) onSave;

  @override
  State<ProductEditor> createState() => _ProductEditorState();
}

class _ProductEditorState extends State<ProductEditor> {
  late final TextEditingController brand = TextEditingController(
    text: widget.product.brand,
  );
  late final TextEditingController itemName = TextEditingController(
    text: widget.product.itemName,
  );
  late final TextEditingController color = TextEditingController(
    text: widget.product.color,
  );
  late final TextEditingController labelSize = TextEditingController(
    text: widget.product.labelSize,
  );
  late final TextEditingController recommendedSize = TextEditingController(
    text: widget.product.recommendedSize,
  );
  late final TextEditingController material = TextEditingController(
    text: widget.product.material,
  );
  late final TextEditingController conditionScore = TextEditingController(
    text: widget.product.conditionScore.toString(),
  );
  late final TextEditingController defects = TextEditingController(
    text: widget.product.defects,
  );
  late final TextEditingController price = TextEditingController(
    text: widget.product.price.toString(),
  );
  late final TextEditingController description = TextEditingController(
    text: widget.product.description,
  );
  late final TextEditingController tags = TextEditingController(
    text: widget.product.tags.join(','),
  );
  late final TextEditingController categorySmall = TextEditingController(
    text: widget.product.categorySmall,
  );
  final TextEditingController changeReason = TextEditingController();
  late String target =
      const {'여성', '남성', '아동', '남녀공용'}.contains(widget.product.target)
      ? widget.product.target
      : '남녀공용';
  late bool reviewRequired = widget.product.reviewRequired;
  String? changeReasonError;

  @override
  void dispose() {
    brand.dispose();
    itemName.dispose();
    color.dispose();
    labelSize.dispose();
    recommendedSize.dispose();
    material.dispose();
    conditionScore.dispose();
    defects.dispose();
    price.dispose();
    description.dispose();
    tags.dispose();
    categorySmall.dispose();
    changeReason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('상품 수정', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 14),
          _field('브랜드', brand),
          _field('상품명', itemName),
          DropdownButtonFormField<String>(
            initialValue: target,
            decoration: const InputDecoration(
              labelText: '성별/대상',
              border: OutlineInputBorder(),
            ),
            items: const ['여성', '남성', '아동', '남녀공용']
                .map(
                  (value) => DropdownMenuItem<String>(
                    value: value,
                    child: Text(value),
                  ),
                )
                .toList(),
            onChanged: (value) {
              if (value != null) setState(() => target = value);
            },
          ),
          const SizedBox(height: 10),
          _field(
            widget.product.shopMode.name == 'bunjang'
                ? '번개장터 카테고리 ID'
                : '세부 카테고리',
            categorySmall,
          ),
          _field('색상', color),
          _field('표기 사이즈', labelSize),
          _field('추천 사이즈', recommendedSize),
          _field('소재', material),
          _field(
            '상태 점수 (0~10)',
            conditionScore,
            keyboardType: TextInputType.number,
          ),
          _field('하자/오염', defects, maxLines: 3),
          _field('가격', price, keyboardType: TextInputType.number),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('상품 분석 필요'),
            subtitle: widget.product.reviewReason.isEmpty
                ? null
                : Text(widget.product.reviewReason),
            value: reviewRequired,
            onChanged: (value) => setState(() => reviewRequired = value),
          ),
          _field('판매글', description, maxLines: 10),
          _field('태그 5개 (쉼표 구분)', tags),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TextField(
              controller: changeReason,
              minLines: 1,
              maxLines: 3,
              onChanged: (_) {
                if (changeReasonError != null) {
                  setState(() => changeReasonError = null);
                }
              },
              decoration: InputDecoration(
                labelText: '수정 사유 (필수)',
                hintText: '예: 브랜드 택 사진을 확대해 직접 확인',
                errorText: changeReasonError,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: () async {
                final reason = changeReason.text.trim();
                if (reason.isEmpty) {
                  setState(() => changeReasonError = '수정 사유를 입력해 주세요.');
                  return;
                }
                final updated = widget.product.copy();
                final previousCategory = widget.product.categorySmall.trim();
                final nextCategory = categorySmall.text.trim();
                updated.brand = brand.text.trim();
                updated.itemName = itemName.text.trim();
                updated.categorySmall = nextCategory;
                updated.target = target;
                updated.color = color.text.trim();
                updated.labelSize = labelSize.text.trim();
                updated.recommendedSize = recommendedSize.text.trim();
                updated.material = material.text.trim();
                updated.conditionScore =
                    (int.tryParse(conditionScore.text) ??
                            updated.conditionScore)
                        .clamp(0, 10);
                updated.defects = defects.text.trim();
                updated.price =
                    int.tryParse(price.text.replaceAll(',', '')) ??
                    updated.price;
                updated.reviewRequired = reviewRequired;
                if (!reviewRequired) updated.reviewReason = '';
                if (previousCategory != nextCategory) {
                  updated
                    ..recommendedSize = ''
                    ..price = 0
                    ..pricingSource = PricingSource.unknown
                    ..manualApproved = false
                    ..reviewRequired = true
                    ..reviewReason = {
                      if (updated.reviewReason.trim().isNotEmpty)
                        updated.reviewReason.trim(),
                      '카테고리 변경으로 사이즈와 가격 재검증이 필요합니다.',
                    }.join('\n');
                }
                updated.description = ListingTextService.withPrice(
                  description.text.trim(),
                  updated.price,
                  priceFailure: updated.priceFailureMessage,
                );
                updated.tags = tags.text
                    .split(',')
                    .map((tag) => tag.trim())
                    .where((tag) => tag.isNotEmpty)
                    .take(5)
                    .toList();
                await widget.onSave(updated, reason);
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('저장했습니다.')));
                }
              },
              icon: const Icon(Icons.save),
              label: const Text('저장'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    int maxLines = 1,
    TextInputType? keyboardType,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        keyboardType: keyboardType,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}
