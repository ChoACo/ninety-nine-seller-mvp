part of '../../home_screen.dart';

mixin _HomeErrorFormatting on _HomeStateBase {
  bool _isFatalBatchError(Object error) {
    final cause = error is AnalysisWorkflowException ? error.cause : error;
    if (cause is SellerAnalysisPausedException ||
        cause is SellerAiGatewayException) {
      return true;
    }
    final message = cause.toString();
    return cause is FileSystemException ||
        message.contains('SocketException') ||
        message.contains('Failed host') ||
        message.contains('databaseFactory') ||
        message.contains('sqflite');
  }

  String _friendlyAiError(Object error) {
    if (error is AnalysisWorkflowException) {
      final cause = error.cause;
      final message = cause.toString();
      if (message.contains('MissingPluginException') ||
          message.contains('databaseFactory not initialized') ||
          message.contains('sqflite')) {
        return 'AI 분석은 완료됐지만 상품 DB 저장에 실패했습니다. '
            'Windows SQLite 초기화를 확인해 주세요. (${error.stage})\n'
            '정확한 오류: ${_safeErrorText(cause)}';
      }
      if (cause is FormatException || message.contains('is not a subtype')) {
        return 'AI 응답 형식을 처리하지 못했습니다. '
            '응답 변환 로직을 확인해 주세요. (${error.stage})\n'
            '정확한 오류: ${_safeErrorText(cause)}';
      }
      if (cause is FileSystemException) {
        return '사진 파일을 저장하거나 읽지 못했습니다. '
            '파일 위치와 접근 권한을 확인해 주세요. (${error.stage})\n'
            '정확한 오류: ${_safeErrorText(cause)}';
      }
      return '${_friendlyAiError(cause)}\n실패 단계: ${error.stage}';
    }
    if (error is SellerAnalysisPausedException) {
      return error.status == WorkItemStatus.pausedCreditRequired
          ? 'OpenAI 크레딧 충전이 필요해 작업을 대기 상태로 보존했습니다. '
                '충전 후 같은 사진 묶음에서 작업 계속하기를 눌러 주세요.'
          : '${error.message} 같은 사진 묶음으로 계속하면 기존 작업에서 재개됩니다.';
    }
    if (error is SellerAiGatewayException) {
      return error.messageKo;
    }

    return 'AI 분석 실패: ${_safeErrorText(error)}';
  }

  @override
  String _seasonFailureMessage(Object error) {
    return _safeErrorText(error);
  }

  String _safeErrorText(Object error) {
    final redacted = error.toString().replaceAll(
      RegExp(r'sk-[A-Za-z0-9_-]{8,}'),
      'sk-***',
    );
    final normalized = redacted.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) return '원인을 알 수 없는 오류';
    return normalized.length <= 600
        ? normalized
        : '${normalized.substring(0, 600)}...';
  }
}
