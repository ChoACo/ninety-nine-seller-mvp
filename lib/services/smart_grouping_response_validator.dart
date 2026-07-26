import 'dart:convert';

import '../models/smart_grouping.dart';

final class SmartGroupingResponseValidator {
  const SmartGroupingResponseValidator();

  SmartApiResult validate(
    Object? decoded, {
    required Set<String> expectedBoundaryIds,
    required int inputTokens,
    required int outputTokens,
  }) {
    if (decoded is! Map ||
        decoded.length != 2 ||
        decoded['schemaVersion'] != 1 ||
        decoded.keys.toSet().difference({
          'schemaVersion',
          'boundaries',
        }).isNotEmpty) {
      throw const FormatException('분류 응답의 최상위 형식이 올바르지 않습니다.');
    }
    final rawDecisions = decoded['boundaries'];
    if (rawDecisions is! List ||
        rawDecisions.length != expectedBoundaryIds.length) {
      throw const FormatException('분류 응답의 경계 수가 요청과 다릅니다.');
    }
    final decisions = <SmartBoundaryDecision>[];
    final seen = <String>{};
    for (final raw in rawDecisions) {
      if (raw is! Map ||
          raw.keys.toSet().difference({
            'boundaryId',
            'decision',
            'confidence',
            'reasonCode',
          }).isNotEmpty ||
          raw.length != 4) {
        throw const FormatException('분류 경계 응답에 허용되지 않은 필드가 있습니다.');
      }
      final id = raw['boundaryId'];
      final confidence = raw['confidence'];
      final reason = raw['reasonCode'];
      final decision = switch (raw['decision']) {
        'same_product' => BoundaryDecision.same,
        'new_product' => BoundaryDecision.newProduct,
        'uncertain' => BoundaryDecision.uncertain,
        _ => null,
      };
      const reasonCodes = {
        'SAME_GARMENT_DIFFERENT_VIEW',
        'SAME_GARMENT_TAG_OR_LABEL',
        'SAME_GARMENT_DEFECT_PHOTO',
        'NEW_OVERVIEW_DIFFERENT_GARMENT',
        'VISUAL_FEATURE_CHANGE',
        'INSUFFICIENT_VISUAL_EVIDENCE',
      };
      if (id is! String ||
          !expectedBoundaryIds.contains(id) ||
          !seen.add(id) ||
          decision == null ||
          confidence is! num ||
          confidence < 0 ||
          confidence > 1 ||
          reason is! String ||
          !reasonCodes.contains(reason)) {
        throw const FormatException('분류 경계 응답 값이 올바르지 않습니다.');
      }
      decisions.add(
        SmartBoundaryDecision(
          boundaryId: id,
          decision: decision,
          confidence: confidence.toDouble(),
          reason: reason,
        ),
      );
    }
    return SmartApiResult(
      decisions: List.unmodifiable(decisions),
      inputTokens: inputTokens,
      outputTokens: outputTokens,
    );
  }

  SmartApiResult validateJson(
    String value, {
    required Set<String> expectedBoundaryIds,
    required int inputTokens,
    required int outputTokens,
  }) {
    return validate(
      jsonDecode(value),
      expectedBoundaryIds: expectedBoundaryIds,
      inputTokens: inputTokens,
      outputTokens: outputTokens,
    );
  }
}
