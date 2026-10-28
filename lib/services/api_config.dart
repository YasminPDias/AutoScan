import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:io' show Platform;

class ApiConfig {
  static String get baseUrl {
    if (kIsWeb) return 'https://teste.autex.app.br/api';
    if (Platform.isAndroid) return 'https://teste.autex.app.br/api';
    return 'https://teste.autex.app.br/api';
  }

  static String get wsUrl => baseUrl.replaceAll('/api', '');
  static const String vapidKey =
      'BPMn5gGzF_fE0V-qV7o_7o3wD7yI2R193u1Jv2LqW519b57043z9cE5Uv5169K787w1i44-8w2nQW0xP8k09U8';
}
