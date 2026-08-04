// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:io';

import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../config/openrouter_ai_config.dart';
import '../models/ai_pipeline_metrics.dart';
import '../services/app_update_service.dart';
import '../services/legacy_credential_cleanup_service.dart';
import '../services/openrouter/api_quota_monitor.dart';
import '../services/openrouter/openrouter_connection_service.dart';
import '../services/openrouter/openrouter_credential_store.dart';
import '../widgets/api_status_widget.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.openRouterCredentialStore,
    this.openRouterConnectionTester,
    this.apiQuotaMonitor,
    this.updateService,
    this.legacyCredentialCleaner,
    this.exitForUpdate,
    this.checkForUpdatesOnStart = true,
  });

  final OpenRouterCredentialStore? openRouterCredentialStore;
  final OpenRouterConnectionTester? openRouterConnectionTester;
  final ApiQuotaMonitor? apiQuotaMonitor;
  final AppUpdateService? updateService;
  final LegacyCredentialCleaner? legacyCredentialCleaner;
  final VoidCallback? exitForUpdate;
  final bool checkForUpdatesOnStart;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final TextEditingController _openRouterKeyController = TextEditingController();
  late final OpenRouterCredentialStore _openRouterCredentialStore;
  late final OpenRouterConnectionTester _openRouterConnectionTester;
  late final LegacyCredentialCleaner _legacyCredentialCleaner;
  late final AppUpdateService _updateService;
  late Future<OpenRouterCredentialMetadata> _openRouterCredentialMetadata;
  late Future<LegacyCredentialSnapshot> _legacyCredentialSnapshot;
  AppUpdateManifest? _availableUpdate;
  String _updateStatus = '업데이트를 확인하지 않았습니다.';
  bool _credentialBusy = false;
  bool _legacyBusy = false;
  bool _updateBusy = false;

  @override
  void initState() {
    super.initState();
    _openRouterCredentialStore =
        widget.openRouterCredentialStore ??
        WindowsDpapiOpenRouterCredentialStore();
    _openRouterConnectionTester =
        widget.openRouterConnectionTester ?? defaultOpenRouterConnectionTester();
    _legacyCredentialCleaner =
        widget.legacyCredentialCleaner ?? DefaultLegacyCredentialCleaner();
    _legacyCredentialSnapshot = _legacyCredentialCleaner.snapshot();
    _updateService = widget.updateService ?? AppConfig.createUpdateService();
    _openRouterCredentialMetadata = _openRouterCredentialStore.metadata();
    if (widget.checkForUpdatesOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _checkForUpdate(automatic: true);
      });
    }
  }

  @override
  void dispose() {
    _openRouterKeyController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(redactSensitiveText(message))));
  }

  void _reloadCredentialMetadata() {
    if (!mounted) return;
    setState(() {
      _openRouterCredentialMetadata = _openRouterCredentialStore.metadata();
    });
  }

  Future<void> _saveOpenRouterCredential() async {
    if (_credentialBusy) return;
    setState(() => _credentialBusy = true);
    try {
      await _openRouterCredentialStore.write(_openRouterKeyController.text);
      _openRouterKeyController.clear();
      _reloadCredentialMetadata();
      _showMessage('OpenRouter 마스터 키를 Windows 보안 저장소에 저장했습니다.');
    } on OpenRouterCredentialException catch (error) {
      _showMessage(error.message);
    } finally {
      if (mounted) setState(() => _credentialBusy = false);
    }
  }

  Future<void> _deleteOpenRouterCredential() async {
    if (_credentialBusy) return;
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('OpenRouter 마스터 키 삭제'),
            content: const Text('이 Windows 사용자 계정에 저장된 키를 삭제할까요?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('삭제'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    setState(() => _credentialBusy = true);
    try {
      await _openRouterCredentialStore.delete();
      _openRouterKeyController.clear();
      _reloadCredentialMetadata();
      _showMessage('저장된 OpenRouter 마스터 키를 삭제했습니다.');
    } on OpenRouterCredentialException catch (error) {
      _showMessage(error.message);
    } finally {
      if (mounted) setState(() => _credentialBusy = false);
    }
  }

  Future<void> _testOpenRouterConnection() async {
    if (_credentialBusy) return;
    setState(() => _credentialBusy = true);
    try {
      final typed = _openRouterKeyController.text.trim();
      final String key;
      if (typed.isNotEmpty) {
        key = validateOpenRouterApiKey(typed);
      } else {
        final saved = await _openRouterCredentialStore.read();
        if (saved == null || saved.trim().isEmpty) {
          throw const OpenRouterCredentialException('저장된 OpenRouter 키가 없습니다.');
        }
        key = saved;
      }
      final result = await _openRouterConnectionTester(key);
      final monitor = widget.apiQuotaMonitor ?? ApiQuotaMonitor.instance;
      if (result.succeeded || result.rateLimit.limitRequests != null) {
        monitor.update(result.rateLimit);
      }
      if (result.succeeded || result.credit.hasCreditInfo) {
        monitor.updateCredit(result.credit);
      }
      await _openRouterCredentialStore.recordConnectionResult(
        succeeded: result.succeeded,
        message: result.summary ?? result.error ?? 'OpenRouter 연결 확인',
      );
      _reloadCredentialMetadata();
      if (result.succeeded) {
        _showMessage(
          '연결 성공! ${result.summary ?? '잔여 한도 확인 불가'}',
        );
      } else {
        _showMessage('연결 실패: ${result.error ?? '알 수 없는 오류'}');
      }
    } on OpenRouterCredentialException catch (error) {
      _showMessage(error.message);
    } finally {
      _reloadCredentialMetadata();
      if (mounted) setState(() => _credentialBusy = false);
    }
  }

  void _reloadLegacyCredentialSnapshot() {
    if (!mounted) return;
    setState(() {
      _legacyCredentialSnapshot = _legacyCredentialCleaner.snapshot();
    });
  }

  Future<void> _deleteLegacyCredentials() async {
    if (_legacyBusy) return;
    final snapshot = await _legacyCredentialSnapshot;
    if (!mounted) return;
    if (snapshot.isEmpty) {
      _showMessage('삭제할 레거시 AI 키가 없습니다.');
      return;
    }
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('레거시 AI 키 삭제'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '과거에 사용하던 Gemini/OpenAI 키를 삭제합니다. '
                  '현재 사용 중인 OpenRouter 키는 삭제되지 않습니다.',
                ),
                if (snapshot.localFiles.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('로컬 파일:', style: TextStyle(fontWeight: FontWeight.bold)),
                  for (final name in snapshot.localFiles) Text(name),
                ],
                if (snapshot.environmentNames.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('환경변수:', style: TextStyle(fontWeight: FontWeight.bold)),
                  for (final name in snapshot.environmentNames) Text(name),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('삭제'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    setState(() => _legacyBusy = true);
    try {
      final result = await _legacyCredentialCleaner.deleteAll();
      _reloadLegacyCredentialSnapshot();
      final removed = <String>[
        ...result.deletedLocalFiles,
        ...result.deletedEnvironmentNames,
      ];
      if (removed.isEmpty && result.errors.isEmpty) {
        _showMessage('삭제할 레거시 AI 키가 없습니다.');
      } else if (removed.isEmpty) {
        _showMessage('레거시 AI 키 삭제에 실패했습니다.');
      } else {
        _showMessage('레거시 AI 키 ${removed.length}개를 삭제했습니다.');
      }
    } on LegacyCredentialCleanupException catch (error) {
      _showMessage(error.message);
    } finally {
      if (mounted) setState(() => _legacyBusy = false);
    }
  }

  Future<void> _checkForUpdate({bool automatic = false}) async {
    if (_updateBusy) return;
    setState(() {
      _updateBusy = true;
      _updateStatus = '업데이트를 확인하고 있습니다…';
    });
    try {
      final result = await _updateService.checkForUpdate();
      if (!mounted) return;
      setState(() {
        _availableUpdate = result.updateAvailable ? result.manifest : null;
        _updateStatus = switch (result.status) {
          UpdateCheckStatus.notConfigured => '업데이트 서버가 설정되지 않았습니다.',
          UpdateCheckStatus.disabled => '자동 업데이트가 일시 중지되었습니다.',
          UpdateCheckStatus.upToDate => '현재 최신 버전입니다.',
          UpdateCheckStatus.updateAvailable =>
            '새 버전 ${result.manifest!.version.displayName}을 설치할 수 있습니다.',
        };
      });
    } on AppUpdateException catch (error) {
      if (!mounted) return;
      setState(() => _updateStatus = error.message);
      if (!automatic) _showMessage(error.message);
    } finally {
      if (mounted) setState(() => _updateBusy = false);
    }
  }

  Future<void> _installUpdate() async {
    final manifest = _availableUpdate;
    if (manifest == null || _updateBusy) return;
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('버전 ${manifest.version.displayName} 설치'),
            content: const Text(
              '설치 파일을 다운로드하고 서명·크기·SHA-256을 검증한 뒤 '
              '프로그램을 종료하여 업데이트합니다.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('다운로드 및 설치'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    setState(() {
      _updateBusy = true;
      _updateStatus = '업데이트를 안전하게 준비하고 있습니다…';
    });
    try {
      await _updateService.launchUpdater(manifest);
      (widget.exitForUpdate ?? () => exit(0))();
    } on AppUpdateException catch (error) {
      if (!mounted) return;
      setState(() => _updateStatus = error.message);
      _showMessage(error.message);
    } finally {
      if (mounted) setState(() => _updateBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('밴드용 판매기 설정')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              _buildAppHeader(context),
              const SizedBox(height: 20),
              _buildOpenRouterCredentialCard(context),
              const SizedBox(height: 16),
              _buildLegacyCredentialCard(context),
              const SizedBox(height: 16),
              _buildAiMetricsCard(context),
              const SizedBox(height: 16),
              _buildUpdateCard(context),
              const SizedBox(height: 16),
              _buildAppInfoCard(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAppHeader(BuildContext context) {
    return Row(
      children: [
        Image.asset(
          'assets/branding/app-icon.png',
          width: 64,
          height: 64,
          errorBuilder: (_, _, _) => const Icon(Icons.settings, size: 56),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppConfig.appName,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const Text('설정 및 안전한 자동 업데이트'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildOpenRouterCredentialCard(BuildContext context) {
    final quotaMonitor = widget.apiQuotaMonitor ?? ApiQuotaMonitor.instance;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '통합 AI 설정 (OpenRouter)',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              '하나의 마스터 키로 경계 판정, 상품 시각 팩트, 상품 자동 입력까지 '
              '전 단계를 처리합니다. 키는 Windows DPAPI로 암호화되어 저장되며 '
              'OpenRouter의 무료 모델에만 연결합니다.\n'
              '경계: ${OpenRouterAiConfig.boundaryModel}\n'
              '시각 팩트: ${OpenRouterAiConfig.visualFactModels.join(', ')}\n'
              '상품 입력: ${OpenRouterAiConfig.copywritingModel}',
            ),
            const SizedBox(height: 8),
            FutureBuilder<OpenRouterCredentialMetadata>(
              future: _openRouterCredentialMetadata,
              builder: (context, snapshot) {
                final metadata = snapshot.data;
                final configured = metadata?.configured == true;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      configured
                          ? 'OpenRouter 저장 상태: 저장됨'
                          : 'OpenRouter 저장 상태: 저장되지 않음',
                    ),
                    if (metadata?.connectionMessage != null)
                      Text('최근 연결 확인: ${metadata!.connectionMessage}'),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('openrouter-api-key-field'),
                      controller: _openRouterKeyController,
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: '새 OpenRouter 마스터 키',
                        helperText: '기존 키는 표시되지 않으며 저장 시 새 키로 교체됩니다.',
                      ),
                      onSubmitted: (_) => _saveOpenRouterCredential(),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton(
                          key: const Key('save-openrouter-api-key-button'),
                          onPressed: _credentialBusy
                              ? null
                              : _saveOpenRouterCredential,
                          child: Text(configured ? '키 교체' : '키 저장'),
                        ),
                        OutlinedButton(
                          key: const Key('test-openrouter-api-key-button'),
                          onPressed: _credentialBusy
                              ? null
                              : _testOpenRouterConnection,
                          child: const Text('연결 테스트 및 잔여 한도 확인'),
                        ),
                        TextButton(
                          key: const Key('delete-openrouter-api-key-button'),
                          onPressed: _credentialBusy || !configured
                              ? null
                              : _deleteOpenRouterCredential,
                          child: const Text('저장된 키 삭제'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ApiStatusWidget(quotaMonitor: quotaMonitor),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLegacyCredentialCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '레거시 AI 키 정리',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              '과거에 사용하던 Gemini/OpenAI 키(로컬 파일·환경변수)를 한 번에 '
              '삭제합니다. 현재 사용 중인 OpenRouter 키는 삭제되지 않습니다.',
            ),
            const SizedBox(height: 12),
            FutureBuilder<LegacyCredentialSnapshot>(
              future: _legacyCredentialSnapshot,
              builder: (context, snapshot) {
                final data = snapshot.data;
                if (data == null) {
                  return const Text('레거시 키를 확인하고 있습니다…');
                }
                if (data.isEmpty) {
                  return const Text(
                    '삭제할 레거시 Gemini/OpenAI 키가 없습니다.',
                    key: Key('legacy-cleanup-empty'),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '발견된 레거시 키 ${data.count}개',
                      key: const Key('legacy-cleanup-count'),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (data.localFiles.isNotEmpty)
                      Text('로컬 파일: ${data.localFiles.join(', ')}'),
                    if (data.environmentNames.isNotEmpty)
                      Text('환경변수: ${data.environmentNames.join(', ')}'),
                    const SizedBox(height: 8),
                    FilledButton.tonalIcon(
                      key: const Key('delete-legacy-keys-button'),
                      onPressed: _legacyBusy
                          ? null
                          : _deleteLegacyCredentials,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('레거시 키 삭제'),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAiMetricsCard(BuildContext context) {
    final metrics = AiPipelineMetricsRegistry.instance.snapshot();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '이번 실행 AI 사용 요약',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              'API 호출 ${metrics.apiRequests}회 · 캐시 적중 ${metrics.cacheHits}회 · 캐시 미스 ${metrics.cacheMisses}회',
            ),
            Text(
              'SingleFlight 합류 ${metrics.singleFlightJoins}회 · 실패 ${metrics.failures}회 · 재시도 ${metrics.retries}회',
            ),
            const Text('키·이미지·파일 경로·사용자 입력 원문은 기록하지 않습니다.'),
          ],
        ),
      ),
    );
  }

  Widget _buildUpdateCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('자동 업데이트', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text('현재 버전 ${AppConfig.displayVersion}'),
            Text(_updateStatus, key: const Key('update-status')),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const Key('check-update-button'),
                  onPressed: _updateBusy ? null : _checkForUpdate,
                  icon: const Icon(Icons.refresh),
                  label: const Text('업데이트 확인'),
                ),
                if (_availableUpdate != null)
                  FilledButton.icon(
                    key: const Key('install-update-button'),
                    onPressed: _updateBusy ? null : _installUpdate,
                    icon: const Icon(Icons.system_update_alt),
                    label: const Text('다운로드 및 설치'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAppInfoCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('앱 정보', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text('프로그램: ${AppConfig.displayName}'),
            const Text('실행 파일: ${AppConfig.executableName}'),
            const Text('설치 파일: ${AppConfig.installerFileName}'),
            const Text('사용자 데이터: %LOCALAPPDATA%\\NinetyNineSeller\\data'),
            const Text('로그: %LOCALAPPDATA%\\NinetyNineSeller\\logs'),
          ],
        ),
      ),
    );
  }
}
