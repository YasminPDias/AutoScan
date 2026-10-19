import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'api_config.dart';
import 'auth_storage.dart';
import 'logger_service.dart';
import 'push_service.dart';
import 'socket_service.dart';

/// Cliente HTTP centralizado com interceptação de 401 (refresh automático único),
/// tratamento de 403 em rotas empresariais e logout automático.
class ApiClient {
  static final _navigatorKey = navigatorKey; // vem do push_service.dart
  static Future<String?>? _refreshingToken;

  // ─── GET ──────────────────────────────────────────────────────────────────

  static Future<http.Response> get(
    String path, {
    required String token,
    Map<String, String>? extraHeaders,
  }) async {
    return _executarComRetry(
      path: path,
      token: token,
      executar: (tk) => http.get(_uri(path), headers: _headers(tk, extraHeaders)),
    );
  }

  // ─── POST ─────────────────────────────────────────────────────────────────

  static Future<http.Response> post(
    String path, {
    required String token,
    Map<String, dynamic>? body,
    Map<String, String>? extraHeaders,
  }) async {
    return _executarComRetry(
      path: path,
      token: token,
      executar: (tk) => http.post(
        _uri(path),
        headers: _headers(tk, extraHeaders),
        body: body != null ? jsonEncode(body) : null,
      ),
    );
  }

  // ─── PUT ──────────────────────────────────────────────────────────────────

  static Future<http.Response> put(
    String path, {
    required String token,
    Map<String, dynamic>? body,
    Map<String, String>? extraHeaders,
  }) async {
    return _executarComRetry(
      path: path,
      token: token,
      executar: (tk) => http.put(
        _uri(path),
        headers: _headers(tk, extraHeaders),
        body: body != null ? jsonEncode(body) : null,
      ),
    );
  }

  // ─── PATCH ────────────────────────────────────────────────────────────────

  static Future<http.Response> patch(
    String path, {
    required String token,
    Map<String, dynamic>? body,
    Map<String, String>? extraHeaders,
  }) async {
    return _executarComRetry(
      path: path,
      token: token,
      executar: (tk) => http.patch(
        _uri(path),
        headers: _headers(tk, extraHeaders),
        body: body != null ? jsonEncode(body) : null,
      ),
    );
  }

  // ─── DELETE ───────────────────────────────────────────────────────────────

  static Future<http.Response> delete(
    String path, {
    required String token,
    Map<String, dynamic>? body,
    Map<String, String>? extraHeaders,
  }) async {
    return _executarComRetry(
      path: path,
      token: token,
      executar: (tk) => http.delete(
        _uri(path),
        headers: _headers(tk, extraHeaders),
        body: body != null ? jsonEncode(body) : null,
      ),
    );
  }

  // ─── Orquestrador de requisição com retry em 401 e guarda de 403 ─────────

  static Future<http.Response> _executarComRetry({
    required String path,
    required String token,
    required Future<http.Response> Function(String tk) executar,
  }) async {
    final response = await executar(token);

    // Trata 403 em rota empresarial (ex: após downgrade o usuário perdeu acesso à empresa)
    if (response.statusCode == 403 && _isRotaEmpresarial(path)) {
      loggerService.w('403 em rota empresarial detectado ($path) — limpando contexto e recarregando');
      await AuthStorage.limparContextoEmpresarial();
      AuthStorage.atualizarUsuarioDoServidor();
      return response;
    }

    // Se retornou 401 e não é rota de login ou refresh, tenta fazer refresh do token uma única vez
    if (response.statusCode == 401 && !_isRotaAuth(path)) {
      loggerService.w('401 detectado em $path — tentando refresh do token');
      final novoToken = await _tentarRefresh();
      if (novoToken != null && novoToken.isNotEmpty) {
        final retryResponse = await executar(novoToken);
        if (retryResponse.statusCode == 401) {
          await tratarExpiracao(retryResponse.statusCode, retryResponse.body);
        }
        return retryResponse;
      } else {
        await tratarExpiracao(response.statusCode, response.body);
      }
    }

    return response;
  }

  static bool _isRotaAuth(String path) {
    final p = path.toLowerCase();
    return p.contains('/auth/login') || p.contains('/auth/refresh');
  }

  static bool _isRotaEmpresarial(String path) {
    final p = path.toLowerCase();
    return p.contains('/empresa') || p.contains('empresaid');
  }

  /// Executa um único refresh por vez (single-flight)
  static Future<String?> _tentarRefresh() async {
    if (_refreshingToken != null) {
      return _refreshingToken!;
    }
    _refreshingToken = _executarRefresh();
    try {
      return await _refreshingToken!;
    } finally {
      _refreshingToken = null;
    }
  }

  static Future<String?> _executarRefresh() async {
    final currentToken = await AuthStorage.getToken();
    if (currentToken == null) return null;

    try {
      final response = await http.post(
        _uri('/auth/refresh'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $currentToken',
        },
      );
      if (response.statusCode == 200) {
        String novoToken = '';
        try {
          final d = jsonDecode(response.body);
          if (d is String) {
            novoToken = d;
          } else if (d is Map && d['token'] != null) {
            novoToken = d['token'].toString();
          }
        } catch (_) {
          novoToken = response.body.trim();
        }

        if (novoToken.isNotEmpty) {
          await AuthStorage.saveToken(novoToken);
          return novoToken;
        }
      }
    } catch (_) {}
    return null;
  }

  // ─── Internos ─────────────────────────────────────────────────────────────

  static Uri uri(String path) => _uri(path);

  static Uri _uri(String path) {
    // suporta tanto '/conversas' quanto 'conversas' (com ou sem barra inicial)
    final clean = path.startsWith('/') ? path : '/$path';
    return Uri.parse('${_baseUrl()}$clean');
  }

  static String _baseUrl() => ApiConfig.baseUrl;

  static Map<String, String> _headers(String token, Map<String, String>? extra) {
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
      ...?extra,
    };
  }

  /// Publico: o upload multipart nao passa pelos helpers acima e precisa
  /// chamar isto direto. Antes de o endpoint ganhar AuthGuard, um token
  /// expirado no upload virava "Erro ao enviar imagem" sem redirect.
  static Future<void> tratarExpiracao(int statusCode, String body) async {
    if (statusCode != 401) return;

    loggerService.w('JWT expirado detectado — executando logout automático');

    String mensagem = 'Sua sessão foi encerrada. Faça login novamente.';
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['message'] != null) {
        mensagem = decoded['message'].toString();
      }
    } catch (_) {}

    try {
      await pushService.desregistrar();
    } catch (_) {}

    socketService.desconectar();
    await AuthStorage.clear();

    final context = _navigatorKey.currentContext;
    if (context != null && context.mounted) {
      Navigator.of(context).pushNamedAndRemoveUntil(
        '/login',
        (route) => false,
        arguments: {'mensagemErro': mensagem},
      );
    }
  }
}