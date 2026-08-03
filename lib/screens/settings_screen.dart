// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:io';

import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../config/hybrid_boundary_config.dart';
import '../config/product_visual_fact_config.dart';
import '../config/product_auto_fill_config.dart';
import '../config/ai_model_policy.dart';
import '../models/ai_pipeline_metrics.dart';
import '../services/app_update_service.dart';
import '../services/google_ai_connection_service.dart';
import '../services/openai_connection_service.dart';
import '../services/openai_credential_store.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.credentialStore,
    this.connectionChecker,
    this.googleCredentialStore,
    this.googleConnectionChecker,
    this.updateService,
    this.exitForUpdate,
    this.checkForUpdatesOnStart = true,
  });

  final OpenAiCredentialStore? credentialStore;
  final OpenAiConnectionChecker? connectionChecker;
  final GoogleAiCredentialStore? googleCredentialStore;
  final GoogleAiConnectionChecker? googleConnectionChecker;
  final AppUpdateService? updateService;
  final VoidCallback? exitForUpdate;
  final bool checkForUpdatesOnStart;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final TextEditingController _apiKeyController = TextEditingController();
  final TextEditingController _googleApiKeyController = TextEditingController();
  late final OpenAiCredentialStore _credentialStore;
  late final OpenAiConnectionChecker _connectionChecker;
  late final GoogleAiCredentialStore _googleCredentialStore;
  late final GoogleAiConnectionChecker _googleConnectionChecker;
  late final AppUpdateService _updateService;
  late Future<OpenAiCredentialMetadata> _credentialMetadata;
  late Future<GoogleAiCredentialMetadata> _googleCredentialMetadata;
  AppUpdateManifest? _availableUpdate;
  String _updateStatus = '업데이트를 확인하지 않았습니다.';
  bool _credentialBusy = false;
  bool _updateBusy = false;

  @override
  void initState() {
    super.initState();
    _credentialStore =
        widget.credentialStore ?? WindowsDpapiOpenAiCredentialStore();
    _connectionChecker = widget.connectionChecker ?? OpenAiConnectionService();
    _googleCredentialStore =
        widget.googleCredentialStore ?? WindowsDpapiGoogleAiCredentialStore();
    _googleConnectionChecker =
        widget.googleConnectionChecker ?? GoogleAiConnectionService();
    _updateService = widget.updateService ?? AppConfig.createUpdateService();
    _credentialMetadata = _credentialStore.metadata();
    _googleCredentialMetadata = _googleCredentialStore.metadata();
    if (widget.checkForUpdatesOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _checkForUpdate(automatic: true);
      });
    }
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    _googleApiKeyController.dispose();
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
      _credentialMetadata = _credentialStore.metadata();
      _googleCredentialMetadata = _googleCredentialStore.metadata();
    });
  }

  Future<void> _saveGoogleCredential() async {
    if (_credentialBusy) return;
    setState(() => _credentialBusy = true);
    try {
      await _googleCredentialStore.write(_googleApiKeyController.text);
      _googleApiKeyController.clear();
      _reloadCredentialMetadata();
      _showMessage('Google AI API 키를 Windows 보안 저장소에 저장했습니다.');
    } on OpenAiCredentialException catch (error) {
      _showMessage(error.message);
    } finally {
      if (mounted) setState(() => _credentialBusy = false);
    }
  }

  Future<void> _deleteGoogleCredential() async {
    if (_credentialBusy) return;
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Google AI API 키 삭제'),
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
      await _googleCredentialStore.delete();
      _googleApiKeyController.clear();
      _reloadCredentialMetadata();
      _showMessage('저장된 Google AI API 키를 삭제했습니다.');
    } on OpenAiCredentialException catch (error) {
      _showMessage(error.message);
    } finally {
      if (mounted) setState(() => _credentialBusy = false);
    }
  }

  Future<void> _testGoogleConnection() async {
    if (_credentialBusy) return;
    setState(() => _credentialBusy = true);
    try {
      final key = await _googleCredentialStore.read();
      if (key == null)
        throw const GoogleAiConnectionException('저장된 Google AI API 키가 없습니다.');
      final checker = _googleConnectionChecker;
      final String summary;
      if (checker is GoogleAiModelAvailabilityChecker) {
        summary =
            (await (checker as GoogleAiModelAvailabilityChecker).inspectModels(
              key,
            )).summary();
      } else {
        await checker.verify(key);
        summary = 'Google AI 연결 성공';
      }
      await _googleCredentialStore.recordConnectionResult(
        succeeded: true,
        message: summary,
      );
      _showMessage('Google AI 모델 확인 완료: $summary');
    } catch (error) {
      final safeMessage = redactSensitiveText(error);
      await _googleCredentialStore.recordConnectionResult(
        succeeded: false,
        message: safeMessage,
      );
      _showMessage('Google AI 연결 확인 실패: $safeMessage');
    } finally {
      _reloadCredentialMetadata();
      if (mounted) setState(() => _credentialBusy = false);
    }
  }

  Future<void> _saveCredential() async {
    if (_credentialBusy) return;
    setState(() => _credentialBusy = true);
    try {
      await _credentialStore.write(_apiKeyController.text);
      _apiKeyController.clear();
      _reloadCredentialMetadata();
      _showMessage('OpenAI API 키를 Windows 보안 저장소에 저장했습니다.');
    } on OpenAiCredentialException catch (error) {
      _showMessage(error.message);
    } finally {
      if (mounted) setState(() => _credentialBusy = false);
    }
  }

  Future<void> _deleteCredential() async {
    if (_credentialBusy) return;
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('OpenAI API 키 삭제'),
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
      await _credentialStore.delete();
      _apiKeyController.clear();
      _reloadCredentialMetadata();
      _showMessage('저장된 OpenAI API 키를 삭제했습니다.');
    } on OpenAiCredentialException catch (error) {
      _showMessage(error.message);
    } finally {
      if (mounted) setState(() => _credentialBusy = false);
    }
  }

  Future<void> _testConnection() async {
    if (_credentialBusy) return;
    setState(() => _credentialBusy = true);
    try {
      final key = await _credentialStore.read();
      if (key == null) {
        throw const OpenAiConnectionException('저장된 OpenAI API 키가 없습니다.');
      }
      final checker = _connectionChecker;
      final String summary;
      if (checker is OpenAiModelAvailabilityChecker) {
        summary =
            (await (checker as OpenAiModelAvailabilityChecker).inspectModels(
              key,
            )).summary();
      } else {
        await checker.verify(key);
        summary = 'OpenAI API 연결 성공';
      }
      await _credentialStore.recordConnectionResult(
        succeeded: true,
        message: summary,
      );
      _showMessage('OpenAI 모델 확인 완료: $summary');
    } catch (error) {
      final safeMessage = redactSensitiveText(error);
      await _credentialStore.recordConnectionResult(
        succeeded: false,
        message: safeMessage,
      );
      _showMessage('OpenAI 연결 확인 실패: $safeMessage');
    } finally {
      _reloadCredentialMetadata();
      if (mounted) setState(() => _credentialBusy = false);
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
              _buildCredentialCard(context),
              const SizedBox(height: 16),
              _buildGoogleCredentialCard(context),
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

  Widget _buildCredentialCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('OpenAI API 키', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              'Gemini가 추출한 텍스트 팩트를 바탕으로 상품 카테고리·사이즈·태그·설명 자동 입력을 구조화·카피라이팅하는 데만 사용합니다. '
              '사진 바이트는 OpenAI로 보내지 않으며 상품 가격 검색이나 가격 산정에는 사용하지 않습니다.\n'
              '상품 자동 입력 모델: ${ProductAutoFillConfig.model} '
              '(${AiModelPolicy.statusLabel(ProductAutoFillConfig.model)})',
            ),
            const SizedBox(height: 8),
            FutureBuilder<OpenAiCredentialMetadata>(
              future: _credentialMetadata,
              builder: (context, snapshot) {
                final metadata = snapshot.data;
                final configured = metadata?.configured == true;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(configured ? '저장 상태: 저장됨' : '저장 상태: 저장되지 않음'),
                    if (metadata?.connectionMessage != null)
                      Text('최근 연결 확인: ${metadata!.connectionMessage}'),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('openai-api-key-field'),
                      controller: _apiKeyController,
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: '새 API 키',
                        helperText: '기존 키는 표시되지 않으며 저장 시 새 키로 교체됩니다.',
                      ),
                      onSubmitted: (_) => _saveCredential(),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton(
                          key: const Key('save-api-key-button'),
                          onPressed: _credentialBusy ? null : _saveCredential,
                          child: Text(configured ? '키 교체' : '키 저장'),
                        ),
                        OutlinedButton(
                          key: const Key('test-api-key-button'),
                          onPressed: _credentialBusy || !configured
                              ? null
                              : _testConnection,
                          child: const Text('최소 연결 시험'),
                        ),
                        TextButton(
                          key: const Key('delete-api-key-button'),
                          onPressed: _credentialBusy || !configured
                              ? null
                              : _deleteCredential,
                          child: const Text('저장된 키 삭제'),
                        ),
                      ],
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

  Widget _buildGoogleCredentialCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Google AI API 키',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              '사진 경계 판정과 상품 시각 팩트 추출에만 사용합니다.\n'
              '경계: ${HybridBoundaryConfig.model} (${AiModelPolicy.statusLabel(HybridBoundaryConfig.model)})\n'
              '시각 팩트: ${ProductVisualFactConfig.model} (${AiModelPolicy.statusLabel(ProductVisualFactConfig.model)})\n'
              'Gemini는 사진을 처리하고 OpenAI에는 검증된 결과 텍스트만 전달합니다.',
            ),
            const SizedBox(height: 8),
            FutureBuilder<GoogleAiCredentialMetadata>(
              future: _googleCredentialMetadata,
              builder: (context, snapshot) {
                final metadata = snapshot.data;
                final configured = metadata?.configured == true;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      configured
                          ? 'Google AI 저장 상태: 저장됨'
                          : 'Google AI 저장 상태: 저장되지 않음',
                    ),
                    if (metadata?.connectionMessage != null)
                      Text('최근 연결 확인: ${metadata!.connectionMessage}'),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('google-ai-api-key-field'),
                      controller: _googleApiKeyController,
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: '새 Google AI API 키',
                        helperText: '기존 키는 표시되지 않으며 저장 시 새 키로 교체됩니다.',
                      ),
                      onSubmitted: (_) => _saveGoogleCredential(),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton(
                          key: const Key('save-google-ai-api-key-button'),
                          onPressed: _credentialBusy
                              ? null
                              : _saveGoogleCredential,
                          child: Text(configured ? '키 교체' : '키 저장'),
                        ),
                        OutlinedButton(
                          key: const Key('test-google-ai-api-key-button'),
                          onPressed: _credentialBusy || !configured
                              ? null
                              : _testGoogleConnection,
                          child: const Text('Gemini 최소 연결 시험'),
                        ),
                        TextButton(
                          key: const Key('delete-google-ai-api-key-button'),
                          onPressed: _credentialBusy || !configured
                              ? null
                              : _deleteGoogleCredential,
                          child: const Text('저장된 키 삭제'),
                        ),
                      ],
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
