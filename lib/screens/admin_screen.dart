library admin_screen;

import 'dart:io';

import 'package:flutter/material.dart';

import '../models/product_repository.dart';
import '../models/product_draft.dart';
import '../services/openai_credential_store.dart';

part 'admin/widgets/admin_search_field.part.dart';
part 'admin/widgets/admin_cache_panel.part.dart';
part 'admin/widgets/admin_backup_panel.part.dart';
part 'admin/widgets/cache_details.part.dart';
part 'admin/widgets/admin_message.part.dart';
part 'admin/widgets/openai_credential_panel.part.dart';

class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key, required this.repository});

  final ProductRepository repository;

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  final _searchController = TextEditingController();
  final _openAiKeyController = TextEditingController();
  final _credentialStore = WindowsDpapiOpenAiCredentialStore();
  late Future<List<Map<String, Object?>>> _cachesFuture;
  late Future<List<File>> _backupFilesFuture;
  late Future<bool> _credentialConfiguredFuture;
  var _busy = false;
  var _credentialBusy = false;
  var _credentialObscured = true;

  @override
  void initState() {
    super.initState();
    _cachesFuture = widget.repository.getAllCaches();
    _backupFilesFuture = widget.repository.listBackupFiles();
    _credentialConfiguredFuture = _credentialStore.isConfigured();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _openAiKeyController.dispose();
    super.dispose();
  }

  void _reloadCredentialStatus() {
    if (!mounted) return;
    setState(() {
      _credentialConfiguredFuture = _credentialStore.isConfigured();
    });
  }

  Future<void> _saveOpenAiCredential() async {
    if (_credentialBusy) return;
    setState(() => _credentialBusy = true);
    try {
      await _credentialStore.write(_openAiKeyController.text);
      final stored = await _credentialStore.read();
      if (stored == null) {
        throw const OpenAiCredentialException('저장된 OpenAI 키를 확인하지 못했습니다.');
      }
      _openAiKeyController.clear();
      _reloadCredentialStatus();
      _showMessage('이 PC의 OpenAI API 키를 안전하게 저장했습니다.');
    } on OpenAiCredentialException catch (error) {
      _showMessage(error.message);
    } finally {
      if (mounted) setState(() => _credentialBusy = false);
    }
  }

  Future<void> _deleteOpenAiCredential() async {
    if (_credentialBusy) return;
    final confirmed = await _confirm(
      title: 'OpenAI 키 삭제',
      message: '이 PC에 저장된 OpenAI API 키를 삭제할까요? 상품 분석은 새 키를 등록할 때까지 중지됩니다.',
    );
    if (!confirmed || !mounted) return;
    setState(() => _credentialBusy = true);
    try {
      await _credentialStore.delete();
      _openAiKeyController.clear();
      _reloadCredentialStatus();
      _showMessage('이 PC의 OpenAI API 키를 삭제했습니다.');
    } on OpenAiCredentialException catch (error) {
      _showMessage(error.message);
    } finally {
      if (mounted) setState(() => _credentialBusy = false);
    }
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _cachesFuture = widget.repository.getAllCaches(
        keyword: _searchController.text,
      );
    });
  }

  void _reloadBackups() {
    if (!mounted) return;
    setState(() {
      _backupFilesFuture = widget.repository.listBackupFiles();
    });
  }

  void _reloadAfterRestore() {
    if (!mounted) return;
    setState(() {
      _cachesFuture = widget.repository.getAllCaches(
        keyword: _searchController.text,
      );
      _backupFilesFuture = widget.repository.listBackupFiles();
    });
  }

  Future<bool> _confirm({
    required String title,
    required String message,
  }) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('확인'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _deleteOldCaches() async {
    final confirmed = await _confirm(
      title: '30일 경과 데이터 삭제',
      message: '저장된 지 30일이 지난 가격 캐시를 모두 삭제할까요?',
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    try {
      final deleted = await widget.repository.deleteOldCaches(30);
      if (!mounted) return;
      _showMessage('$deleted개의 오래된 캐시를 삭제했습니다.');
      _reload();
    } catch (error) {
      if (!mounted) return;
      _showMessage('오래된 캐시 삭제 실패: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearAllCaches() async {
    final confirmed = await _confirm(
      title: '전체 캐시 초기화',
      message: '저장된 가격 캐시를 모두 삭제할까요? 이 작업은 되돌릴 수 없습니다.',
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    try {
      final deleted = await widget.repository.clearAllCaches();
      if (!mounted) return;
      _showMessage('$deleted개의 캐시를 초기화했습니다.');
      _reload();
    } catch (error) {
      if (!mounted) return;
      _showMessage('전체 캐시 초기화 실패: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteCache(int id) async {
    setState(() => _busy = true);
    try {
      final deleted = await widget.repository.deleteCacheById(id);
      if (!mounted) return;
      _showMessage(deleted == 0 ? '이미 삭제된 캐시입니다.' : '캐시를 삭제했습니다.');
      _reload();
    } catch (error) {
      if (!mounted) return;
      _showMessage('캐시 삭제 실패: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup(File backupFile) async {
    final confirmed = await _confirm(
      title: '백업본 복구',
      message: '이 백업본으로 복구하시겠습니까? 현재 데이터는 24시간 동안 임시 복구 파일로 보관됩니다.',
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    try {
      await widget.repository.restoreFromBackup(backupFile.path);
      if (!mounted) return;
      _reloadAfterRestore();
      _showMessage('백업본으로 복구했습니다.');
    } catch (error) {
      if (!mounted) return;
      _showMessage('백업본 복구 실패: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _undoRestore() async {
    setState(() => _busy = true);
    try {
      await widget.repository.undoRestore();
      if (!mounted) return;
      _reloadAfterRestore();
      _showMessage('마지막 복구 전 상태로 되돌렸습니다.');
    } catch (error) {
      if (!mounted) return;
      _showMessage('되돌리기 실패: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openTrash() async {
    var trashFuture = widget.repository.listTrash();
    var restoringId = '';
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820, maxHeight: 620),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.delete_outline),
                      const SizedBox(width: 8),
                      Text(
                        '상품 휴지통',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: '닫기',
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const Text('복원하면 원래 가게의 작업 목록으로 돌아갑니다.'),
                  const SizedBox(height: 12),
                  Expanded(
                    child: FutureBuilder<List<ProductDraft>>(
                      future: trashFuture,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }
                        if (snapshot.hasError) {
                          return Center(
                            child: Text('휴지통을 불러오지 못했습니다: ${snapshot.error}'),
                          );
                        }
                        final products =
                            snapshot.data ?? const <ProductDraft>[];
                        if (products.isEmpty) {
                          return const Center(child: Text('휴지통이 비어 있습니다.'));
                        }
                        return ListView.separated(
                          itemCount: products.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final product = products[index];
                            final title = product.title.trim().isNotEmpty
                                ? product.title.trim()
                                : product.itemName.trim().isNotEmpty
                                ? product.itemName.trim()
                                : '이름 없는 상품';
                            return ListTile(
                              minVerticalPadding: 10,
                              leading: const Icon(Icons.inventory_2_outlined),
                              title: Text(title),
                              subtitle: Text(
                                '${product.shopMode.label} · 사진 ${product.imagePaths.length}장',
                              ),
                              trailing: SizedBox(
                                height: 44,
                                child: OutlinedButton.icon(
                                  onPressed: restoringId.isNotEmpty
                                      ? null
                                      : () async {
                                          setDialogState(
                                            () => restoringId = product.id,
                                          );
                                          try {
                                            await widget.repository
                                                .restoreFromTrash(product.id);
                                            trashFuture = widget.repository
                                                .listTrash();
                                          } finally {
                                            if (dialogContext.mounted) {
                                              setDialogState(
                                                () => restoringId = '',
                                              );
                                            }
                                          }
                                        },
                                  icon: restoringId == product.id
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.restore),
                                  label: const Text('복원'),
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('관리자 모드 (Cache Admin)'),
        actions: [
          IconButton(
            tooltip: '상품 휴지통',
            onPressed: _busy ? null : _openTrash,
            icon: const Icon(Icons.delete_outline),
          ),
          IconButton(
            tooltip: '30일 경과 데이터 삭제',
            onPressed: _busy ? null : _deleteOldCaches,
            icon: const Icon(Icons.auto_delete_outlined),
          ),
          IconButton(
            tooltip: '전체 초기화',
            onPressed: _busy ? null : _clearAllCaches,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          _OpenAiCredentialPanel(
            configuredFuture: _credentialConfiguredFuture,
            controller: _openAiKeyController,
            busy: _credentialBusy,
            obscured: _credentialObscured,
            onToggleObscured: () =>
                setState(() => _credentialObscured = !_credentialObscured),
            onSave: _saveOpenAiCredential,
            onDelete: _deleteOpenAiCredential,
          ),
          const Divider(height: 1),
          _AdminSearchField(
            searchController: _searchController,
            onChanged: (_) => _reload(),
            onClear: () {
              _searchController.clear();
              _reload();
            },
          ),
          Expanded(
            flex: 3,
            child: _AdminCachePanel(
              cachesFuture: _cachesFuture,
              busy: _busy,
              onReload: _reload,
              onDeleteCache: _deleteCache,
            ),
          ),
          const Divider(height: 1),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Row(
              children: [
                Icon(Icons.restore_outlined),
                SizedBox(width: 8),
                Text(
                  '복구(Restore) 관리',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: _AdminBackupPanel(
              backupFilesFuture: _backupFilesFuture,
              busy: _busy,
              onReloadBackups: _reloadBackups,
              onRestoreBackup: _restoreBackup,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: _busy ? null : _undoRestore,
                icon: const Icon(Icons.undo),
                label: const Text('실수했어요! 마지막 상태로 되돌리기(Undo)'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
