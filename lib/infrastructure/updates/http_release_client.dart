import 'dart:convert';
import 'dart:io';

import '../../domain/updates/release.dart';

/// One HTTP pool per check, shared by both release sources.
final class HttpReleaseClient {
  HttpReleaseClient(this._requestTimeout);
  final Duration _requestTimeout;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);

  void close() => _client.close(force: true);

  Future<UpdateReleaseResponse> read(Uri uri) async {
    HttpClientRequest? request;
    try {
      request = await _client.getUrl(uri).timeout(_requestTimeout);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, 'StarMark-UpdateCheck');
      request.headers.set(
        HttpHeaders.acceptHeader,
        uri.host == 'api.github.com'
            ? 'application/vnd.github+json'
            : 'application/json',
      );
      final response = await request.close().timeout(_requestTimeout);
      if (response.statusCode != HttpStatus.ok) {
        request.abort();
        return UpdateReleaseResponse(statusCode: response.statusCode, body: '');
      }
      if (response.contentLength > releaseResponseByteLimit) {
        throw const FormatException();
      }
      final bytes = <int>[];
      await for (final chunk in response.timeout(_requestTimeout)) {
        if (bytes.length + chunk.length > releaseResponseByteLimit) {
          throw const FormatException();
        }
        bytes.addAll(chunk);
      }
      return UpdateReleaseResponse(
        statusCode: response.statusCode,
        body: utf8.decode(bytes),
        headers: {
          for (final name in ['link', 'x-next-page'])
            if (response.headers.value(name) case final String value)
              name: value,
        },
      );
    } catch (_) {
      request?.abort();
      rethrow;
    }
  }
}
