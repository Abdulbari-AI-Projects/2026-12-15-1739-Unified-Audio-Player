import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:ffi/ffi.dart' as pkg_ffi;
import 'package:path/path.dart' as p;

// Windows DPAPI structs & functions via crypt32.dll + kernel32.dll (zero C++ ATL required).
final class _DataBlob extends ffi.Struct {
  @ffi.Uint32()
  external int cbData;
  external ffi.Pointer<ffi.Uint8> pbData;
}

typedef _CryptProtectDataNative = ffi.Int32 Function(
  ffi.Pointer<_DataBlob> pDataIn,
  ffi.Pointer<ffi.Void> szDataDescr,
  ffi.Pointer<_DataBlob> pOptionalEntropy,
  ffi.Pointer<ffi.Void> pvReserved,
  ffi.Pointer<ffi.Void> pPromptStruct,
  ffi.Uint32 dwFlags,
  ffi.Pointer<_DataBlob> pDataOut,
);
typedef _CryptProtectDataDart = int Function(
  ffi.Pointer<_DataBlob> pDataIn,
  ffi.Pointer<ffi.Void> szDataDescr,
  ffi.Pointer<_DataBlob> pOptionalEntropy,
  ffi.Pointer<ffi.Void> pvReserved,
  ffi.Pointer<ffi.Void> pPromptStruct,
  int dwFlags,
  ffi.Pointer<_DataBlob> pDataOut,
);

typedef _CryptUnprotectDataNative = ffi.Int32 Function(
  ffi.Pointer<_DataBlob> pDataIn,
  ffi.Pointer<ffi.Pointer<ffi.Void>> ppszDataDescr,
  ffi.Pointer<_DataBlob> pOptionalEntropy,
  ffi.Pointer<ffi.Void> pvReserved,
  ffi.Pointer<ffi.Void> pPromptStruct,
  ffi.Uint32 dwFlags,
  ffi.Pointer<_DataBlob> pDataOut,
);
typedef _CryptUnprotectDataDart = int Function(
  ffi.Pointer<_DataBlob> pDataIn,
  ffi.Pointer<ffi.Pointer<ffi.Void>> ppszDataDescr,
  ffi.Pointer<_DataBlob> pOptionalEntropy,
  ffi.Pointer<ffi.Void> pvReserved,
  ffi.Pointer<ffi.Void> pPromptStruct,
  int dwFlags,
  ffi.Pointer<_DataBlob> pDataOut,
);

typedef _LocalFreeNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> hMem,
);
typedef _LocalFreeDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> hMem,
);

/// Cross-platform encrypted credential vault (zero C++ ATL / libsecret build deps).
///
/// - On **Windows**: encrypts payloads with native **Windows DPAPI**
///   (`CryptProtectData` / `CryptUnprotectData` via `crypt32.dll`).
/// - On **Android / Linux / macOS**: encrypts payloads with **AES-256-GCM**
///   (`package:cryptography`) using a per-installation 256-bit key locked down
///   inside the app-private vault directory.
class SecureVault {
  SecureVault(this._directory);

  final Directory _directory;
  static final AesGcm _aesGcm = AesGcm.with256bits();
  static const int _cryptprotectUiForbidden = 0x1;

  File get _vaultFile => File(p.join(_directory.path, 'sada_vault.json'));
  File get _keyFile => File(p.join(_directory.path, '.sada_vault.key'));

  Future<void> write(String key, String value) async {
    final map = await _readAllRaw();
    map[key] = await _seal(utf8.encode(value));
    await _writeAllRaw(map);
  }

  Future<String?> read(String key) async {
    final map = await _readAllRaw();
    final sealed = map[key];
    if (sealed == null) return null;
    try {
      final plain = await _unseal(sealed);
      return utf8.decode(plain);
    } catch (_) {
      return null;
    }
  }

  Future<void> delete(String key) async {
    final map = await _readAllRaw();
    if (map.remove(key) != null) {
      await _writeAllRaw(map);
    }
  }

  Future<void> deleteAll() async {
    if (await _vaultFile.exists()) {
      await _vaultFile.delete();
    }
  }

  Future<Map<String, String>> _readAllRaw() async {
    if (!await _vaultFile.exists()) return {};
    try {
      final raw = jsonDecode(await _vaultFile.readAsString());
      if (raw is Map<String, dynamic>) {
        return raw.map((k, v) => MapEntry(k, v.toString()));
      }
    } catch (_) {}
    return {};
  }

  Future<void> _writeAllRaw(Map<String, String> map) async {
    if (!await _directory.exists()) {
      await _directory.create(recursive: true);
    }
    final tmp = File('${_vaultFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(map), flush: true);
    await tmp.rename(_vaultFile.path);
  }

  Future<String> _seal(List<int> plaintext) async {
    if (Platform.isWindows) {
      try {
        final protected = _dpapiProtect(Uint8List.fromList(plaintext));
        return 'dpapi:${base64Encode(protected)}';
      } catch (_) {
        // Fallback to AES-256-GCM if DPAPI call fails under constrained runner.
      }
    }
    final secretKey = await _getOrCreateMasterKey();
    final nonce = _randomBytes(12);
    final box = await _aesGcm.encrypt(
      plaintext,
      secretKey: secretKey,
      nonce: nonce,
    );
    final combined = BytesBuilder(copy: false)
      ..add(box.nonce)
      ..add(box.mac.bytes)
      ..add(box.cipherText);
    return 'gcm:${base64Encode(combined.toBytes())}';
  }

  Future<List<int>> _unseal(String sealed) async {
    if (sealed.startsWith('dpapi:') && Platform.isWindows) {
      final bytes = base64Decode(sealed.substring('dpapi:'.length));
      return _dpapiUnprotect(bytes);
    }
    if (sealed.startsWith('gcm:')) {
      final raw = base64Decode(sealed.substring('gcm:'.length));
      if (raw.length < 28) {
        throw const FormatException('Corrupt GCM secret');
      }
      final nonce = raw.sublist(0, 12);
      final mac = Mac(raw.sublist(12, 28));
      final cipherText = raw.sublist(28);
      final secretKey = await _getOrCreateMasterKey();
      return _aesGcm.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: mac),
        secretKey: secretKey,
      );
    }
    throw const FormatException('Unsupported vault envelope');
  }

  Future<SecretKey> _getOrCreateMasterKey() async {
    if (!await _directory.exists()) {
      await _directory.create(recursive: true);
    }
    if (await _keyFile.exists()) {
      final bytes = base64Decode((await _keyFile.readAsString()).trim());
      if (bytes.length == 32) {
        return SecretKey(bytes);
      }
    }
    final keyBytes = _randomBytes(32);
    await _keyFile.writeAsString(base64Encode(keyBytes), flush: true);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', _keyFile.path]);
      } catch (_) {}
    }
    return SecretKey(keyBytes);
  }

  Uint8List _randomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => rng.nextInt(256)),
    );
  }

  Uint8List _dpapiProtect(Uint8List plain) {
    final crypt32 = ffi.DynamicLibrary.open('crypt32.dll');
    final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
    final protect = crypt32
        .lookupFunction<_CryptProtectDataNative, _CryptProtectDataDart>(
      'CryptProtectData',
    );
    final localFree =
        kernel32.lookupFunction<_LocalFreeNative, _LocalFreeDart>('LocalFree');

    final inBuf = pkg_ffi.calloc<ffi.Uint8>(plain.length);
    inBuf.asTypedList(plain.length).setAll(0, plain);
    final inBlob = pkg_ffi.calloc<_DataBlob>();
    inBlob.ref.cbData = plain.length;
    inBlob.ref.pbData = inBuf;
    final outBlob = pkg_ffi.calloc<_DataBlob>();

    try {
      final ok = protect(
        inBlob,
        ffi.nullptr,
        ffi.nullptr,
        ffi.nullptr,
        ffi.nullptr,
        _cryptprotectUiForbidden,
        outBlob,
      );
      if (ok == 0) {
        throw StateError('CryptProtectData failed');
      }
      final result = Uint8List.fromList(
        outBlob.ref.pbData.asTypedList(outBlob.ref.cbData),
      );
      localFree(outBlob.ref.pbData.cast());
      return result;
    } finally {
      pkg_ffi.calloc.free(inBuf);
      pkg_ffi.calloc.free(inBlob);
      pkg_ffi.calloc.free(outBlob);
    }
  }

  Uint8List _dpapiUnprotect(Uint8List cipher) {
    final crypt32 = ffi.DynamicLibrary.open('crypt32.dll');
    final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
    final unprotect = crypt32
        .lookupFunction<_CryptUnprotectDataNative, _CryptUnprotectDataDart>(
      'CryptUnprotectData',
    );
    final localFree =
        kernel32.lookupFunction<_LocalFreeNative, _LocalFreeDart>('LocalFree');

    final inBuf = pkg_ffi.calloc<ffi.Uint8>(cipher.length);
    inBuf.asTypedList(cipher.length).setAll(0, cipher);
    final inBlob = pkg_ffi.calloc<_DataBlob>();
    inBlob.ref.cbData = cipher.length;
    inBlob.ref.pbData = inBuf;
    final outBlob = pkg_ffi.calloc<_DataBlob>();

    try {
      final ok = unprotect(
        inBlob,
        ffi.nullptr,
        ffi.nullptr,
        ffi.nullptr,
        ffi.nullptr,
        _cryptprotectUiForbidden,
        outBlob,
      );
      if (ok == 0) {
        throw StateError('CryptUnprotectData failed');
      }
      final result = Uint8List.fromList(
        outBlob.ref.pbData.asTypedList(outBlob.ref.cbData),
      );
      localFree(outBlob.ref.pbData.cast());
      return result;
    } finally {
      pkg_ffi.calloc.free(inBuf);
      pkg_ffi.calloc.free(inBlob);
      pkg_ffi.calloc.free(outBlob);
    }
  }
}
