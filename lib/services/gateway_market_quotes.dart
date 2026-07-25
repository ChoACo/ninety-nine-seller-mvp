import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../pricing_v2/market_url_validator.dart';
import '../pricing_v2/pricing_models.dart';

final class GatewayMarketQuoteResult {
  GatewayMarketQuoteResult({
    required String serverJobId,
    required String model,
    required String promptVersion,
    required String serverConfigVersion,
    required this.schemaVersion,
    required Iterable<MarketObservation> observations,
    required this.rejectedObservationCount,
    required Iterable<String> verifiedSources,
    Map<String, Object?> usage = const <String, Object?>{},
  }) : serverJobId = _nonEmpty(serverJobId, 'jobId'),
       model = _nonEmpty(model, 'model'),
       promptVersion = _nonEmpty(promptVersion, 'promptVersion'),
       serverConfigVersion = _nonEmpty(
         serverConfigVersion,
         'serverConfigVersion',
       ),
       observations = List<MarketObservation>.unmodifiable(observations),
       verifiedSources = List<String>.unmodifiable(verifiedSources),
       usage = Map<String, Object?>.unmodifiable(usage) {
    if (schemaVersion != 1) {
      throw FormatException('Unsupported market schema: $schemaVersion');
    }
    if (rejectedObservationCount < 0) {
      throw const FormatException('rejectedObservationCount must be >= 0.');
    }
  }

  final String serverJobId;
  final String model;
  final String promptVersion;
  final String serverConfigVersion;
  final int schemaVersion;
  final List<MarketObservation> observations;
  final int rejectedObservationCount;
  final List<String> verifiedSources;
  final Map<String, Object?> usage;

  factory GatewayMarketQuoteResult.fromGatewayResponse(
    Map<String, Object?> response,
  ) {
    final serverJobId = _requiredString(response, 'jobId');
    final result = _requiredMap(response, 'result');
    if (_requiredString(result, 'kind') != 'marketQuotes') {
      throw const FormatException('Gateway result is not market quote data.');
    }
    final verifiedSources = _requiredList(result, 'verifiedSources')
        .map((value) => _stringValue(value, 'verifiedSources'))
        .toList(growable: false);
    final canonicalVerifiedSources = <String>{};
    for (final source in verifiedSources) {
      final validation = MarketUrlValidator.validate(source);
      if (validation.isValid) {
        canonicalVerifiedSources.add(validation.canonicalUrl!);
      }
    }
    final observations = _requiredList(result, 'observations')
        .map((value) {
          final observation = _mapValue(value, 'observations');
          return _observation(
            observation,
            canonicalVerifiedSources: canonicalVerifiedSources,
          );
        })
        .toList(growable: false);
    final usageValue = result['usage'];
    return GatewayMarketQuoteResult(
      serverJobId: serverJobId,
      model: _requiredString(result, 'model'),
      promptVersion: _requiredString(result, 'promptVersion'),
      serverConfigVersion: _requiredString(result, 'serverConfigVersion'),
      schemaVersion: _requiredInt(result, 'schemaVersion'),
      observations: observations,
      rejectedObservationCount: _requiredInt(
        result,
        'rejectedObservationCount',
      ),
      verifiedSources: verifiedSources,
      usage: usageValue == null
          ? const <String, Object?>{}
          : _mapValue(usageValue, 'usage'),
    );
  }
}

MarketObservation _observation(
  Map<String, Object?> value, {
  required Set<String> canonicalVerifiedSources,
}) {
  final source = _marketSource(_requiredString(value, 'marketplace'));
  final url = _requiredString(value, 'url');
  final validation = MarketUrlValidator.validate(url, expectedSource: source);
  final canonicalUrl = validation.canonicalUrl;
  final observedAt = _requiredDate(value, 'observed_at');
  final price = _nullableInt(value, 'price_krw') ?? 0;
  final shipping = _nullableInt(value, 'shipping_krw');
  final title = _requiredString(value, 'title');
  final listingStatus = _listingStatus(
    _requiredString(value, 'listing_status'),
  );
  final matchTier = _matchTier(_requiredString(value, 'match_tier'));
  final reason = _requiredString(value, 'reason');
  final idPayload = <String, Object?>{
    'marketplace': source.name,
    'url': canonicalUrl ?? url,
    'observedAt': observedAt.toUtc().toIso8601String(),
  };
  final observationId = sha256
      .convert(utf8.encode(jsonEncode(idPayload)))
      .toString();

  return MarketObservation(
    observationId: observationId,
    source: source,
    url: url,
    title: title,
    priceKrw: price,
    shippingFeeKrw: shipping,
    status: listingStatus,
    matchTier: matchTier,
    listedAt: _nullableDate(value, 'posted_at'),
    fetchedAt: observedAt,
    citationVerified:
        canonicalUrl != null && canonicalVerifiedSources.contains(canonicalUrl),
    brand: _nullableString(value, 'brand'),
    modelNumber: _nullableString(value, 'model_number'),
    itemType: _nullableString(value, 'item_type'),
    sourceReason: reason,
    conditionMatch: _conditionMatch(_nullableString(value, 'condition_match')),
    isBundle: _nullableBool(value, 'is_bundle') ?? false,
    isShippingOnly: _nullableBool(value, 'is_shipping_only') ?? false,
    isPriceNegotiable: _nullableBool(value, 'is_price_negotiable') ?? false,
    searchStage: _nullableInt(value, 'search_stage') ?? 1,
    overallMatchScore: _nullableDouble(value, 'overall_match_score'),
    brandMatchScore: _nullableDouble(value, 'brand_match_score'),
    categoryMatchScore: _nullableDouble(value, 'category_match_score'),
    modelMatchScore: _nullableDouble(value, 'model_match_score'),
    exclusionReason: _nullableString(value, 'exclusion_reason'),
  );
}

ConditionMatch _conditionMatch(String? value) => switch (value) {
  'same' => ConditionMatch.same,
  'nearby' => ConditionMatch.nearby,
  _ => ConditionMatch.unknown,
};

MarketSource _marketSource(String value) => switch (value) {
  'bunjang' => MarketSource.bunjang,
  'fruitsfamily' => MarketSource.fruitsFamily,
  'kream' => MarketSource.kream,
  'daangn' => MarketSource.daangn,
  _ => throw FormatException('Unsupported marketplace: $value'),
};

MarketListingStatus _listingStatus(String value) => switch (value) {
  'sold' => MarketListingStatus.sold,
  'reserved' => MarketListingStatus.reserved,
  'active' => MarketListingStatus.active,
  'unknown' => MarketListingStatus.unknown,
  _ => throw FormatException('Unsupported listing status: $value'),
};

MarketMatchTier _matchTier(String value) => switch (value) {
  'exact' => MarketMatchTier.exact,
  'similar' => MarketMatchTier.similar,
  'category' => MarketMatchTier.category,
  _ => throw FormatException('Unsupported match tier: $value'),
};

Map<String, Object?> _requiredMap(Map<String, Object?> value, String key) {
  if (!value.containsKey(key)) throw FormatException('Missing field: $key');
  return _mapValue(value[key], key);
}

Map<String, Object?> _mapValue(Object? value, String name) {
  if (value is! Map) throw FormatException('$name must be an object.');
  return Map<String, Object?>.from(value);
}

List<Object?> _requiredList(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result is! List) throw FormatException('$key must be an array.');
  return List<Object?>.from(result);
}

String _requiredString(Map<String, Object?> value, String key) =>
    _stringValue(value[key], key);

String _stringValue(Object? value, String name) {
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('$name must be a non-empty string.');
  }
  return value.trim();
}

String _nonEmpty(String value, String name) => _stringValue(value, name);

String? _nullableString(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result == null) return null;
  return _stringValue(result, key);
}

int _requiredInt(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result is! int) throw FormatException('$key must be an integer.');
  return result;
}

int? _nullableInt(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result == null) return null;
  if (result is! int) throw FormatException('$key must be an integer or null.');
  return result;
}

double? _nullableDouble(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result == null) return null;
  if (result is! num || !result.isFinite || result < 0 || result > 1) {
    throw FormatException('$key must be a number between 0 and 1 or null.');
  }
  return result.toDouble();
}

bool? _nullableBool(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result == null) return null;
  if (result is! bool) throw FormatException('$key must be a boolean or null.');
  return result;
}

DateTime _requiredDate(Map<String, Object?> value, String key) {
  final text = _requiredString(value, key);
  final parsed = DateTime.tryParse(text);
  if (parsed == null) throw FormatException('$key must be an ISO-8601 date.');
  return parsed.toUtc();
}

DateTime? _nullableDate(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result == null) return null;
  if (result is! String) {
    throw FormatException('$key must be an ISO-8601 date or null.');
  }
  return DateTime.tryParse(result)?.toUtc();
}
