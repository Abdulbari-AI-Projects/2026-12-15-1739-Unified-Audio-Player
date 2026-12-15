import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sada_audio/core/models/sync_models.dart';
import 'package:sada_audio/core/sync/google_drive_client.dart';
import 'package:sada_audio/core/sync/r2_s3_client.dart';

void main() {
  group('R2SyncBackend AWS SigV4 against real HTTP server', () {
    late HttpServer server;
    final store = <String, Uint8List>{};
    final capturedAuthHeaders = <String>[];

    setUp(() async {
      store.clear();
      capturedAuthHeaders.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((HttpRequest req) async {
        final auth = req.headers.value('authorization') ?? '';
        capturedAuthHeaders.add(auth);
        if (!auth.startsWith('AWS4-HMAC-SHA256 ') ||
            !auth.contains('Credential=test-key/') ||
            req.headers.value('x-amz-content-sha256') == null ||
            req.headers.value('x-amz-date') == null) {
          req.response.statusCode = 403;
          await req.response.close();
          return;
        }

        final path = req.uri.path; // /sada-bucket/<key>
        const bucketPrefix = '/sada-bucket/';
        if (req.method == 'GET' && req.uri.queryParameters['list-type'] == '2') {
          final prefix = req.uri.queryParameters['prefix'] ?? '';
          final matching = store.keys
              .where((k) => k.startsWith(prefix))
              .toList()
            ..sort();
          final buf = StringBuffer(
            '<?xml version="1.0" encoding="UTF-8"?>'
            '<ListBucketResult><IsTruncated>false</IsTruncated>',
          );
          for (final k in matching) {
            buf.write(
              '<Contents><Key>$k</Key><Size>${store[k]!.length}</Size>'
              '<LastModified>2026-12-15T10:00:00Z</LastModified></Contents>',
            );
          }
          buf.write('</ListBucketResult>');
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType('application', 'xml');
          req.response.write(buf.toString());
          await req.response.close();
          return;
        }

        final key = path.startsWith(bucketPrefix)
            ? path.substring(bucketPrefix.length)
            : path;

        if (req.method == 'PUT') {
          final bytes = await req.fold<BytesBuilder>(
            BytesBuilder(),
            (b, chunk) => b..add(chunk),
          );
          store[key] = bytes.toBytes();
          req.response.statusCode = 200;
        } else if (req.method == 'HEAD') {
          req.response.statusCode = store.containsKey(key) ? 200 : 404;
        } else if (req.method == 'GET') {
          final data = store[key];
          if (data == null) {
            req.response.statusCode = 404;
          } else {
            req.response.statusCode = 200;
            req.response.add(data);
          }
        } else if (req.method == 'DELETE') {
          store.remove(key);
          req.response.statusCode = 204;
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('signs SigV4 requests and executes testConnection, PUT, HEAD, GET, LIST, DELETE',
        () async {
      final r2 = R2SyncBackend(
        config: R2Config(
          bucketName: 'sada-bucket',
          accessKeyId: 'test-key',
          secretAccessKey: 'test-secret-key',
          customEndpoint: 'http://127.0.0.1:${server.port}',
          prefix: 'sada/v1/',
        ),
      );

      expect(await r2.testConnection(), isTrue);
      expect(await r2.headObject('blobs/ab/sample.opus'), isFalse);

      final payload = Uint8List.fromList(utf8.encode('opus-binary-payload'));
      await r2.putObject('blobs/ab/sample.opus', payload);
      expect(await r2.headObject('blobs/ab/sample.opus'), isTrue);

      final fetched = await r2.getObject('blobs/ab/sample.opus');
      expect(fetched, equals(payload));

      final listed = await r2.listObjects('blobs/');
      expect(listed.map((e) => e.path), equals(['blobs/ab/sample.opus']));
      expect(listed.first.sizeBytes, equals(payload.length));

      await r2.deleteObject('blobs/ab/sample.opus');
      expect(await r2.headObject('blobs/ab/sample.opus'), isFalse);
      expect(capturedAuthHeaders, isNotEmpty);
      expect(
        capturedAuthHeaders.every((h) => h.contains('/auto/s3/aws4_request')),
        isTrue,
      );
    });
  });

  group('GoogleDriveSyncBackend against real HTTP mock server', () {
    late HttpServer server;
    var nextId = 1;
    final filesById = <String, Map<String, dynamic>>{};
    final contentsById = <String, Uint8List>{};
    var refreshedCount = 0;

    setUp(() async {
      nextId = 1;
      filesById.clear();
      contentsById.clear();
      refreshedCount = 0;

      // Seed Drive folder structure: root -> All my files Google 2 -> Audio -> Audio_No_Music -> track.opus
      filesById['f_all'] = {
        'id': 'f_all',
        'name': 'All my files Google 2',
        'mimeType': 'application/vnd.google-apps.folder',
        'parents': ['root'],
        'trashed': false,
      };
      filesById['f_audio'] = {
        'id': 'f_audio',
        'name': 'Audio',
        'mimeType': 'application/vnd.google-apps.folder',
        'parents': ['f_all'],
        'trashed': false,
      };
      filesById['f_nomusic'] = {
        'id': 'f_nomusic',
        'name': 'Audio_No_Music',
        'mimeType': 'application/vnd.google-apps.folder',
        'parents': ['f_audio'],
        'trashed': false,
      };
      filesById['f_track'] = {
        'id': 'f_track',
        'name': 'nasheed_01.opus',
        'mimeType': 'audio/opus',
        'size': '1280',
        'md5Checksum': 'abc123',
        'parents': ['f_nomusic'],
        'trashed': false,
      };
      contentsById['f_track'] = Uint8List.fromList([1, 2, 3, 4]);

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((HttpRequest req) async {
        final path = req.uri.path;
        if (path == '/token' && req.method == 'POST') {
          final body = await utf8.decoder.bind(req).join();
          if (body.contains('grant_type=refresh_token')) {
            refreshedCount++;
          }
          req.response.statusCode = 200;
          req.response.write(jsonEncode({
            'access_token': 'fresh-access-token',
            'refresh_token': 'refresh-tok',
            'expires_in': 3600,
          }));
          await req.response.close();
          return;
        }

        if (path == '/drive/v3/about') {
          req.response.statusCode = 200;
          req.response.write(jsonEncode({
            'user': {'emailAddress': 'user@example.com'},
          }));
          await req.response.close();
          return;
        }

        if (path == '/drive/v3/changes/startPageToken') {
          req.response.statusCode = 200;
          req.response.write(jsonEncode({'startPageToken': 'pg-1'}));
          await req.response.close();
          return;
        }

        if (path == '/drive/v3/changes') {
          req.response.statusCode = 200;
          req.response.write(jsonEncode({
            'newStartPageToken': 'pg-2',
            'changes': [
              {'fileId': 'f_track', 'removed': false},
            ],
          }));
          await req.response.close();
          return;
        }

        if (path == '/drive/v3/files' && req.method == 'GET') {
          final q = req.uri.queryParameters['q'] ?? '';
          final matched = filesById.values.where((f) {
            final parents = (f['parents'] as List<dynamic>).cast<String>();
            final parentMatch = RegExp(r"'([^']+)' in parents").firstMatch(q);
            if (parentMatch != null && !parents.contains(parentMatch.group(1))) {
              return false;
            }
            final nameMatch = RegExp(r"name='([^']+)'").firstMatch(q);
            if (nameMatch != null && f['name'] != nameMatch.group(1)) {
              return false;
            }
            if (q.contains("mimeType='application/vnd.google-apps.folder'") &&
                f['mimeType'] != 'application/vnd.google-apps.folder') {
              return false;
            }
            return true;
          }).toList();
          req.response.statusCode = 200;
          req.response.write(jsonEncode({'files': matched}));
          await req.response.close();
          return;
        }

        if (path == '/drive/v3/files' && req.method == 'POST') {
          final body = jsonDecode(await utf8.decoder.bind(req).join())
              as Map<String, dynamic>;
          final id = 'id_${nextId++}';
          filesById[id] = {
            'id': id,
            'name': body['name'],
            'mimeType': body['mimeType'],
            'parents': body['parents'],
            'trashed': false,
          };
          req.response.statusCode = 200;
          req.response.write(jsonEncode(filesById[id]));
          await req.response.close();
          return;
        }

        if (path == '/upload/drive/v3/files' && req.method == 'POST') {
          final rawBytes = await req.fold<BytesBuilder>(
            BytesBuilder(),
            (b, c) => b..add(c),
          );
          final text = latin1.decode(rawBytes.toBytes());
          final jsonStart = text.indexOf('{');
          final jsonEnd = text.indexOf('}', jsonStart);
          final meta = jsonDecode(text.substring(jsonStart, jsonEnd + 1))
              as Map<String, dynamic>;
          final id = 'id_${nextId++}';
          final payloadMarker = 'application/octet-stream\r\n\r\n';
          final pIdx = text.indexOf(payloadMarker);
          final endBoundary = text.lastIndexOf('\r\n--sada_drive');
          final payloadBytes = rawBytes
              .toBytes()
              .sublist(pIdx + payloadMarker.length, endBoundary);
          filesById[id] = {
            'id': id,
            'name': meta['name'],
            'mimeType': 'application/octet-stream',
            'size': '${payloadBytes.length}',
            'parents': meta['parents'],
            'trashed': false,
          };
          contentsById[id] = Uint8List.fromList(payloadBytes);
          req.response.statusCode = 200;
          req.response.write(jsonEncode(filesById[id]));
          await req.response.close();
          return;
        }

        if (path.startsWith('/drive/v3/files/') && req.method == 'GET') {
          final id = path.split('/').last;
          final data = contentsById[id];
          if (data == null) {
            req.response.statusCode = 404;
          } else {
            req.response.statusCode = 200;
            req.response.add(data);
          }
          await req.response.close();
          return;
        }

        req.response.statusCode = 404;
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('handles PKCE, token refresh, Drive Audio_No_Music discovery, upload/download, and changes.list',
        () async {
      final base = 'http://127.0.0.1:${server.port}';
      GoogleDriveConfig latest = const GoogleDriveConfig(
        clientId: 'client-123',
        accessToken: 'expired',
        refreshToken: 'refresh-tok',
        expiresAtMs: 1, // expired -> triggers refresh
      );

      final drive = GoogleDriveSyncBackend(
        config: latest,
        onConfigUpdated: (u) => latest = u,
        apiBaseUrl: '$base/drive/v3',
        uploadBaseUrl: '$base/upload/drive/v3',
        oauthTokenUrl: '$base/token',
      );

      final pkce = drive.createPkceSession();
      expect(pkce.authUri.queryParameters['code_challenge_method'], 'S256');

      expect(await drive.testConnection(), isTrue);
      expect(refreshedCount, equals(1));
      expect(latest.accessToken, equals('fresh-access-token'));

      // Locate Windows-style Drive mount path directly inside Google Drive!
      final folderId = await drive.resolveDriveFolderByPath(
        r'G:\My Drive\All my files Google 2\Audio\Audio_No_Music',
      );
      expect(folderId, equals('f_nomusic'));

      final entries = await drive.listDriveAudioFolder(folderId!);
      expect(entries.length, equals(1));
      expect(entries.first.name, equals('nasheed_01.opus'));

      // Sync upload + download round-trip
      final opBytes = Uint8List.fromList(utf8.encode('{"op":"hello"}'));
      await drive.putObject('ops/dev1/batch.jsonl.gz', opBytes);
      expect(await drive.headObject('ops/dev1/batch.jsonl.gz'), isTrue);
      expect(await drive.getObject('ops/dev1/batch.jsonl.gz'), equals(opBytes));

      final listed = await drive.listObjects('ops/');
      expect(listed.map((e) => e.path), equals(['ops/dev1/batch.jsonl.gz']));

      final (startToken, _) = await drive.fetchIncrementalChanges(null);
      expect(startToken, equals('pg-1'));
      final (nextToken, changes) = await drive.fetchIncrementalChanges(startToken);
      expect(nextToken, equals('pg-2'));
      expect(changes.first['fileId'], equals('f_track'));
    });
  });
}
