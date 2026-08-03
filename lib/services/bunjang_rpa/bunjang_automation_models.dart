import 'dart:math' as math;

enum BunjangAutomationPhase {
  sessionConnected,
  workbookUploaded,
  imagesUploaded,
  submitted,
}

final class BunjangAutomationResult {
  const BunjangAutomationResult({required this.phase, required this.message});

  final BunjangAutomationPhase phase;
  final String message;
}

final class BunjangMassUploadRequest {
  const BunjangMassUploadRequest({
    required this.xlsxPath,
    required this.imagePaths,
    required this.productCount,
    required this.confirmFinalRegistration,
  });

  final String xlsxPath;
  final List<String> imagePaths;
  final int productCount;

  /// Must only become true after an explicit confirmation in the Flutter UI.
  final bool confirmFinalRegistration;
}

final class BunjangRegistrationPolicy {
  const BunjangRegistrationPolicy({
    this.maxItemsPerRun = 50,
    this.maxItemsPerDay = 100,
    this.minimumPhaseDelay = const Duration(seconds: 3),
    this.maximumPhaseDelay = const Duration(seconds: 8),
  }) : assert(maxItemsPerRun > 0),
       assert(maxItemsPerDay >= maxItemsPerRun);

  /// Conservative app-side cap. This is not presented as Bunjang's official cap.
  final int maxItemsPerRun;
  final int maxItemsPerDay;
  final Duration minimumPhaseDelay;
  final Duration maximumPhaseDelay;

  int randomDelayMilliseconds(math.Random random) {
    final minimum = math.max(0, minimumPhaseDelay.inMilliseconds);
    final maximum = math.max(minimum, maximumPhaseDelay.inMilliseconds);
    if (maximum <= minimum) return minimum;
    return minimum + random.nextInt(maximum - minimum + 1);
  }
}

final class BunjangAutomationException implements Exception {
  const BunjangAutomationException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}
