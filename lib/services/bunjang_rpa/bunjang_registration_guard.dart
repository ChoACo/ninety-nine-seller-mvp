import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'bunjang_automation_models.dart';

final class BunjangRegistrationPermit {
  const BunjangRegistrationPermit({
    required this.batchFingerprint,
    required this.productCount,
    required this.phaseDelayMilliseconds,
  });

  final String batchFingerprint;
  final int productCount;
  final int phaseDelayMilliseconds;
}

final class BunjangRegistrationGuard {
  BunjangRegistrationGuard({
    this.policy = const BunjangRegistrationPolicy(),
    String? ledgerPath,
    math.Random? random,
    DateTime Function()? clock,
  }) : ledgerPath = ledgerPath ?? defaultLedgerPath(),
       _random = random ?? math.Random.secure(),
       _clock = clock ?? DateTime.now;

  final BunjangRegistrationPolicy policy;
  final String ledgerPath;
  final math.Random _random;
  final DateTime Function() _clock;
  bool _busy = false;

  static String defaultLedgerPath() {
    final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
    if (localAppData == null || localAppData.isEmpty) {
      throw const BunjangAutomationException('Windows 사용자 설정 폴더를 찾지 못했습니다.');
    }
    return p.join(
      localAppData,
      'NinetyNineSeller',
      'data',
      'bunjang-rpa-v1',
      'registration-ledger.json',
    );
  }

  Future<BunjangRegistrationPermit> prepare(
    BunjangMassUploadRequest request,
  ) async {
    if (_busy) {
      throw const BunjangAutomationException('다른 번개장터 등록 작업이 진행 중입니다.');
    }
    _busy = true;
    try {
      if (!request.confirmFinalRegistration) {
        throw const BunjangAutomationException('최종 상품 등록 확인이 필요합니다.');
      }
      if (request.productCount < 1 ||
          request.productCount > policy.maxItemsPerRun) {
        throw BunjangAutomationException(
          '한 번에 ${policy.maxItemsPerRun}개 이하만 등록할 수 있습니다.',
        );
      }
      final workbook = File(request.xlsxPath);
      if (!request.xlsxPath.toLowerCase().endsWith('.xlsx') ||
          !await workbook.exists()) {
        throw const BunjangAutomationException('업로드할 XLSX 파일을 찾지 못했습니다.');
      }
      if (request.imagePaths.isEmpty) {
        throw const BunjangAutomationException('업로드할 상품 이미지가 없습니다.');
      }
      final normalizedPaths = request.imagePaths
          .map((path) => p.normalize(File(path).absolute.path))
          .toList(growable: false);
      if (normalizedPaths.toSet().length != normalizedPaths.length) {
        throw const BunjangAutomationException('동일한 이미지 경로가 중복 포함되어 있습니다.');
      }
      for (final imagePath in normalizedPaths) {
        final extension = p.extension(imagePath).toLowerCase();
        if (!<String>{'.jpg', '.jpeg', '.png'}.contains(extension) ||
            !await File(imagePath).exists()) {
          throw BunjangAutomationException(
            '업로드할 이미지를 찾지 못했습니다: ${p.basename(imagePath)}',
          );
        }
      }

      final fingerprint = await _fingerprint(request.xlsxPath, normalizedPaths);
      final ledger = await _readLedger();
      if (ledger.entries.any((entry) => entry.fingerprint == fingerprint)) {
        throw const BunjangAutomationException(
          '같은 엑셀·이미지 묶음은 이미 등록 요청되었습니다. 중복 등록을 중단했습니다.',
          code: 'duplicate_batch',
        );
      }
      final today = _dateKey(_clock());
      final registeredToday = ledger.entries
          .where((entry) => entry.date == today)
          .fold<int>(0, (sum, entry) => sum + entry.productCount);
      if (registeredToday + request.productCount > policy.maxItemsPerDay) {
        throw BunjangAutomationException(
          '앱 일일 안전 한도(${policy.maxItemsPerDay}개)를 초과하여 등록을 중단했습니다.',
          code: 'daily_limit',
        );
      }
      return BunjangRegistrationPermit(
        batchFingerprint: fingerprint,
        productCount: request.productCount,
        phaseDelayMilliseconds: policy.randomDelayMilliseconds(_random),
      );
    } finally {
      _busy = false;
    }
  }

  Future<void> markSubmitted(BunjangRegistrationPermit permit) async {
    if (_busy) {
      throw const BunjangAutomationException('등록 안전 원장을 갱신하는 중입니다.');
    }
    _busy = true;
    try {
      final ledger = await _readLedger();
      if (ledger.entries.any(
        (entry) => entry.fingerprint == permit.batchFingerprint,
      )) {
        return;
      }
      final now = _clock();
      final updated = <_LedgerEntry>[
        ...ledger.entries.where(
          (entry) => now.difference(entry.submittedAt).inDays <= 90,
        ),
        _LedgerEntry(
          fingerprint: permit.batchFingerprint,
          productCount: permit.productCount,
          date: _dateKey(now),
          submittedAt: now,
        ),
      ];
      await _writeLedger(_RegistrationLedger(updated));
    } finally {
      _busy = false;
    }
  }

  Future<String> _fingerprint(
    String workbookPath,
    List<String> imagePaths,
  ) async {
    final parts = <String>[
      (await sha256.bind(File(workbookPath).openRead()).first).toString(),
    ];
    for (final path in imagePaths) {
      parts.add((await sha256.bind(File(path).openRead()).first).toString());
    }
    parts.sort();
    return sha256.convert(utf8.encode(parts.join('|'))).toString();
  }

  Future<_RegistrationLedger> _readLedger() async {
    final file = File(ledgerPath);
    if (!await file.exists()) {
      return const _RegistrationLedger(<_LedgerEntry>[]);
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map || decoded['entries'] is! List) {
        throw const FormatException();
      }
      return _RegistrationLedger(
        (decoded['entries']! as List)
            .whereType<Map>()
            .map(
              (entry) =>
                  _LedgerEntry.fromJson(Map<String, Object?>.from(entry)),
            )
            .toList(growable: false),
      );
    } on Object {
      throw const BunjangAutomationException('번개장터 등록 안전 원장이 손상되었습니다.');
    }
  }

  Future<void> _writeLedger(_RegistrationLedger ledger) async {
    final file = File(ledgerPath);
    await file.parent.create(recursive: true);
    final temporary = File(
      '${file.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temporary.writeAsString(
        jsonEncode(ledger.toJson()),
        encoding: utf8,
        flush: true,
      );
      if (await file.exists()) await file.delete();
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}

String _dateKey(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

final class _RegistrationLedger {
  const _RegistrationLedger(this.entries);

  final List<_LedgerEntry> entries;

  Map<String, Object?> toJson() => <String, Object?>{
    'version': 1,
    'entries': entries.map((entry) => entry.toJson()).toList(growable: false),
  };
}

final class _LedgerEntry {
  const _LedgerEntry({
    required this.fingerprint,
    required this.productCount,
    required this.date,
    required this.submittedAt,
  });

  final String fingerprint;
  final int productCount;
  final String date;
  final DateTime submittedAt;

  factory _LedgerEntry.fromJson(Map<String, Object?> json) => _LedgerEntry(
    fingerprint: json['fingerprint']?.toString() ?? '',
    productCount: (json['productCount'] as num?)?.toInt() ?? 0,
    date: json['date']?.toString() ?? '',
    submittedAt:
        DateTime.tryParse(json['submittedAt']?.toString() ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'fingerprint': fingerprint,
    'productCount': productCount,
    'date': date,
    'submittedAt': submittedAt.toIso8601String(),
  };
}
