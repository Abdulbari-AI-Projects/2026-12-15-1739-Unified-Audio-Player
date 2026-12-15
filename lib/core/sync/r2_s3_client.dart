import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../models/sync_models.dart';
import 'sync_backend.dart';

/// Pure-Dart AWS Signature Version 4 S3 client tailored for Cloudflare R2
/// (path-style S3 API: `<endpoint>/<bucket>/<key>`).
class R2SyncBackend implements SyncBackend {
  R2SyncBackend({
    required this.config,
    http.Client? httpClient,
    DateTime Function()? clock,
  })  : _http = httpClient ?? http.Client(),
        _clock = clock ?? (() => DateTime.now().toUtc());

  final R2Config config;
  final http.Client _http;
  final DateTime Function() _clock;

  @override
  SyncBackendType get type => SyncBackendType.cloudflareR2;

  String _fullKey(String remotePath) {
    final prefix = config.prefix.replaceAll(RegExp(r'^/+|/+$'), '');
    final key = remotePath.replaceAll(RegExp(r'^/+'), '');
    if (prefix.isEmpty) return key;
    return '$prefix/$key';
  }

  Uri _buildObjectUri(String key, {Map<String, String>? queryParams}) {
    final base = config.endpointUri;
    final basePath = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    final fullPath = key.isEmpty
        ? '$basePath/${config.bucketName}'
        : '$basePath/${config.bucketName}/$key';
    return base.replace(
      path: fullPath,
      queryParameters: queryParams?.isEmpty ?? true ? null : queryParams,
    );
  }

  Future<http.Response> _sendSigned({
    required String method,
    required Uri uri,
    Uint8List? body,
    Map<String, String> extraHeaders = const {},
  }) async {
    final payloadBytes = body ?? Uint8List(0);
    final payloadHash = sha256.convert(payloadBytes).toString();
    final now = _clock().toUtc();
    final amzDate = _formatAmzDate(now);
    final dateStamp = amzDate.substring(0, 8);
    const region = 'auto';
    const service = 's3';

    final hostHeader =
        uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;

    final headers = <String, String>{
      'host': hostHeader,
      'x-amz-date': amzDate,
      'x-amz-content-sha256': payloadHash,
      for (final e in extraHeaders.entries) e.key.toLowerCase(): e.value,
    };

    final sortedKeys = headers.keys.toList()..sort();
    final canonicalHeaders =
        sortedKeys.map((k) => '$k:${headers[k]!.trim()}\n').join();
    final signedHeaders = sortedKeys.join(';');

    final canonicalUri = _encodeS3Path(uri.path);
    final canonicalQuery = _encodeCanonicalQuery(uri.queryParameters);

    final canonicalRequest = [
      method.toUpperCase(),
      canonicalUri,
      canonicalQuery,
      canonicalHeaders,
      signedHeaders,
      payloadHash,
    ].join('\n');

    final scope = '$dateStamp/$region/$service/aws4_request';
    final stringToSign = [
      'AWS4-HMAC-SHA256',
      amzDate,
      scope,
      sha256.convert(utf8.encode(canonicalRequest)).toString(),
    ].join('\n');

    final signingKey = _deriveSigningKey(
      config.secretAccessKey,
      dateStamp,
      region,
      service,
    );
    final signature =
        Hmac(sha256, signingKey).convert(utf8.encode(stringToSign)).toString();

    final authorization =
        'AWS4-HMAC-SHA256 Credential=${config.accessKeyId}/$scope, '
        'SignedHeaders=$signedHeaders, Signature=$signature';

    final req = http.Request(method, uri);
    for (final k in sortedKeys) {
      if (k != 'host') req.headers[k] = headers[k]!;
    }
    req.headers['Authorization'] = authorization;
    if (payloadBytes.isNotEmpty) {
      req.bodyBytes = payloadBytes;
    }

    final streamed = await _http.send(req);
    return http.Response.fromStream(streamed);
  }

  @override
  Future<bool> testConnection() async {
    if (!config.isConfigured) return false;
    try {
      final uri = _buildObjectUri('', queryParams: {
        'list-type': '2',
        'max-keys': '1',
      });
      final res = await _sendSigned(method: 'GET', uri: uri);
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> headObject(String remotePath) async {
    final uri = _buildObjectUri(_fullKey(remotePath));
    final res = await _sendSigned(method: 'HEAD', uri: uri);
    if (res.statusCode == 200) return true;
    if (res.statusCode == 404) return false;
    throw HttpException(
      'R2 HEAD $remotePath failed (${res.statusCode})',
      uri: uri,
    );
  }

  @override
  Future<void> putObject(
    String remotePath,
    Uint8List bytes, {
    String contentType = 'application/octet-stream',
  }) async {
    final uri = _buildObjectUri(_fullKey(remotePath));
    final res = await _sendSigned(
      method: 'PUT',
      uri: uri,
      body: bytes,
      extraHeaders: {'content-type': contentType},
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException(
        'R2 PUT $remotePath failed (${res.statusCode}): ${res.body}',
        uri: uri,
      );
    }
  }

  @override
  Future<Uint8List?> getObject(String remotePath) async {
    final uri = _buildObjectUri(_fullKey(remotePath));
    final res = await _sendSigned(method: 'GET', uri: uri);
    if (res.statusCode == 404) return null;
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException(
        'R2 GET $remotePath failed (${res.statusCode})',
        uri: uri,
      );
    }
    return res.bodyBytes;
  }

  @override
  Future<List<RemoteObjectMeta>> listObjects(String prefix) async {
    final fullPrefix = _fullKey(prefix);
    final basePrefix = config.prefix.replaceAll(RegExp(r'^/+|/+$'), '');
    final stripPrefix = basePrefix.isEmpty ? '' : '$basePrefix/';
    final results = <RemoteObjectMeta>[];
    String? continuation;

    do {
      final qp = <String, String>{
        'list-type': '2',
        'prefix': fullPrefix,
        'continuation-token': ?continuation,
      };
      final uri = _buildObjectUri('', queryParams: qp);
      final res = await _sendSigned(method: 'GET', uri: uri);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException(
          'R2 ListObjectsV2 failed (${res.statusCode}): ${res.body}',
          uri: uri,
        );
      }

      final doc = XmlDocument.parse(res.body);
      for (final el in doc.findAllElements('Contents')) {
        final rawKey = el.getElement('Key')?.innerText ?? '';
        final size = int.tryParse(el.getElement('Size')?.innerText ?? '0') ?? 0;
        final modRaw = el.getElement('LastModified')?.innerText;
        final modMs =
            modRaw != null ? DateTime.tryParse(modRaw)?.millisecondsSinceEpoch ?? 0 : 0;
        final relKey = stripPrefix.isNotEmpty && rawKey.startsWith(stripPrefix)
            ? rawKey.substring(stripPrefix.length)
            : rawKey;
        if (relKey.isNotEmpty) {
          results.add(
            RemoteObjectMeta(
              path: relKey,
              sizeBytes: size,
              modifiedAtMs: modMs,
            ),
          );
        }
      }
      final truncated =
          doc.findAllElements('IsTruncated').firstOrNull?.innerText == 'true';
      continuation = truncated
          ? doc.findAllElements('NextContinuationToken').firstOrNull?.innerText
          : null;
    } while (continuation != null && continuation.isNotEmpty);

    return results;
  }

  @override
  Future<void> deleteObject(String remotePath) async {
    final uri = _buildObjectUri(_fullKey(remotePath));
    final res = await _sendSigned(method: 'DELETE', uri: uri);
    if (res.statusCode != 204 &&
        res.statusCode != 200 &&
        res.statusCode != 404) {
      throw HttpException(
        'R2 DELETE $remotePath failed (${res.statusCode})',
        uri: uri,
      );
    }
  }

  static List<int> _hmacSha256(List<int> key, String message) =>
      Hmac(sha256, key).convert(utf8.encode(message)).bytes;

  static List<int> _deriveSigningKey(
    String secret,
    String dateStamp,
    String region,
    String service,
  ) {
    final kDate = _hmacSha256(utf8.encode('AWS4$secret'), dateStamp);
    final kRegion = _hmacSha256(kDate, region);
    final kService = _hmacSha256(kRegion, service);
    return _hmacSha256(kService, 'aws4_request');
  }

  static String _formatAmzDate(DateTime utc) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${utc.year}${two(utc.month)}${two(utc.day)}T'
        '${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
  }

  static String _encodeS3Path(String path) {
    if (path.isEmpty) return '/';
    final segments = path.split('/');
    return segments.map(_awsUriEncode).join('/');
  }

  static String _encodeCanonicalQuery(Map<String, String> params) {
    if (params.isEmpty) return '';
    final keys = params.keys.toList()..sort();
    return keys
        .map((k) => '${_awsUriEncode(k)}=${_awsUriEncode(params[k]!)}')
        .join('&');
  }

  static String _awsUriEncode(String input) {
    final bytes = utf8.encode(input);
    final out = StringBuffer();
    for (final b in bytes) {
      final isUnreserved = (b >= 0x41 && b <= 0x5A) ||
          (b >= 0x61 && b <= 0x7A) ||
          (b >= 0x30 && b <= 0x39) ||
          b == 0x2D ||
          b == 0x2E ||
          b == 0x5F ||
          b == 0x7E;
      if (isUnreserved) {
        out.writeCharCode(b);
      } else {
        out.write('%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}');
      }
    }
    return out.toString();
  }
}

class HttpException implements Exception {
  const HttpException(this.message, {this.uri});

  final String message;
  final Uri? uri;

  @override
  String toString() => 'HttpException($message, uri: $uri)';
}
