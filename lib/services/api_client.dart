import 'dart:async';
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
///
/// Nota sobre rotação de tokens no backend:
/// - Atualmente o backend mantém tokens recentes em um ZSET do Redis por
///   compatibilidade temporária.
/// - Futuramente apenas o token atual será aceito (o anterior será invalidado
///   imediatamente após `/auth/refresh`).
/// - Por isso nenhuma chamada deve reutilizar tokens antigos em cache: todas
///   as requisições HTTP e Multipart passam por [_executarComRetry], que lê
///   `AuthStorage.getTokenSync()` imediatamente antes do envio e deduplica
///   qualquer refresh concorrente.
class ApiClient {
  static final _navigatorKey = navigatorKey; // vem do push_service.dart
  static _OperacaoRefresh? _refreshEmAndamento;

  /// Timeout padrão para requisições HTTP regulares.
  static const Duration defaultTimeout = Duration(seconds: 25);

  /// Timeout estendido para uploads de mídia e operações pesadas (ex.: IA).
  static const Duration longTimeout = Duration(seconds: 60);

  /// Cancela referências a operações de refresh pendentes (ex.: ao encerrar ou excluir a conta).
  static void cancelarOperacoesPendentes() {
    _refreshEmAndamento = null;
  }

  /// Se houver um refresh em andamento, aguarda sua conclusão antes de prosseguir.
  static Future<void> aguardarRefreshEmAndamento() async {
    final emAndamento = _refreshEmAndamento;
    if (emAndamento != null) {
      try {
        await emAndamento.future;
      } catch (_) {}
    }
  }

  // ─── GET ──────────────────────────────────────────────────────────────────

  static Future<http.Response> get(
    String path, {
    required String token,
    Map<String, String>? extraHeaders,
    Duration? timeout,
  }) async {
    return _executarComRetry(
      path: path,
      token: token,
      executar: (tk) => http
          .get(_uri(path), headers: _headers(tk, extraHeaders))
          .timeout(timeout ?? defaultTimeout),
    );
  }

  // ─── POST ─────────────────────────────────────────────────────────────────

  static Future<http.Response> post(
    String path, {
    required String token,
    Map<String, dynamic>? body,
    Map<String, String>? extraHeaders,
    Duration? timeout,
  }) async {
    return _executarComRetry(
      path: path,
      token: token,
      executar: (tk) => http
          .post(
            _uri(path),
            headers: _headers(tk, extraHeaders),
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(timeout ?? defaultTimeout),
    );
  }

  // ─── PUT ──────────────────────────────────────────────────────────────────

  static Future<http.Response> put(
    String path, {
    required String token,
    Map<String, dynamic>? body,
    Map<String, String>? extraHeaders,
    Duration? timeout,
  }) async {
    return _executarComRetry(
      path: path,
      token: token,
      executar: (tk) => http
          .put(
            _uri(path),
            headers: _headers(tk, extraHeaders),
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(timeout ?? defaultTimeout),
    );
  }

  // ─── PATCH ────────────────────────────────────────────────────────────────

  static Future<http.Response> patch(
    String path, {
    required String token,
    Map<String, dynamic>? body,
    Map<String, String>? extraHeaders,
    Duration? timeout,
  }) async {
    return _executarComRetry(
      path: path,
      token: token,
      executar: (tk) => http
          .patch(
            _uri(path),
            headers: _headers(tk, extraHeaders),
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(timeout ?? defaultTimeout),
    );
  }

  // ─── DELETE ───────────────────────────────────────────────────────────────

  static Future<http.Response> delete(
    String path, {
    required String token,
    Map<String, dynamic>? body,
    Map<String, String>? extraHeaders,
    Duration? timeout,
  }) async {
    return _executarComRetry(
      path: path,
      token: token,
      executar: (tk) => http
          .delete(
            _uri(path),
            headers: _headers(tk, extraHeaders),
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(timeout ?? defaultTimeout),
    );
  }

  // ─── MULTIPART ────────────────────────────────────────────────────────────

  /// Executa um `MultipartRequest` autenticado com a mesma proteção do [ApiClient]:
  /// busca o token salvo imediatamente antes do envio e, em caso de `401`,
  /// reconstrói a requisição com o token atualizado/renovado.
  static Future<http.Response> multipart(
    String path, {
    required String token,
    required FutureOr<http.MultipartRequest> Function(String tk) construir,
    Duration? timeout,
  }) async {
    return _executarComRetry(
      path: path,
      token: token,
      executar: (tk) async {
        final request = await construir(tk);
        request.headers['Authorization'] = 'Bearer $tk';
        final streamed = await request.send().timeout(timeout ?? longTimeout);
        return http.Response.fromStream(streamed).timeout(timeout ?? longTimeout);
      },
    );
  }

  // ─── Orquestrador de requisição com retry em 401 e guarda de 403 ─────────

  static Future<http.Response> _executarComRetry({
    required String path,
    required String token,
    required Future<http.Response> Function(String tk) executar,
  }) async {
    // Se já houver um refresh em andamento no momento do envio, aguarda para
    // já sair com o token novo.
    if (!_isRotaAuth(path) && _refreshEmAndamento != null) {
      await aguardarRefreshEmAndamento();
    }

    // Usa sempre o token mais recente salvo no AuthStorage, impedindo que uma
    // tela com `_token` antigo em memória reutilize um token já substituído.
    final tokenSalvoInicial = AuthStorage.getTokenSync();
    final tokenEfetivo =
        (tokenSalvoInicial != null && tokenSalvoInicial.isNotEmpty)
            ? tokenSalvoInicial
            : token;

    final response = await executar(tokenEfetivo);

    // Trata 403 em rota empresarial: não faz logout nem refresh cego.
    // Sincroniza via GET /auth/me (que só fará refresh se a função tiver mudado).
    if (response.statusCode == 403 && _isRotaEmpresarial(path)) {
      loggerService.w('403 em rota empresarial detectado ($path) — sincronizando /auth/me');
      unawaited(AuthStorage.atualizarUsuarioDoServidor());
      return response;
    }

    // Se retornou 401 e não é rota de login ou refresh, tenta usar o token salvo
    // mais recente ou fazer refresh uma única vez.
    if (response.statusCode == 401 && !_isRotaAuth(path)) {
      final tokenSalvo = await AuthStorage.getToken();
      if (tokenSalvo != null && tokenSalvo.isNotEmpty && tokenSalvo != tokenEfetivo) {
        loggerService.w('401 em $path com token defasado — repetindo com o token salvo mais recente');
        final retryAtual = await executar(tokenSalvo);
        if (retryAtual.statusCode != 401) {
          return retryAtual;
        }
      }

      loggerService.w('401 detectado em $path — tentando refresh do token');
      final resultado = await renovarToken();
      final novoToken = resultado.token;
      if (novoToken != null && novoToken.isNotEmpty) {
        final retryResponse = await executar(novoToken);
        if (retryResponse.statusCode == 401) {
          await tratarExpiracao(retryResponse.statusCode, retryResponse.body);
        }
        return retryResponse;
      }

      if (!resultado.credencialRejeitada) {
        // Timeout, sem conexão, 5xx ou 403: NÃO desloga. Repassa a resposta
        // original para a UI tratar / exibir mensagem de conexão ou permissão.
        loggerService.w('Refresh não realizado em $path (rede/5xx/403) — sessão mantida');
      }
    }

    return response;
  }

  static bool _isRotaAuth(String path) {
    final p = path.toLowerCase();
    return p.contains('/auth/login') ||
        p.contains('/auth/refresh') ||
        p.contains('/auth/senha') ||
        p.contains('/auth/conta');
  }

  static bool _isRotaEmpresarial(String path) {
    final p = path.toLowerCase();
    return p.contains('/empresa') || p.contains('empresaid');
  }

  /// Centraliza e deduplica refreshes concorrentes (single-flight) em todo o app.
  ///
  /// Se [reconectarSocket] for `true` (ex.: mudança de função/privilégio),
  /// desconecta e reconecta o WebSocket após salvar o novo token para reautenticar
  /// o handshake e reentrar nas salas ativas.
  static Future<ResultadoRefresh> renovarToken({
    bool reconectarSocket = false,
  }) async {
    var op = _refreshEmAndamento;
    if (op != null) {
      if (reconectarSocket) {
        op.reconectarSocket = true;
      }
      final resultado = await op.future;
      if (reconectarSocket && !op.socketReconectado && resultado.token != null) {
        op.socketReconectado = true;
        socketService.reconectarComNovoToken(resultado.token!);
      }
      return resultado;
    }

    op = _OperacaoRefresh(reconectarSocket: reconectarSocket);
    _refreshEmAndamento = op;
    op.future = _executarRefresh(op);
    try {
      final resultado = await op.future;
      if (op.reconectarSocket && !op.socketReconectado && resultado.token != null) {
        op.socketReconectado = true;
        socketService.reconectarComNovoToken(resultado.token!);
      }
      return resultado;
    } finally {
      if (identical(_refreshEmAndamento, op)) {
        _refreshEmAndamento = null;
      }
    }
  }

  static Future<ResultadoRefresh> _executarRefresh(_OperacaoRefresh op) async {
    final currentToken = await AuthStorage.getToken();
    if (currentToken == null || currentToken.isEmpty) {
      await tratarExpiracao(401, '');
      return const ResultadoRefresh.rejeitado();
    }

    try {
      final response = await http
          .post(
            _uri('/auth/refresh'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $currentToken',
            },
          )
          .timeout(const Duration(seconds: 15));

      // Somente 401 no refresh significa sessão/token inválido → limpar sessão.
      if (response.statusCode == 401) {
        await tratarExpiracao(401, response.body);
        return const ResultadoRefresh.rejeitado();
      }

      // 403 representa falta de permissão e não deve provocar logout global.
      if (response.statusCode == 403) {
        loggerService.w('403 em /auth/refresh — tratado como falta de permissão (sem logout)');
        return const ResultadoRefresh.semPermissao();
      }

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
          // Salva o novo token ANTES de qualquer chamada subsequente ou reconexão.
          await AuthStorage.saveToken(novoToken);

          if (op.reconectarSocket) {
            op.socketReconectado = true;
            socketService.reconectarComNovoToken(novoToken);
          } else {
            socketService.atualizarToken(novoToken);
          }
          return ResultadoRefresh.sucesso(novoToken);
        }
      }
    } catch (e) {
      // TimeoutException, SocketException, ClientException etc.: falha de rede.
      loggerService.w('Falha de rede ao renovar token: $e');
    }
    // 5xx, resposta inesperada ou erro de rede: falha transitória, sem logout.
    return const ResultadoRefresh.falhaTransitoria();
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

  /// Executa logout automático quando o refresh falha explicitamente com 401.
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

/// Resultado do refresh centralizado.
///
/// Distingue rejeição explícita da credencial (`401` → logout) de falta de
/// permissão (`403`) e falhas transitórias (timeout, sem conexão, `5xx`),
/// que mantêm a sessão ativa.
class ResultadoRefresh {
  final String? token;
  final bool credencialRejeitada;

  const ResultadoRefresh.sucesso(String this.token) : credencialRejeitada = false;
  const ResultadoRefresh.rejeitado()
      : token = null,
        credencialRejeitada = true;
  const ResultadoRefresh.semPermissao()
      : token = null,
        credencialRejeitada = false;
  const ResultadoRefresh.falhaTransitoria()
      : token = null,
        credencialRejeitada = false;
}

class _OperacaoRefresh {
  bool reconectarSocket;
  bool socketReconectado = false;
  late final Future<ResultadoRefresh> future;

  _OperacaoRefresh({required this.reconectarSocket});
}