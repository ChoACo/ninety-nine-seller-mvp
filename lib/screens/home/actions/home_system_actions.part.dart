part of '../../home_screen.dart';

mixin _HomeSystemActions on _HomeStateBase {
  Future<void> _openAdmin() async {
    if (_adminOpening || !mounted) return;
    _adminOpening = true;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => AdminScreen(repository: _repo)),
      );
    } finally {
      _adminOpening = false;
    }
  }

  @override
  Future<void> _ensureOpenAiCredentialConfigured() async {
    if (!Platform.isWindows || !mounted) return;
    try {
      if (await _openAiCredentialStore.isConfigured() || !mounted) return;
      final openSettings =
          await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('OpenAI API 키가 필요합니다'),
              content: const Text(
                '상품 사진 분석과 시세 검색을 사용하려면 이 PC에서 API 키를 한 번 등록해야 합니다. '
                '키는 Windows 계정으로 암호화되며 설치 파일에는 포함되지 않습니다.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('나중에'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('설정 열기'),
                ),
              ],
            ),
          ) ??
          false;
      if (openSettings && mounted) await _openAdmin();
    } on OpenAiCredentialException catch (error) {
      if (mounted) _showUpdateMessage(error.message);
    }
  }

  @override
  Future<void> _checkForUpdatesAtStartup() {
    return _checkForUpdate(manual: false);
  }

  Future<void> _checkForUpdate({required bool manual}) async {
    if (!Platform.isWindows || _updateChecking || _updateLaunching) return;
    setState(() => _updateChecking = true);
    try {
      final result = await _appUpdateService.checkForUpdate();
      if (!mounted) return;
      switch (result.status) {
        case UpdateCheckStatus.notConfigured:
          if (manual) {
            _showUpdateMessage('자동 업데이트 주소가 아직 설정되지 않았습니다.');
          }
          break;
        case UpdateCheckStatus.disabled:
          if (manual) {
            _showUpdateMessage('현재 업데이트 배포가 일시 중지되어 있습니다.');
          }
          break;
        case UpdateCheckStatus.upToDate:
          _availableUpdate = null;
          if (manual) {
            _showUpdateMessage(
              '현재 ${result.currentVersion.displayName} 버전이 최신입니다.',
            );
          }
          break;
        case UpdateCheckStatus.updateAvailable:
          final manifest = result.manifest!;
          _availableUpdate = manifest;
          await _showUpdateAvailableDialog(manifest);
          break;
      }
    } on AppUpdateException catch (error, stackTrace) {
      debugPrint('업데이트 확인 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (manual && mounted) _showUpdateMessage(error.message);
    } catch (error, stackTrace) {
      debugPrint('알 수 없는 업데이트 확인 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (manual && mounted) {
        _showUpdateMessage('업데이트 정보를 확인하지 못했습니다. 다시 시도해 주세요.');
      }
    } finally {
      if (mounted) setState(() => _updateChecking = false);
    }
  }

  Future<void> _confirmAndStartUpdate() async {
    if (_updateLaunching || _updateChecking) return;
    final manifest = _availableUpdate;
    if (manifest == null) {
      await _checkForUpdate(manual: true);
      return;
    }
    await _showUpdateAvailableDialog(manifest);
  }

  Future<void> _showUpdateAvailableDialog(AppUpdateManifest manifest) async {
    if (!mounted || _updateDialogOpen || _updateLaunching) return;
    _updateDialogOpen = true;
    final notes = manifest.releaseNotes.isEmpty
        ? '안정성과 기능이 개선된 새 버전입니다.'
        : manifest.releaseNotes;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text('새 버전 ${manifest.version.displayName}'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(
            child: Text(
              '현재 버전: ${_appUpdateService.currentVersion.displayName}\n'
              '새 버전: ${manifest.version.displayName}\n\n'
              '$notes\n\n'
              '설치 전 상품 데이터베이스를 백업하고, 다운로드 파일의 '
              '크기와 SHA-256을 확인합니다.',
            ),
          ),
        ),
        actions: [
          if (!manifest.mandatory)
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('나중에'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('업데이트 설치'),
          ),
        ],
      ),
    );
    _updateDialogOpen = false;
    if (confirmed != true || !mounted) return;

    if (_busy || _mainAnalysisBusy || _reanalysisBusy) {
      _showUpdateMessage('분석 또는 저장 작업이 끝난 뒤 업데이트해 주세요.');
      return;
    }
    if (_selectedImages.isNotEmpty || _imageGroups.isNotEmpty) {
      _showUpdateMessage('선택한 사진 작업을 완료하거나 초기화한 뒤 업데이트해 주세요.');
      return;
    }

    setState(() => _updateLaunching = true);
    try {
      await _repo.autoBackupDatabase();
      await _appUpdateService.launchUpdater(manifest);
      exit(0);
    } on AppUpdateException catch (error, stackTrace) {
      debugPrint('업데이트 실행 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } catch (error, stackTrace) {
      debugPrint('알 수 없는 업데이트 실행 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('업데이트를 시작하지 못했습니다. 다시 시도해 주세요.')),
        );
      }
    } finally {
      if (mounted) setState(() => _updateLaunching = false);
    }
  }

  void _showUpdateMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}
