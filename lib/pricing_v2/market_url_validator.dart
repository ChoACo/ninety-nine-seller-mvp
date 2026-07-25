import 'pricing_models.dart';

enum MarketUrlValidationError {
  malformed,
  requiresHttps,
  credentialsNotAllowed,
  portNotAllowed,
  unsupportedDomain,
  sourceMismatch,
}

class MarketUrlValidation {
  const MarketUrlValidation._({
    required this.isValid,
    this.detectedSource,
    this.canonicalUrl,
    this.error,
  });

  const MarketUrlValidation.valid({
    required MarketSource source,
    required String canonicalUrl,
  }) : this._(
         isValid: true,
         detectedSource: source,
         canonicalUrl: canonicalUrl,
       );

  const MarketUrlValidation.invalid(MarketUrlValidationError error)
    : this._(isValid: false, error: error);

  final bool isValid;
  final MarketSource? detectedSource;
  final String? canonicalUrl;
  final MarketUrlValidationError? error;
}

class MarketUrlValidator {
  const MarketUrlValidator._();

  static Set<String> get allowedRootDomains =>
      Set.unmodifiable(MarketSource.values.map((source) => source.rootDomain));

  static bool isAllowed(String value) => validate(value).isValid;

  static MarketSource? sourceFor(String value) =>
      validate(value).detectedSource;

  static MarketUrlValidation validate(
    String value, {
    MarketSource? expectedSource,
  }) {
    final Uri uri;
    try {
      uri = Uri.parse(value.trim());
    } on FormatException {
      return const MarketUrlValidation.invalid(
        MarketUrlValidationError.malformed,
      );
    }

    // Uri.isAbsolute is false when a valid URL contains a fragment, so check
    // the structural parts directly; fragments are removed when canonicalized.
    if (!uri.hasScheme || uri.host.isEmpty) {
      return const MarketUrlValidation.invalid(
        MarketUrlValidationError.malformed,
      );
    }
    if (uri.scheme.toLowerCase() != 'https') {
      return const MarketUrlValidation.invalid(
        MarketUrlValidationError.requiresHttps,
      );
    }
    if (uri.userInfo.isNotEmpty) {
      return const MarketUrlValidation.invalid(
        MarketUrlValidationError.credentialsNotAllowed,
      );
    }
    if (uri.hasPort) {
      return const MarketUrlValidation.invalid(
        MarketUrlValidationError.portNotAllowed,
      );
    }

    final host = uri.host.toLowerCase().replaceFirst(RegExp(r'\.+$'), '');
    final source = _sourceForHost(host);
    if (source == null) {
      return const MarketUrlValidation.invalid(
        MarketUrlValidationError.unsupportedDomain,
      );
    }
    if (expectedSource != null && source != expectedSource) {
      return const MarketUrlValidation.invalid(
        MarketUrlValidationError.sourceMismatch,
      );
    }

    final filteredQuery = <String, dynamic>{};
    final keys = uri.queryParametersAll.keys.toList()
      ..sort((left, right) => left.compareTo(right));
    for (final key in keys) {
      if (_isTrackingKey(key)) continue;
      final values = [...uri.queryParametersAll[key] ?? const <String>[]]
        ..sort((left, right) => left.compareTo(right));
      filteredQuery[key] = values.length == 1 ? values.single : values;
    }

    final canonicalUri = Uri(
      scheme: 'https',
      host: source.rootDomain,
      pathSegments: uri.pathSegments.where((segment) => segment.isNotEmpty),
      queryParameters: filteredQuery.isEmpty ? null : filteredQuery,
    );
    return MarketUrlValidation.valid(
      source: source,
      canonicalUrl: canonicalUri.toString(),
    );
  }

  static MarketSource? _sourceForHost(String host) {
    for (final source in MarketSource.values) {
      final root = source.rootDomain;
      if (host == root || host.endsWith('.$root')) return source;
    }
    return null;
  }

  static bool _isTrackingKey(String key) {
    final normalized = key.toLowerCase();
    return normalized.startsWith('utm_') ||
        const {
          'fbclid',
          'gclid',
          'igshid',
          'referrer',
          'ref',
          'source',
          'tracking',
          'from',
        }.contains(normalized);
  }
}
