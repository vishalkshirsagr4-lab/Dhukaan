import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class DeepSeekService {
  DeepSeekService._();
  static final instance = DeepSeekService._();
  static const _secure = FlutterSecureStorage();
  static const _apiBaseUrl = String.fromEnvironment(
    'DHUKAAN_API_BASE_URL',
    defaultValue: 'https://dhukaan-api.vishalkshirsagr4.workers.dev',
  );

  /// Sends text only after the user explicitly chooses AI assistance.
  /// The DeepSeek credential remains on the Cloudflare Worker.
  Future<String> improveTranscript({
    required String text,
    required String language,
  }) async {
    final transcript = text.trim();
    if (transcript.isEmpty || transcript.length > 4000) {
      throw ArgumentError('Transcript must contain 1–4,000 characters.');
    }
    final token = await _secure.read(key: 'dhukaan_access_token');
    if (token == null || token.isEmpty) {
      throw StateError('Sign in before using AI assistance.');
    }
    final response = await http.post(
      Uri.parse(_apiBaseUrl).resolve('/ai/assist'),
      headers: {
        'content-type': 'application/json',
        'authorization': 'Bearer $token',
      },
      body: jsonEncode({'text': transcript, 'language': language}),
    ).timeout(const Duration(seconds: 35));
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid AI response.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(decoded['error']?.toString() ?? 'AI assistance failed.');
    }
    final result = decoded['text'];
    if (result is! String || result.trim().isEmpty) {
      throw StateError('AI returned no corrected text.');
    }
    return result.trim();
  }
}
