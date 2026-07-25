part of '../../home_screen.dart';

class _BunjangRegistrationValues {
  const _BunjangRegistrationValues({
    required this.brand,
    required this.itemName,
    required this.category,
    required this.target,
    required this.color,
    required this.size,
    required this.price,
  });

  final String brand;
  final String itemName;
  final String category;
  final String target;
  final String color;
  final String size;
  final int price;
}

class _BunjangRegistrationDialog extends StatefulWidget {
  const _BunjangRegistrationDialog({required this.product});

  final ProductDraft product;

  @override
  State<_BunjangRegistrationDialog> createState() =>
      _BunjangRegistrationDialogState();
}

class _BunjangRegistrationDialogState
    extends State<_BunjangRegistrationDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _brandController;
  late final TextEditingController _itemController;
  late final TextEditingController _colorController;
  late final TextEditingController _sizeController;
  late final TextEditingController _priceController;
  late final Future<BunjangCategoryCatalog> _catalogFuture;
  BunjangCategoryCatalog? _catalog;
  String? _categoryId;
  late String _target;

  @override
  void initState() {
    super.initState();
    final product = widget.product;
    _brandController = TextEditingController(text: product.brand);
    _itemController = TextEditingController(text: product.itemName);
    _colorController = TextEditingController(text: product.color);
    _sizeController = TextEditingController(text: product.recommendedSize);
    _priceController = TextEditingController(
      text: product.price >= 3000 ? product.price.toString() : '',
    );
    _categoryId = RegExp(r'^\d{6,12}$').hasMatch(product.categorySmall.trim())
        ? product.categorySmall.trim()
        : null;
    _catalogFuture = const BunjangCategoryCatalogLoader()
        .loadVersionedCatalogFromAsset()
        .then((catalog) {
          _catalog = catalog;
          if (_categoryId != null &&
              catalog.categoryById(_categoryId!) == null) {
            _categoryId = null;
          }
          return catalog;
        });
    _target = const {'여성', '남성', '아동', '남녀공용'}.contains(product.target)
        ? product.target
        : '남녀공용';
  }

  @override
  void dispose() {
    _brandController.dispose();
    _itemController.dispose();
    _colorController.dispose();
    _sizeController.dispose();
    _priceController.dispose();
    super.dispose();
  }

  String? _required(String? value) {
    return value == null || value.trim().isEmpty ? '필수 입력 항목입니다.' : null;
  }

  String? _validatePrice(String? value) {
    final price = int.tryParse((value ?? '').replaceAll(',', '').trim());
    if (price == null) return '숫자로 가격을 입력해 주세요.';
    if (price < 3000) return '가격은 3,000원 이상이어야 합니다.';
    return null;
  }

  String? _validateSize(String? value) {
    final catalog = _catalog;
    final categoryId = _categoryId;
    if (catalog == null || categoryId == null) {
      return '템플릿 카테고리를 먼저 선택해 주세요.';
    }
    final size = value?.trim() ?? '';
    if (size.isEmpty) return '필수 입력 항목입니다.';
    final bindings = catalog
        .categoryById(categoryId)
        ?.optionBindingsForSize(size);
    if (bindings?.length != 1) {
      return '이 카테고리에서 해당 사이즈의 옵션 열을 하나로 결정할 수 없습니다.';
    }
    return null;
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final categoryId = _categoryId;
    if (categoryId == null) return;
    Navigator.of(context).pop(
      _BunjangRegistrationValues(
        brand: _brandController.text.trim(),
        itemName: _itemController.text.trim(),
        category: categoryId,
        target: _target,
        color: _colorController.text.trim(),
        size: _sizeController.text.trim(),
        price: int.parse(_priceController.text.replaceAll(',', '').trim()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('보류 상품 등록'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.product.reviewReason.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(widget.product.reviewReason),
                    ),
                  ),
                _field('브랜드', _brandController),
                _field('상품명', _itemController),
                FutureBuilder<BunjangCategoryCatalog>(
                  future: _catalogFuture,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Text('카테고리 템플릿을 확인하지 못했습니다: ${snapshot.error}');
                    }
                    final catalog = snapshot.data;
                    if (catalog == null) {
                      return const LinearProgressIndicator();
                    }
                    return DropdownButtonFormField<String>(
                      initialValue: _categoryId,
                      isExpanded: true,
                      menuMaxHeight: 420,
                      decoration: const InputDecoration(
                        labelText: '번개장터 카테고리 ID (템플릿 기준)',
                        helperText: '임의 상의/하의 fallback 없이 실제 템플릿 ID만 선택합니다.',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) =>
                          value == null ? '카테고리를 선택해 주세요.' : null,
                      items: catalog.categories
                          .map(
                            (category) => DropdownMenuItem<String>(
                              value: category.categoryId,
                              child: Text(
                                '${category.categoryId} · '
                                '${category.optionBindings.map((binding) => binding.columnName).join('/')}',
                              ),
                            ),
                          )
                          .toList(growable: false),
                      onChanged: (value) {
                        setState(() {
                          _categoryId = value;
                          final category = value == null
                              ? null
                              : catalog.categoryById(value);
                          final currentSize = _sizeController.text.trim();
                          if (category == null ||
                              category
                                      .optionBindingsForSize(currentSize)
                                      .length !=
                                  1) {
                            _sizeController.clear();
                            _priceController.clear();
                          }
                        });
                      },
                    );
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _target,
                  decoration: const InputDecoration(
                    labelText: '성별/대상',
                    border: OutlineInputBorder(),
                  ),
                  items: const ['여성', '남성', '아동', '남녀공용']
                      .map(
                        (value) =>
                            DropdownMenuItem(value: value, child: Text(value)),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) setState(() => _target = value);
                  },
                ),
                const SizedBox(height: 10),
                _field('색상', _colorController),
                _field('사이즈', _sizeController, validator: _validateSize),
                _field(
                  '가격',
                  _priceController,
                  keyboardType: TextInputType.number,
                  validator: _validatePrice,
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(onPressed: _submit, child: const Text('등록 대기')),
      ],
    );
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    TextInputType? keyboardType,
    String? Function(String?)? validator,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextFormField(
        controller: controller,
        keyboardType: keyboardType,
        validator: validator ?? _required,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}
