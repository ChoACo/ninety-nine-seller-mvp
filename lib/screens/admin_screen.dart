library admin_screen;

import 'dart:io';

import 'package:flutter/material.dart';

import '../models/product_draft.dart';
import '../models/product_repository.dart';
import '../services/direct_openai_client.dart';
import '../services/openai_credential_store.dart';

part 'admin/widgets/admin_backup_panel.part.dart';
part 'admin/widgets/admin_message.part.dart';
part 'admin/widgets/openai_credential_panel.part.dart';

class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key, required this.repository});

  final ProductRepository repository;

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  final _openAiKeyController = TextEditingController();
  final OpenAiCredentialWriter _credentialStore =
      WindowsDpapiOpenAiCredentialStore();
  late Future<List<File>> _backupFilesFuture;
  late Future<OpenAiCredentialMetadata> _credentialMetadataFuture;
  var _busy = false;
  var _credentialBusy = false;

  @override
  void initState() {
    super.initState();
    _backupFilesFuture = widget.repository.listBackupFiles();
    _credentialMetadataFuture = _credentialStore.metadata();
  }

  @override
  void dispose() {
    _openAiKeyController.dispose();
    super.dispose();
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

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _reloadCredentialStatus() {
    if (!mounted) return;
    setState(() {
      _credentialMetadataFuture = _credentialStore.metadata();
    });
  }

  Future<void> _saveOpenAiCredential() async {
    if (_credentialBusy) return;
    setState(() => _credentialBusy = true);
    try {
      await _credentialStore.write(_openAiKeyController.text);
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
      message: '이 PC에 저장된 키를 삭제할까요? 새 키를 등록할 때까지 상품 분석이 중지됩니다.',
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

  Future<void> _testOpenAiCredential() async {
    if (_credentialBusy) return;
    setState(() => _credentialBusy = true);
    try {
      final client = await DirectOpenAiClient.fromCredentialStore();
      await client.verifyConnection();
      await _credentialStore.recordConnectionResult(
        succeeded: true,
        message: 'OpenAI API 연결 성공',
      );
      _showMessage('OpenAI API 연결을 확인했습니다.');
    } catch (error) {
      final safeError = redactSensitiveText(error);
      await _credentialStore.recordConnectionResult(
        succeeded: false,
        message: safeError,
      );
      _showMessage('OpenAI 연결 확인 실패: $safeError');
    } finally {
      _reloadCredentialStatus();
      if (mounted) setState(() => _credentialBusy = false);
    }
  }

  void _reloadBackups() {
    if (!mounted) return;
    setState(() {
      _backupFilesFuture = widget.repository.listBackupFiles();
    });
  }

  Future<void> _createBackup() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.repository.autoBackupDatabase();
      _reloadBackups();
      _showMessage('데이터 백업을 확인했습니다.');
    } catch (error) {
      _showMessage('백업 실패: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup(File backupFile) async {
    final confirmed = await _confirm(
      title: '백업 복구',
      message: '선택한 백업으로 복구할까요? 현재 데이터는 임시 복구 파일로 보관됩니다.',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.repository.restoreFromBackup(backupFile.path);
      _reloadBackups();
      _showMessage('백업을 복구했습니다.');
    } catch (error) {
      _showMessage('복구 실패: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _undoRestore() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.repository.undoRestore();
      _reloadBackups();
      _showMessage('마지막 복구 전 상태로 되돌렸습니다.');
    } catch (error) {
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
            constraints: const BoxConstraints(maxWidth: 760, maxHeight: 560),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Row(
                    children: [
                      Text(
                        '상품 휴지통',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const Spacer(),
                      IconButton(
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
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
                        return ListView.builder(
                          itemCount: products.length,
                          itemBuilder: (context, index) {
                            final product = products[index];
                            return ListTile(
                              leading: const Icon(Icons.inventory_2_outlined),
                              title: Text(
                                product.title.trim().isEmpty
                                    ? '이름 없는 상품'
                                    : product.title.trim(),
                              ),
                              subtitle: Text('${product.imagePaths.length}장'),
                              trailing: OutlinedButton.icon(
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
                                          _showMessage('상품을 복원했습니다.');
                                        } catch (error) {
                                          _showMessage('상품 복원 실패: $error');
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('설정'),
        actions: [
          IconButton(
            tooltip: '상품 휴지통',
            onPressed: _busy ? null : _openTrash,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_busy || _credentialBusy) const LinearProgressIndicator(),
          _OpenAiCredentialPanel(
            metadataFuture: _credentialMetadataFuture,
            controller: _openAiKeyController,
            busy: _credentialBusy,
            onSave: _saveOpenAiCredential,
            onDelete: _deleteOpenAiCredential,
            onTest: _testOpenAiCredential,
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Row(
              children: [
                const Icon(Icons.backup_outlined),
                const SizedBox(width: 8),
                Text(
                  '데이터 백업과 복구',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Spacer(),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _createBackup,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('지금 백업'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _undoRestore,
                  icon: const Icon(Icons.undo),
                  label: const Text('복구 되돌리기'),
                ),
              ],
            ),
          ),
          Expanded(
            child: _AdminBackupPanel(
              backupFilesFuture: _backupFilesFuture,
              busy: _busy,
              onReloadBackups: _reloadBackups,
              onRestoreBackup: _restoreBackup,
            ),
          ),
        ],
      ),
    );
  }
}
