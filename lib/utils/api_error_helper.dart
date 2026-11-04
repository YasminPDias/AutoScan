import 'dart:async';
import 'dart:convert';

/// Utilitário centralizado para higienização de erros de rede e respostas HTTP.
///
/// Garante que exceções técnicas cruas (`SocketException`, `ClientException`,
/// `TimeoutException`, URLs internas do servidor) ou páginas HTML de proxy
/// (`502 Bad Gateway`, `504 Gateway Timeout`) nunca estourem na tela do usuário.
class ApiErrorHelper {
  static const String msgSemConexao =
      'Sem conexão com a internet ou servidor indisponível. Verifique sua rede e tente novamente.';
  static const String msgTimeout =
      'O servidor demorou para responder. Verifique sua conexão e tente novamente.';
  static const String msgServidorIndisponivel =
      'O servidor está temporariamente indisponível. Tente novamente em instantes.';

  /// Converte qualquer exceção capturada em um `catch (e)` em uma mensagem
  /// amigável para exibição ao usuário final.
  static String formatarErroRede([Object? erro, String? padrao]) {
    if (erro == null) return padrao ?? msgSemConexao;
    if (erro is TimeoutException) return msgTimeout;

    final texto = erro.toString();
    final lower = texto.toLowerCase();

    if (lower.contains('timeoutexception') || lower.contains('timed out')) {
      return msgTimeout;
    }

    if (_pareceErroTecnicoDeRede(lower)) {
      return msgSemConexao;
    }

    if (_pareceHtmlOuGateway(lower)) {
      return msgServidorIndisponivel;
    }

    return limparMensagem(texto, padrao: padrao ?? msgSemConexao);
  }

  /// Extrai de forma segura a mensagem de erro de um corpo HTTP (`response.body`),
  /// protegendo contra respostas HTML (Nginx/Cloudflare 502/503/504) e corpos vazios.
  static String extrairMensagemServidor(
    String body,
    int statusCode, {
    String padrao = 'Não foi possível concluir a operação. Tente novamente.',
  }) {
    final trimmed = body.trim();

    if (trimmed.isNotEmpty && !_pareceHtmlOuGateway(trimmed.toLowerCase())) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          final raw = decoded['message'] ?? decoded['erro'] ?? decoded['error'];
          if (raw is List && raw.isNotEmpty) {
            final joined = raw.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).join('\n');
            if (joined.isNotEmpty) return limparMensagem(joined, padrao: padrao);
          } else if (raw != null && raw.toString().trim().isNotEmpty) {
            return limparMensagem(raw.toString().trim(), padrao: padrao);
          }
        } else if (decoded is String && decoded.trim().isNotEmpty) {
          return limparMensagem(decoded.trim(), padrao: padrao);
        }
      } catch (_) {
        // Se não for JSON válido, só aproveita o texto se for curto e não parecer técnico/HTML
        if (trimmed.length <= 180 &&
            !_pareceHtmlOuGateway(trimmed.toLowerCase()) &&
            !_pareceErroTecnicoDeRede(trimmed.toLowerCase())) {
          return trimmed;
        }
      }
    }

    return _mensagemPorStatusCode(statusCode, padrao: padrao);
  }

  /// Limpa qualquer string de erro (vinda de `result['message']` ou `e.toString()`)
  /// removendo prefixos técnicos e substituindo vazamentos de `SocketException` / HTML.
  static String limparMensagem(
    dynamic mensagemOuErro, {
    String padrao = 'Não foi possível concluir a operação. Tente novamente.',
  }) {
    if (mensagemOuErro == null) return padrao;
    if (mensagemOuErro is TimeoutException) return msgTimeout;

    var texto = mensagemOuErro.toString().trim();
    if (texto.isEmpty) return padrao;

    final lower = texto.toLowerCase();

    if (lower.contains('timeoutexception') || lower.contains('timed out')) {
      return msgTimeout;
    }

    if (_pareceErroTecnicoDeRede(lower)) {
      return msgSemConexao;
    }

    if (_pareceHtmlOuGateway(lower)) {
      return msgServidorIndisponivel;
    }

    // Remove prefixos repetitivos como "Exception: " ou "Erro: Exception: "
    texto = texto.replaceFirst(RegExp(r'^(Erro:\s*)?Exception:\s*', caseSensitive: false), '').trim();

    return texto.isNotEmpty ? texto : padrao;
  }

  static bool _pareceErroTecnicoDeRede(String lower) {
    return lower.contains('socketexception') ||
        lower.contains('clientexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('xmlhttprequest') ||
        lower.contains('failed to fetch') ||
        lower.contains('handshakeexception') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('connection closed') ||
        lower.contains('software caused connection abort') ||
        lower.contains('network is unreachable') ||
        lower.contains('no address associated with hostname') ||
        lower.contains('os error:') ||
        lower.contains('errno =') ||
        lower.contains('uri=http');
  }

  static bool _pareceHtmlOuGateway(String lower) {
    return lower.contains('<html') ||
        lower.contains('<!doctype') ||
        lower.contains('<head>') ||
        lower.contains('<body>') ||
        lower.contains('502 bad gateway') ||
        lower.contains('503 service') ||
        lower.contains('504 gateway') ||
        lower.contains('cloudflare') ||
        lower.contains('nginx/');
  }

  static String _mensagemPorStatusCode(int statusCode, {required String padrao}) {
    if (statusCode == 400 || statusCode == 422) {
      return 'Dados inválidos. Verifique as informações preenchidas.';
    }
    if (statusCode == 401) {
      return 'Sessão expirada. Faça login novamente.';
    }
    if (statusCode == 403) {
      return 'Você não tem permissão para realizar esta ação.';
    }
    if (statusCode == 404) {
      return padrao;
    }
    if (statusCode == 413) {
      return 'O arquivo enviado é muito grande.';
    }
    if (statusCode == 429) {
      return 'Muitas tentativas. Aguarde alguns instantes e tente novamente.';
    }
    if (statusCode >= 500) {
      return msgServidorIndisponivel;
    }
    return padrao;
  }
}

