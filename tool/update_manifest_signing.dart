import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

const _signatureDomain = 'NinetyNineSeller Update Manifest v2';
const _privateKeySchema = 1;
const _manifestSchema = 2;

Future<void> main(List<String> arguments) async {
  try {
    if (arguments.isEmpty) _usage();
    final command = arguments.first;
    final options = _Options.parse(arguments.skip(1).toList());
    switch (command) {
      case 'generate-key':
        await _generateKey(options);
      case 'sign':
        await _signManifest(options);
      case 'verify':
        await _verifyManifest(options);
      default:
        _usage('Unknown command: $command');
    }
  } on _UsageException catch (error) {
    stderr.writeln(error.message);
    _printUsage();
    exitCode = 64;
  } on FileSystemException catch (error) {
    stderr.writeln('File operation failed: ${error.message}');
    exitCode = 74;
  } on FormatException catch (error) {
    stderr.writeln('Invalid signing data: ${error.message}');
    exitCode = 65;
  } on StateError catch (error) {
    stderr.writeln('Signing operation failed: ${error.message}');
    exitCode = 70;
  }
}

Future<void> _generateKey(_Options options) async {
  final keyId = _validateKeyId(options.require('key-id'));
  final privateKeyFile = File(p.absolute(options.require('private-key')));
  final publicKeyFile = File(
    p.absolute(
      options.value('public-key') ?? '${privateKeyFile.path}.public.json',
    ),
  );
  _assertPrivateKeyOutsideSource(privateKeyFile);
  final force = options.flag('force');
  if (!force &&
      (await privateKeyFile.exists() || await publicKeyFile.exists())) {
    throw StateError('Refusing to overwrite an existing signing key file.');
  }
  await privateKeyFile.parent.create(recursive: true);
  await publicKeyFile.parent.create(recursive: true);

  final algorithm = Ed25519();
  final keyPair = await algorithm.newKeyPair();
  final privateKeyBytes = await keyPair.extractPrivateKeyBytes();
  final publicKey = await keyPair.extractPublicKey();
  final publicKeyText = _base64Url(publicKey.bytes);
  final createdAt = DateTime.now().toUtc().toIso8601String();
  final privateDocument = <String, Object?>{
    'schema': _privateKeySchema,
    'algorithm': 'Ed25519',
    'keyId': keyId,
    'createdAt': createdAt,
    'privateKeySeed': _base64Url(privateKeyBytes),
    'publicKey': publicKeyText,
  };
  final publicDocument = <String, Object?>{
    'schema': _privateKeySchema,
    'algorithm': 'Ed25519',
    'keyId': keyId,
    'createdAt': createdAt,
    'publicKey': publicKeyText,
  };

  await _writeJson(privateKeyFile, privateDocument);
  try {
    await _restrictPrivateFile(privateKeyFile);
  } catch (_) {
    if (await privateKeyFile.exists()) await privateKeyFile.delete();
    rethrow;
  }
  await _writeJson(publicKeyFile, publicDocument);
  stdout.writeln('Ed25519 update signing key created.');
  stdout.writeln('Private key: ${privateKeyFile.path}');
  stdout.writeln('Public metadata: ${publicKeyFile.path}');
  stdout.writeln('keyId=$keyId');
  stdout.writeln('publicKey=$publicKeyText');
  stdout.writeln(
    'Never commit, upload, or copy the private key to employee PCs.',
  );
}

Future<void> _signManifest(_Options options) async {
  final privateKeyFile = File(p.absolute(options.require('private-key')));
  final payloadFile = File(p.absolute(options.require('payload')));
  final outputFile = File(p.absolute(options.require('output')));
  _assertPrivateKeyOutsideSource(privateKeyFile);
  final key = await _readPrivateKey(privateKeyFile);
  final payload = await _readJsonObject(payloadFile);
  if (payload['enabled'] is! bool) {
    throw const FormatException('Manifest payload.enabled must be a boolean.');
  }
  final payloadBytes = utf8.encode(jsonEncode(payload));
  if (payloadBytes.isEmpty || payloadBytes.length > 256 * 1024) {
    throw const FormatException(
      'Manifest payload must be between 1 byte and 256 KiB.',
    );
  }

  final algorithm = Ed25519();
  final keyPair = await algorithm.newKeyPairFromSeed(key.privateKeySeed);
  final derivedPublicKey = await keyPair.extractPublicKey();
  if (!_constantTimeEquals(derivedPublicKey.bytes, key.publicKey)) {
    throw const FormatException(
      'The private and public Ed25519 keys do not match.',
    );
  }
  final signedBytes = Uint8List.fromList(<int>[
    ...utf8.encode('$_signatureDomain\n${key.keyId}\n'),
    ...payloadBytes,
  ]);
  final signature = await algorithm.sign(signedBytes, keyPair: keyPair);
  final envelope = <String, Object?>{
    'schema': _manifestSchema,
    'keyId': key.keyId,
    'payload': _base64Url(payloadBytes),
    'signature': _base64Url(signature.bytes),
  };
  await _writeJson(outputFile, envelope);
  stdout.writeln('Signed schema 2 update manifest: ${outputFile.path}');
  stdout.writeln('keyId=${key.keyId}');
}

Future<void> _verifyManifest(_Options options) async {
  final manifestFile = File(p.absolute(options.require('manifest')));
  final expectedKeyId = _validateKeyId(options.require('key-id'));
  final publicKey = _decodeBase64Url(
    options.require('public-key'),
    fieldName: 'public-key',
    expectedLength: 32,
  );
  final envelope = await _readJsonObject(manifestFile);
  if (envelope['schema'] != _manifestSchema) {
    throw const FormatException('Manifest schema must be 2.');
  }
  if (envelope['keyId'] != expectedKeyId) {
    throw const FormatException(
      'Manifest keyId does not match the trusted key.',
    );
  }
  final payload = _decodeBase64Url(
    _requiredString(envelope, 'payload'),
    fieldName: 'payload',
  );
  final signatureBytes = _decodeBase64Url(
    _requiredString(envelope, 'signature'),
    fieldName: 'signature',
    expectedLength: 64,
  );
  final decodedPayload = jsonDecode(utf8.decode(payload));
  if (decodedPayload is! Map<String, Object?> ||
      decodedPayload['enabled'] is! bool) {
    throw const FormatException(
      'Signed payload must be a JSON object with boolean enabled.',
    );
  }
  final signedBytes = <int>[
    ...utf8.encode('$_signatureDomain\n$expectedKeyId\n'),
    ...payload,
  ];
  final valid = await Ed25519().verify(
    signedBytes,
    signature: Signature(
      signatureBytes,
      publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
    ),
  );
  if (!valid) {
    throw const FormatException('Manifest Ed25519 signature is invalid.');
  }
  stdout.writeln('Schema 2 update manifest signature is valid.');
}

Future<_PrivateKey> _readPrivateKey(File file) async {
  final document = await _readJsonObject(file);
  if (document['schema'] != _privateKeySchema ||
      document['algorithm'] != 'Ed25519') {
    throw const FormatException('Unsupported private key document.');
  }
  final keyId = _validateKeyId(_requiredString(document, 'keyId'));
  final seed = _decodeBase64Url(
    _requiredString(document, 'privateKeySeed'),
    fieldName: 'privateKeySeed',
    expectedLength: 32,
  );
  final publicKey = _decodeBase64Url(
    _requiredString(document, 'publicKey'),
    fieldName: 'publicKey',
    expectedLength: 32,
  );
  return _PrivateKey(keyId: keyId, privateKeySeed: seed, publicKey: publicKey);
}

Future<Map<String, Object?>> _readJsonObject(File file) async {
  if (!await file.exists()) {
    throw FileSystemException('File not found', file.path);
  }
  final decoded = jsonDecode(await file.readAsString());
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('Expected a JSON object.');
  }
  return decoded;
}

Future<void> _writeJson(File file, Map<String, Object?> value) async {
  await file.parent.create(recursive: true);
  final temporary = File('${file.path}.partial');
  await temporary.writeAsString(
    '${const JsonEncoder.withIndent('  ').convert(value)}\n',
    encoding: utf8,
    flush: true,
  );
  if (await file.exists()) await file.delete();
  await temporary.rename(file.path);
}

Future<void> _restrictPrivateFile(File file) async {
  if (Platform.isWindows) {
    final domain = Platform.environment['USERDOMAIN'];
    final user = Platform.environment['USERNAME'];
    if (user == null || user.trim().isEmpty) {
      throw StateError(
        'Unable to determine the Windows user for private-key ACLs.',
      );
    }
    final identity = domain == null || domain.trim().isEmpty
        ? user
        : '$domain\\$user';
    final result = await Process.run('icacls.exe', [
      file.path,
      '/inheritance:r',
      '/grant:r',
      '$identity:(F)',
    ]);
    if (result.exitCode != 0) {
      throw StateError('Unable to restrict the private-key ACL.');
    }
    return;
  }
  final result = await Process.run('chmod', ['600', file.path]);
  if (result.exitCode != 0) {
    throw StateError('Unable to restrict private-key file permissions.');
  }
}

void _assertPrivateKeyOutsideSource(File file) {
  final scriptFile = File.fromUri(Platform.script).absolute;
  final sourceRoot = scriptFile.parent.parent.path;
  final candidate = p.normalize(file.absolute.path);
  final root = p.normalize(sourceRoot);
  final same = Platform.isWindows
      ? candidate.toLowerCase() == root.toLowerCase()
      : candidate == root;
  final within = p.isWithin(root, candidate);
  if (same || within) {
    throw StateError(
      'The private signing key must be stored outside the source tree.',
    );
  }
}

String _validateKeyId(String value) {
  final trimmed = value.trim();
  if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$').hasMatch(trimmed)) {
    throw const FormatException(
      'keyId must use 1-64 ASCII letters, digits, dot, underscore, or hyphen.',
    );
  }
  return trimmed;
}

String _requiredString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('$key must be a non-empty string.');
  }
  return value.trim();
}

String _base64Url(List<int> bytes) =>
    base64UrlEncode(bytes).replaceAll('=', '');

Uint8List _decodeBase64Url(
  String value, {
  required String fieldName,
  int? expectedLength,
}) {
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value)) {
    throw FormatException('$fieldName is not unpadded Base64URL.');
  }
  final remainder = value.length % 4;
  if (remainder == 1) {
    throw FormatException('$fieldName has an invalid length.');
  }
  final padded = value + ('=' * ((4 - remainder) % 4));
  final bytes = Uint8List.fromList(base64Url.decode(padded));
  if (expectedLength != null && bytes.length != expectedLength) {
    throw FormatException('$fieldName must decode to $expectedLength bytes.');
  }
  return bytes;
}

bool _constantTimeEquals(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  var difference = 0;
  for (var index = 0; index < left.length; index++) {
    difference |= left[index] ^ right[index];
  }
  return difference == 0;
}

Never _usage([String? message]) {
  throw _UsageException(message ?? 'A command is required.');
}

void _printUsage() {
  stderr.writeln('''
Usage:
  dart run tool/update_manifest_signing.dart generate-key
    --key-id <release-key-id> --private-key <outside-source-path>
    [--public-key <path>] [--force]

  dart run tool/update_manifest_signing.dart sign
    --private-key <path> --payload <payload.json> --output <latest.json>

  dart run tool/update_manifest_signing.dart verify
    --manifest <latest.json> --key-id <release-key-id>
    --public-key <unpadded-base64url>
''');
}

class _Options {
  _Options(this._values, this._flags);

  factory _Options.parse(List<String> arguments) {
    final values = <String, String>{};
    final flags = <String>{};
    for (var index = 0; index < arguments.length; index++) {
      final argument = arguments[index];
      if (!argument.startsWith('--') || argument.length == 2) {
        _usage('Unexpected argument: $argument');
      }
      final name = argument.substring(2);
      if (name == 'force') {
        flags.add(name);
        continue;
      }
      if (index + 1 >= arguments.length ||
          arguments[index + 1].startsWith('--')) {
        _usage('Missing value for --$name.');
      }
      if (values.containsKey(name)) _usage('Duplicate option: --$name.');
      values[name] = arguments[++index];
    }
    return _Options(values, flags);
  }

  final Map<String, String> _values;
  final Set<String> _flags;

  String require(String name) =>
      _values[name] ??
      (throw _UsageException('Missing required option --$name.'));

  String? value(String name) => _values[name];

  bool flag(String name) => _flags.contains(name);
}

class _PrivateKey {
  const _PrivateKey({
    required this.keyId,
    required this.privateKeySeed,
    required this.publicKey,
  });

  final String keyId;
  final Uint8List privateKeySeed;
  final Uint8List publicKey;
}

class _UsageException implements Exception {
  const _UsageException(this.message);

  final String message;
}
