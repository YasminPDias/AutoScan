import 'dart:convert';
import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'api_client.dart';
import 'api_config.dart';
import 'auth_storage.dart';
import 'logger_service.dart';
import 'push_service.dart';
import 'socket_service.dart';
import 'chat_read_tracker.dart';

class AuthService {
  static String _pickString(Map<String, dynamic> source, List<String> keys) {
    for (final key in keys) {
      final value = source[key];
      if (value != null && value.toString().trim().isNotEmpty) {
        return value.toString();
      }
    }
    return '';
  }

  static Future<Map<String, dynamic>> login({
    required String email,
    required String senha,
  }) async {
    loggerService.d('Iniciando login para email: $email');

    final response = await http.post(
      Uri.parse('${ApiConfig.baseUrl}/auth/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email, 'senha': senha}),
    );

    loggerService.d('Resposta de login - Status: ${response.statusCode}');

    if (response.statusCode == 200 || response.statusCode == 201) {
      dynamic decoded;
      try {
        decoded = jsonDecode(response.body);
      } catch (_) {
        decoded = response.body.trim();
      }

      String token = '';
      String nome = '';
      String sobrenome = '';
      String userEmail = email;
      String id = '';
      String fotoPerfil = '';
      String funcao = '';
      String telefone = '';
      String memberSince = '';

      if (decoded is String) {
        token = decoded;
      } else if (decoded is Map<String, dynamic>) {
        token = _pickString(decoded, [
          'token',
          'access_token',
          'accessToken',
          'jwt',
        ]);

        final dynamic nested =
            decoded['usuario'] ?? decoded['user'] ?? decoded['data'];
        Map<String, dynamic> userMap = <String, dynamic>{};
        if (nested is Map<String, dynamic>) {
          userMap = nested;
        }

        nome = _pickString(userMap, ['nome', 'name', 'firstName']);
        if (nome.isEmpty) {
          nome = _pickString(decoded, ['nome', 'name', 'firstName']);
        }

        sobrenome = _pickString(userMap, ['sobrenome', 'lastName', 'surname']);
        if (sobrenome.isEmpty) {
          sobrenome = _pickString(decoded, [
            'sobrenome',
            'lastName',
            'surname',
          ]);
        }

        final mappedEmail = _pickString(userMap, ['email', 'mail']);
        userEmail = mappedEmail.isNotEmpty
            ? mappedEmail
            : _pickString(decoded, ['email', 'mail']);
        if (userEmail.isEmpty) userEmail = email;

        id = _pickString(userMap, ['id', 'usuarioId', 'userId', 'sub']);
        if (id.isEmpty) {
          id = _pickString(decoded, ['id', 'usuarioId', 'userId', 'sub']);
        }

        fotoPerfil = _pickString(userMap, [
          'fotoPerfil',
          'profilePhoto',
          'avatar',
          'picture',
        ]);
        if (fotoPerfil.isEmpty) {
          fotoPerfil = _pickString(decoded, [
            'fotoPerfil',
            'profilePhoto',
            'avatar',
            'picture',
          ]);
        }

        funcao = _pickString(userMap, ['funcao', 'role', 'perfil']);
        if (funcao.isEmpty) {
          funcao = _pickString(decoded, ['funcao', 'role', 'perfil']);
        }

        telefone = _pickString(userMap, ['telefone', 'phone', 'celular']);
        if (telefone.isEmpty) {
          telefone = _pickString(decoded, ['telefone', 'phone', 'celular']);
        }

        memberSince = _pickString(userMap, [
          'createdAt',
          'dataCriacao',
          'created_at',
          'membroDesde',
        ]);
        if (memberSince.isEmpty) {
          memberSince = _pickString(decoded, [
            'createdAt',
            'dataCriacao',
            'created_at',
            'membroDesde',
          ]);
        }
      }

      loggerService.i('Login realizado com sucesso para: $userEmail');
      return {
        'success': true,
        'token': token,
        'id': id,
        'nome': nome,
        'sobrenome': sobrenome,
        'email': userEmail,
        'fotoPerfil': fotoPerfil,
        'funcao': funcao,
        'telefone': telefone,
        'memberSince': memberSince,
      };
    } else {
      loggerService.w(
        'Falha no login para $email - Status: ${response.statusCode}',
      );
      String message = 'Credenciais inválidas.';
      try {
        final data = jsonDecode(response.body);
        if (data is Map) {
          message = data['message'] ?? data['error'] ?? message;
        }
      } catch (_) {
        if (response.body.isNotEmpty) message = response.body;
      }
      return {'success': false, 'message': message};
    }
  }

  static Map<String, dynamic> _normalizeUserPayload(dynamic raw) {
    if (raw is! Map<String, dynamic>) {
      return {
        'id': '',
        'nome': '',
        'sobrenome': '',
        'email': '',
        'fotoPerfil': '',
        'funcao': '',
        'telefone': '',
        'memberSince': '',
      };
    }

    final nested = raw['usuario'] ?? raw['user'] ?? raw['data'];
    final userMap = nested is Map<String, dynamic>
        ? nested
        : <String, dynamic>{};

    final id =
        _pickString(userMap, ['id', 'usuarioId', 'userId', 'sub']).isNotEmpty
        ? _pickString(userMap, ['id', 'usuarioId', 'userId', 'sub'])
        : _pickString(raw, ['id', 'usuarioId', 'userId', 'sub']);

    final nome = _pickString(userMap, ['nome', 'name', 'firstName']).isNotEmpty
        ? _pickString(userMap, ['nome', 'name', 'firstName'])
        : _pickString(raw, ['nome', 'name', 'firstName']);

    final sobrenome =
        _pickString(userMap, ['sobrenome', 'lastName', 'surname']).isNotEmpty
        ? _pickString(userMap, ['sobrenome', 'lastName', 'surname'])
        : _pickString(raw, ['sobrenome', 'lastName', 'surname']);

    final email = _pickString(userMap, ['email', 'mail']).isNotEmpty
        ? _pickString(userMap, ['email', 'mail'])
        : _pickString(raw, ['email', 'mail']);

    final fotoPerfil =
        _pickString(userMap, [
          'fotoPerfil',
          'profilePhoto',
          'avatar',
          'picture',
        ]).isNotEmpty
        ? _pickString(userMap, [
            'fotoPerfil',
            'profilePhoto',
            'avatar',
            'picture',
          ])
        : _pickString(raw, ['fotoPerfil', 'profilePhoto', 'avatar', 'picture']);

    final funcao = _pickString(userMap, ['funcao', 'role', 'perfil']).isNotEmpty
        ? _pickString(userMap, ['funcao', 'role', 'perfil'])
        : _pickString(raw, ['funcao', 'role', 'perfil']);

    final telefone =
        _pickString(userMap, ['telefone', 'phone', 'celular']).isNotEmpty
        ? _pickString(userMap, ['telefone', 'phone', 'celular'])
        : _pickString(raw, ['telefone', 'phone', 'celular']);

    final memberSince =
        _pickString(userMap, [
          'createdAt',
          'dataCriacao',
          'created_at',
          'membroDesde',
        ]).isNotEmpty
        ? _pickString(userMap, [
            'createdAt',
            'dataCriacao',
            'created_at',
            'membroDesde',
          ])
        : _pickString(raw, [
            'createdAt',
            'dataCriacao',
            'created_at',
            'membroDesde',
          ]);

    return {
      'id': id,
      'nome': nome,
      'sobrenome': sobrenome,
      'email': email,
      'fotoPerfil': fotoPerfil,
      'funcao': funcao,
      'telefone': telefone,
      'memberSince': memberSince,
    };
  }

  static Future<Map<String, dynamic>> buscarPerfilCompleto({
    required String token,
    String? userId,
    String? email,
  }) async {
    final paths = <String>[];
    if (userId != null && userId.trim().isNotEmpty) {
      paths.add('/usuario/${userId.trim()}');
    }
    paths.add('/usuario');

    for (final path in paths) {
      try {
        final response = await ApiClient.get(path, token: token);
        logN.w(
          '[buscarPerfilCompleto] GET $path -> ${response.statusCode} | body: ${response.body}',
        );
        if (response.statusCode != 200 && response.statusCode != 201) {
          continue;
        }

        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          final normalized = _normalizeUserPayload(decoded);
          logN.w(
            '[buscarPerfilCompleto] fotoPerfil normalizado (map): ${normalized['fotoPerfil']}',
          );
          if (normalized['email'].toString().isEmpty && email != null) {
            normalized['email'] = email;
          }
          return {'success': true, ...normalized};
        }

        if (decoded is List) {
          Map<String, dynamic>? matched;
          if (userId != null && userId.trim().isNotEmpty) {
            for (final item in decoded) {
              if (item is Map<String, dynamic>) {
                final normalized = _normalizeUserPayload(item);
                if (normalized['id'].toString().trim() == userId.trim()) {
                  matched = normalized;
                  break;
                }
              }
            }
          }

          if (matched == null && email != null && email.trim().isNotEmpty) {
            for (final item in decoded) {
              if (item is Map<String, dynamic>) {
                final normalized = _normalizeUserPayload(item);
                if (normalized['email'].toString().toLowerCase().trim() ==
                    email.toLowerCase().trim()) {
                  matched = normalized;
                  break;
                }
              }
            }
          }

          if (matched != null) {
            logN.w(
              '[buscarPerfilCompleto] fotoPerfil normalizado (list): ${matched['fotoPerfil']}',
            );
            return {'success': true, ...matched};
          }
        }
      } catch (_) {
        continue;
      }
    }

    return {'success': false};
  }

  static Future<Map<String, dynamic>> registrar({
    required String nome,
    required String sobrenome,
    required String email,
    required String senha,
    required String confirmarSenha,
    required String telefone,
    String? funcao,
    String? fotoPerfil,
    List<int>? fotoPerfilArquivoBytes,
    String? fotoPerfilArquivoNome,
  }) async {
    loggerService.d('Iniciando registro de novo usuário: $email');

    final endpoint = Uri.parse('${ApiConfig.baseUrl}/auth/registrar');
    http.Response? response;

    final hasArquivo =
        fotoPerfilArquivoBytes != null && fotoPerfilArquivoBytes.isNotEmpty;

    if (hasArquivo) {
      final request = http.MultipartRequest('POST', endpoint)
        ..fields['nome'] = nome
        ..fields['sobrenome'] = sobrenome
        ..fields['email'] = email
        ..fields['senha'] = senha
        ..fields['confirmarSenha'] = confirmarSenha
        ..fields['telefone'] = telefone;

      request.files.add(
        http.MultipartFile.fromBytes(
          'fotoPerfilArquivo',
          fotoPerfilArquivoBytes,
          filename:
              (fotoPerfilArquivoNome != null &&
                  fotoPerfilArquivoNome.trim().isNotEmpty)
              ? fotoPerfilArquivoNome.trim()
              : 'perfil.jpg',
        ),
      );

      final streamed = await request.send();
      response = await http.Response.fromStream(streamed);
    } else {
      final Map<String, dynamic> body = {
        'nome': nome,
        'sobrenome': sobrenome,
        'email': email,
        'senha': senha,
        'confirmarSenha': confirmarSenha,
        'telefone': telefone,
      };

      if (fotoPerfil != null && fotoPerfil.isNotEmpty) {
        body['fotoPerfil'] = 'data:image/jpeg;base64,$fotoPerfil';
      }

      response = await http.post(
        endpoint,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );
    }

    loggerService.d('Resposta de registro - Status: ${response.statusCode}');

   if (response.statusCode == 200 || response.statusCode == 201) {
  String token = '';
  String mensagem = '';

  try {
    dynamic decoded = jsonDecode(response.body);

    if (decoded is String) {
      // backend retornou o token cru
      token = decoded;
    } else if (decoded is Map<String, dynamic>) {
      token = (decoded['token'] ?? '').toString();
      mensagem = (decoded['mensagem'] ?? '').toString();
    }
  } catch (_) {
    // se não for JSON, é o token cru direto
    token = response.body.trim();
  }

  return {
    'success': true,
    'token': token,
    'mensagem': mensagem,
  };

    } else {
      String message = 'Erro ao criar conta. (${response.statusCode})';
      try {
        final data = jsonDecode(response.body);
        if (data is Map) {
          message = data['message'] ?? data['error'] ?? message;
        } else if (data is String) {
          message = data;
        }
      } catch (_) {
        if (response.body.isNotEmpty) {
          message = '${response.statusCode}: ${response.body}';
        }
      }
      return {'success': false, 'message': message};
    }
  }

  static Future<Map<String, dynamic>> atualizarPerfil({
    required String token,
    required String nome,
    required String sobrenome,
    required String telefone,
    String? fotoPerfil,
    List<int>? fotoPerfilArquivoBytes,
    String? fotoPerfilArquivoNome,
  }) async {
    loggerService.d('Atualizando perfil do usuário');
    final nomeCompleto = '$nome $sobrenome'.trim();

    final endpoint = Uri.parse('${ApiConfig.baseUrl}/auth/perfil');

    http.Response response;
    final hasArquivo =
        fotoPerfilArquivoBytes != null && fotoPerfilArquivoBytes.isNotEmpty;

    if (hasArquivo) {
      response = await ApiClient.multipart(
        '/auth/perfil',
        token: token,
        construir: (_) {
          final request = http.MultipartRequest('PUT', endpoint)
            ..fields['nome'] = nome
            ..fields['sobrenome'] = sobrenome
            ..fields['telefone'] = telefone;

          request.files.add(
            http.MultipartFile.fromBytes(
              'fotoPerfilArquivo',
              fotoPerfilArquivoBytes,
              filename:
                  (fotoPerfilArquivoNome != null &&
                      fotoPerfilArquivoNome.trim().isNotEmpty)
                  ? fotoPerfilArquivoNome.trim()
                  : 'perfil.jpg',
            ),
          );
          return request;
        },
      );
    } else {
      final Map<String, dynamic> body = {
        'nome': nome,
        'sobrenome': sobrenome,
        'telefone': telefone,
      };

      if (fotoPerfil != null && fotoPerfil.isNotEmpty) {
        body['fotoPerfil'] = 'data:image/jpeg;base64,$fotoPerfil';
      }

      response = await ApiClient.put(
        '/auth/perfil',
        token: token,
        body: body,
      );
    }

    loggerService.d('Resposta de atualização - Status: ${response.statusCode}');

    if (response.statusCode == 200 || response.statusCode == 201) {
      String? newPhoto;
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          final dynamic nested =
              decoded['usuario'] ?? decoded['user'] ?? decoded['data'];
          Map<String, dynamic> userMap = <String, dynamic>{};
          if (nested is Map<String, dynamic>) {
            userMap = nested;
          }
          final extracted = _pickString(
            userMap.isNotEmpty ? userMap : decoded,
            ['fotoPerfil', 'profilePhoto', 'avatar', 'picture', 'foto'],
          );
          if (extracted.isNotEmpty) {
            newPhoto = extracted;
          }
        }
      } catch (_) {}

      if ((newPhoto == null || newPhoto.isEmpty) &&
          hasArquivo &&
          fotoPerfilArquivoBytes != null) {
        newPhoto = base64Encode(fotoPerfilArquivoBytes);
      } else if ((newPhoto == null || newPhoto.isEmpty) &&
          fotoPerfil != null &&
          fotoPerfil.isNotEmpty) {
        newPhoto = fotoPerfil;
      }

      // Atualizar dados locais após sucesso (incluindo foto de perfil!)
      await AuthStorage.saveUser(
        name: nomeCompleto,
        phone: telefone,
        profilePhoto: newPhoto,
      );

      return {'success': true};
    } else {
      String message = 'Erro ao atualizar perfil. (${response.statusCode})';
      try {
        final data = jsonDecode(response.body);
        if (data is Map) {
          message = data['message'] ?? data['error'] ?? message;
        } else if (data is String) {
          message = data;
        }
      } catch (_) {
        if (response.body.isNotEmpty) {
          message = '${response.statusCode}: ${response.body}';
        }
      }
      return {'success': false, 'message': message};
    }
  }

  static Future<Map<String, dynamic>> alterarSenha({
    required String token,
    required String senhaAtual,
    required String novaSenha,
    required String confirmarNovaSenha,
  }) async {
    loggerService.d('Iniciando alteração de senha');

    // Lê o token mais recente do AuthStorage imediatamente antes do envio.
    // Não passa pelo retry de 401 do ApiClient porque, em /auth/senha, um 401
    // pode significar "senha atual incorreta" e não deve deslogar o usuário.
    final tokenAtual = await AuthStorage.getToken();
    final tokenEfetivo =
        (tokenAtual != null && tokenAtual.isNotEmpty) ? tokenAtual : token;

    final endpoint = Uri.parse('${ApiConfig.baseUrl}/auth/senha');
    final headers = {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $tokenEfetivo',
    };

    final body = jsonEncode({
      'senhaAtual': senhaAtual,
      'novaSenha': novaSenha,
      'confirmarNovaSenha': confirmarNovaSenha,
    });

    try {
      final response = await http.put(
        endpoint,
        headers: headers,
        body: body,
      );

      loggerService.d('Resposta de alterar senha - Status: ${response.statusCode}');

      if (response.statusCode == 200 || response.statusCode == 201) {
        return {'success': true};
      } else {
        String message = 'Erro ao alterar senha. (${response.statusCode})';
        try {
          final data = jsonDecode(response.body);
          if (data is Map) {
            message = data['message'] ?? data['error'] ?? message;
          }
        } catch (_) {}
        return {'success': false, 'message': message};
      }
    } catch (e) {
      loggerService.e('Erro de conexão ao alterar senha: $e');
      return {'success': false, 'message': 'Erro de conexão. Tente novamente.'};
    }
  }

  static bool _exclusaoEmAndamento = false;

  /// Limpa toda a sessão local, caches de usuário/empresa/plano, conversas,
  /// imagens em memória, WebSocket, token FCM local e operações pendentes,
  /// sem chamar `POST /auth/logout` no servidor (usado quando o backend já
  /// invalidou a sessão, como após `DELETE /auth/conta` 204).
  static Future<void> limparSessaoLocal() async {
    ApiClient.cancelarOperacoesPendentes();
    await pushService.limparTokenLocal();
    socketService.desconectar();
    ChatReadTracker.limpar();
    AssinaturaStore.instancia.limpar();
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
    await AuthStorage.clear();
  }

  /// Ponto único de logout — invalida a sessão no backend, desregistra o
  /// push, desconecta o socket, limpa a sessão salva, e navega pro login.
  static Future<void> logout(BuildContext context) async {
    final token = await AuthStorage.getToken();

    // invalida a sessão no Redis do backend — qualquer outro dispositivo
    // com o mesmo token recebe 401 na próxima requisição e é deslogado
    // automaticamente pelo ApiClient
    if (token != null) {
      try {
        await http.post(
          Uri.parse('${ApiConfig.baseUrl}/auth/logout'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
        );
      } catch (_) {
        // falha de rede não impede o logout local
      }
    }

    await pushService.desregistrar(); // precisa do token ainda válido
    await limparSessaoLocal();

    if (context.mounted) {
      Navigator.pushNamedAndRemoveUntil(context, '/login', (route) => false);
    }
  }

  /// Exclui permanentemente a conta do usuário autenticado (`DELETE /auth/conta`).
  ///
  /// Regras do contrato:
  /// - Envia uma única requisição autenticada com `{"senha": ...}` (sem ID na URL ou corpo).
  /// - Nunca salva, loga ou envia a senha para analytics.
  /// - Não faz refresh nem repete a chamada.
  /// - Não chama `POST /auth/logout` após `204`.
  /// - Em `204`: limpa token, sessão e todos os caches locais.
  /// - Em `400`: retorna erro de validação para pedir a senha novamente.
  /// - Em `401`: distingue senha incorreta (`sessaoInvalida: false`) de sessão/token
  ///   inválido (`sessaoInvalida: true`, limpando a sessão local).
  /// - Em `404`: trata como sessão encerrada (`sessaoInvalida: true`) e limpa sessão local.
  /// - Em `5xx` ou falha de rede: mantém a conta local e permite nova tentativa.
  static Future<Map<String, dynamic>> excluirConta({
    required String senha,
  }) async {
    if (_exclusaoEmAndamento) {
      return {
        'success': false,
        'statusCode': 409,
        'sessaoInvalida': false,
        'message': 'Exclusão de conta já está em andamento.',
      };
    }

    if (senha.trim().isEmpty) {
      return {
        'success': false,
        'statusCode': 400,
        'sessaoInvalida': false,
        'message': 'Digite sua senha atual para confirmar a exclusão.',
      };
    }

    _exclusaoEmAndamento = true;
    try {
      await ApiClient.aguardarRefreshEmAndamento();

      final token = await AuthStorage.getToken();
      if (token == null || token.trim().isEmpty || !AuthStorage.isLoggedInSync()) {
        await limparSessaoLocal();
        return {
          'success': false,
          'statusCode': 401,
          'sessaoInvalida': true,
          'message': 'Sua sessão expirou. Faça login novamente.',
        };
      }

      loggerService.d('Iniciando solicitação de exclusão da própria conta');

      final response = await http.delete(
        Uri.parse('${ApiConfig.baseUrl}/auth/conta'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'senha': senha}),
      );

      loggerService.d(
        'Resposta DELETE /auth/conta - Status: ${response.statusCode}',
      );

      // 204 No Content (sem corpo JSON) — Conta excluída
      if (response.statusCode == 204 || response.statusCode == 200) {
        await limparSessaoLocal();
        return {
          'success': true,
          'statusCode': response.statusCode,
          'sessaoInvalida': false,
        };
      }

      final extractedMessage = _extrairMensagemErro(response.body);

      // 400 Bad Request — Corpo inválido
      if (response.statusCode == 400) {
        return {
          'success': false,
          'statusCode': 400,
          'sessaoInvalida': false,
          'message': extractedMessage.isNotEmpty
              ? extractedMessage
              : 'Informe sua senha atual para confirmar a exclusão.',
        };
      }

      // 401 Unauthorized — Token ausente/expirado ou senha incorreta
      if (response.statusCode == 401) {
        final sessaoInvalida = _isSessaoInvalidaEm401(extractedMessage);
        if (sessaoInvalida) {
          await limparSessaoLocal();
          return {
            'success': false,
            'statusCode': 401,
            'sessaoInvalida': true,
            'message': extractedMessage.isNotEmpty &&
                    extractedMessage.toLowerCase() != 'unauthorized'
                ? extractedMessage
                : 'Sua sessão expirou. Faça login novamente.',
          };
        }
        return {
          'success': false,
          'statusCode': 401,
          'sessaoInvalida': false,
          'message': extractedMessage.isNotEmpty
              ? extractedMessage
              : 'Senha incorreta. Verifique e tente novamente.',
        };
      }

      // 404 Not Found — Usuário não encontrado -> tratar como sessão encerrada
      if (response.statusCode == 404) {
        await limparSessaoLocal();
        return {
          'success': false,
          'statusCode': 404,
          'sessaoInvalida': true,
          'message': 'Sua sessão foi encerrada. Faça login novamente.',
        };
      }

      // 5xx ou outros status — Falha no processamento (mantém conta local)
      return {
        'success': false,
        'statusCode': response.statusCode,
        'sessaoInvalida': false,
        'message': extractedMessage.isNotEmpty && response.statusCode < 500
            ? extractedMessage
            : 'Não foi possível concluir a exclusão da conta no momento. Tente novamente.',
      };
    } catch (e) {
      loggerService.e('Erro de conexão ao excluir conta: $e');
      return {
        'success': false,
        'statusCode': 0,
        'sessaoInvalida': false,
        'message':
            'Não foi possível concluir a exclusão da conta. Verifique sua conexão e tente novamente.',
      };
    } finally {
      _exclusaoEmAndamento = false;
    }
  }

  static String _extrairMensagemErro(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return '';
    try {
      final data = jsonDecode(trimmed);
      if (data is Map) {
        final raw = data['message'] ?? data['error'];
        if (raw is List && raw.isNotEmpty) {
          return raw.map((e) => e.toString()).join('\n');
        }
        if (raw != null && raw.toString().trim().isNotEmpty) {
          return raw.toString().trim();
        }
      } else if (data is String && data.trim().isNotEmpty) {
        return data.trim();
      }
    } catch (_) {
      return trimmed;
    }
    return '';
  }

  static bool _isSessaoInvalidaEm401(String message) {
    if (!AuthStorage.isLoggedInSync()) return true;
    final lower = message.trim().toLowerCase();
    if (lower.isEmpty || lower == 'unauthorized') return true;
    if (lower.contains('senha') ||
        lower.contains('credencia') ||
        lower.contains('password')) {
      return false;
    }
    if (lower.contains('token') ||
        lower.contains('sessão') ||
        lower.contains('sessao') ||
        lower.contains('expirad') ||
        lower.contains('jwt') ||
        lower.contains('autenticad')) {
      return true;
    }
    return false;
  }
/// ════════════════════════════════════════════════════════════════════
/// Adicione estes 2 métodos na classe AuthService (Flutter).
/// Sem token — endpoints públicos, só precisam do email.
/// ════════════════════════════════════════════════════════════════════

  static Future<Map<String, dynamic>> verificarEmail({
    required String email,
    required String codigo,
  }) async {
    loggerService.d('Verificando código de email para: $email');

    try {
      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/auth/email/verificar'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'email': email, 'codigo': codigo}),
      );

      loggerService.d('Resposta de verificação - Status: ${response.statusCode}');

      if (response.statusCode == 200 || response.statusCode == 201) {
        return {'success': true};
      } else {
        String message = 'Código inválido.';
        try {
          final data = jsonDecode(response.body);
          if (data is Map) {
            message = data['message'] ?? data['error'] ?? message;
          }
        } catch (_) {
          if (response.body.isNotEmpty) message = response.body;
        }
        return {'success': false, 'message': message};
      }
    } catch (e) {
      loggerService.e('Erro de conexão ao verificar email: $e');
      return {'success': false, 'message': 'Erro de conexão. Tente novamente.'};
    }
  }

  static Future<Map<String, dynamic>> reenviarCodigoEmail({
    required String email,
  }) async {
    loggerService.d('Reenviando código para: $email');

    try {
      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/auth/email/reenviar'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'email': email}),
      );

      loggerService.d('Resposta de reenvio - Status: ${response.statusCode}');

      if (response.statusCode == 200 || response.statusCode == 201) {
        return {'success': true};
      } else {
        String message = 'Erro ao reenviar código.';
        try {
          final data = jsonDecode(response.body);
          if (data is Map) {
            message = data['message'] ?? data['error'] ?? message;
          }
        } catch (_) {
          if (response.body.isNotEmpty) message = response.body;
        }
        return {'success': false, 'message': message};
      }
    } catch (e) {
      loggerService.e('Erro de conexão ao reenviar código: $e');
      return {'success': false, 'message': 'Erro de conexão. Tente novamente.'};
    }
  }

  // ════════════════════════════════════════════════════════════════════
  // Esqueci minha senha — endpoints públicos (sem token)
  // ════════════════════════════════════════════════════════════════════

  static Future<Map<String, dynamic>> enviarCodigoReset({
    required String email,
  }) {
    loggerService.d('Enviando código de redefinição de senha para: $email');
    return _postPublico(
      path: '/auth/senha/codigo',
      body: {'email': email},
      mensagemPadrao: 'Erro ao enviar código.',
    );
  }

  static Future<Map<String, dynamic>> verificarCodigoReset({
    required String email,
    required String codigo,
  }) {
    loggerService.d('Verificando código de redefinição para: $email');
    return _postPublico(
      path: '/auth/senha/verificar',
      body: {'email': email, 'codigo': codigo},
      mensagemPadrao: 'Código inválido.',
    );
  }

  static Future<Map<String, dynamic>> redefinirSenha({
    required String email,
    required String novaSenha,
    required String confirmarSenha,
  }) {
    loggerService.d('Redefinindo senha para: $email');
    return _postPublico(
      path: '/auth/senha/redefinir',
      body: {
        'email': email,
        'novaSenha': novaSenha,
        'confirmarSenha': confirmarSenha,
      },
      mensagemPadrao: 'Erro ao redefinir senha.',
    );
  }

  /// POST JSON sem autenticação, retornando `{success, message}`.
  static Future<Map<String, dynamic>> _postPublico({
    required String path,
    required Map<String, dynamic> body,
    required String mensagemPadrao,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}$path'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );

      loggerService.d('Resposta POST $path - Status: ${response.statusCode}');

      if (response.statusCode == 200 || response.statusCode == 201) {
        return {'success': true, 'message': null};
      }

      String message = mensagemPadrao;
      try {
        final data = jsonDecode(response.body);
        if (data is Map) {
          final raw = data['message'] ?? data['error'];
          // NestJS ValidationPipe devolve `message` como lista
          if (raw is List && raw.isNotEmpty) {
            message = raw.join('\n');
          } else if (raw != null && raw.toString().trim().isNotEmpty) {
            message = raw.toString();
          }
        } else if (data is String && data.trim().isNotEmpty) {
          message = data;
        }
      } catch (_) {
        if (response.body.isNotEmpty) message = response.body;
      }
      return {'success': false, 'message': message};
    } catch (e) {
      loggerService.e('Erro de conexão em POST $path: $e');
      return {'success': false, 'message': 'Erro de conexão. Tente novamente.'};
    }
  }
}