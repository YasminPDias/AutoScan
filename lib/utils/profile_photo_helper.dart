import 'dart:convert';
import 'dart:typed_data';
import '../services/api_config.dart';

/// Utilitário para resolver, decodificar e validar fotos de perfil.
///
/// Evita que referências internas não resolvidas do storage (como blob paths
/// `usuarios/perfil/...` retornados pelo `/auth/me`) sejam tratadas como URL
/// ou base64 válidos e sobrescrevam a foto exibível salva localmente.
class ProfilePhotoHelper {
  /// Decodifica bytes de uma imagem em base64 (`data:image/...` ou base64 puro).
  static Uint8List? decodeBytes(String? rawPhoto) {
    if (rawPhoto == null) return null;
    try {
      final normalized = rawPhoto.trim();
      if (normalized.isEmpty) return null;

      final isDataUri = normalized.toLowerCase().startsWith('data:image');
      final commaIndex = normalized.indexOf(',');
      final base64Part = isDataUri && commaIndex > -1
          ? normalized.substring(commaIndex + 1)
          : normalized;

      final bytes = base64Decode(base64Part);
      // Evita falsos positivos com strings curtas válidas em base64 (ex.: "null", "none").
      if (!isDataUri && bytes.length < 16) return null;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// Resolve [rawPhoto] para uma URL HTTP/HTTPS exibível, ou retorna `null`
  /// para base64 ou referências internas não resolvidas (blob paths).
  static String? resolveUrl(String? rawPhoto) {
    if (rawPhoto == null) return null;
    final normalized = rawPhoto.trim();
    if (normalized.isEmpty) return null;
    final lower = normalized.toLowerCase();

    if (lower.startsWith('data:image')) return null;

    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return normalized;
    }

    final looksLikeImageFile =
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp');

    final looksRelativePath =
        normalized.startsWith('/') ||
        lower.startsWith('uploads/') ||
        lower.startsWith('images/') ||
        lower.startsWith('storage/') ||
        lower.contains('/uploads/') ||
        lower.contains('/images/');

    if (looksLikeImageFile && !normalized.contains('/')) {
      return '${ApiConfig.baseUrl}/uploads/$normalized';
    }

    if (!looksRelativePath) return null;
    if (normalized.startsWith('/')) {
      return '${ApiConfig.baseUrl}$normalized';
    }

    return '${ApiConfig.baseUrl}/$normalized';
  }

  /// Retorna `true` apenas se [rawPhoto] puder ser exibida como URL ou imagem base64.
  static bool isRenderable(String? rawPhoto) {
    if (rawPhoto == null || rawPhoto.trim().isEmpty) return false;
    return resolveUrl(rawPhoto) != null || decodeBytes(rawPhoto) != null;
  }
}
