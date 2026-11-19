import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/profile_photo_helper.dart';
import 'api_client.dart';
import 'logger_service.dart';
import 'socket_service.dart';

class AuthStorage {
  static final Map<String, dynamic> _mem = {};
  static SharedPreferences? _prefs;

  /// Notificador global disparado quando os dados do usuário/role mudam (refresh, login, logout).
  static final ValueNotifier<int> usuarioAtualizadoNotifier = ValueNotifier(0);

  static const _keys = [
    'auth_token',
    'user_id',
    'user_name',
    'user_email',
    'user_profile_photo',
    'user_role',
    'user_phone',
    'user_member_since',
    'user_is_empresa_admin',
    'user_empresa_id',
    'user_empresa_status',
    'user_plano',
  ];

  /// Chama uma vez em main() antes de runApp.
  static Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    for (final key in _keys) {
      if (key == 'user_is_empresa_admin') {
        final val = _prefs!.getBool(key);
        if (val != null) _mem[key] = val;
      } else {
        final val = _prefs!.getString(key);
        if (val != null) {
          if (key == 'user_profile_photo' && !ProfilePhotoHelper.isRenderable(val)) {
            await _prefs!.remove(key);
          } else {
            _mem[key] = val;
          }
        }
      }
    }
  }

  static void _set(String key, String value) {
    _mem[key] = value;
    _prefs?.setString(key, value);
  }

  static void _setBool(String key, bool value) {
    _mem[key] = value;
    _prefs?.setBool(key, value);
  }

  static dynamic _get(String key) {
    return _mem[key] ?? _prefs?.get(key);
  }

  static void _remove(String key) {
    _mem.remove(key);
    _prefs?.remove(key);
  }

  static Future<void> saveToken(String token) async {
    _set('auth_token', token);
  }

  static Future<String?> getToken() async {
    return _get('auth_token') as String?;
  }

  /// Versão síncrona de [getToken] — token atual (fonte da verdade).
  static String? getTokenSync() => _get('auth_token') as String?;

  static Future<void> saveUser({
    String? id,
    String? name,
    String? email,
    String? profilePhoto,
    String? role,
    String? phone,
    String? memberSince,
    bool? isEmpresaAdmin,
    String? empresaId,
    String? empresaStatus,
    String? plano,
  }) async {
    if (id != null) _set('user_id', id);
    if (name != null) _set('user_name', name);
    if (email != null) _set('user_email', email);
    if (profilePhoto != null && ProfilePhotoHelper.isRenderable(profilePhoto)) {
      _set('user_profile_photo', profilePhoto.trim());
    }
    if (role != null) _set('user_role', role);
    if (phone != null) _set('user_phone', phone);
    if (memberSince != null) _set('user_member_since', memberSince);
    if (isEmpresaAdmin != null) _setBool('user_is_empresa_admin', isEmpresaAdmin);
    if (empresaId != null) _set('user_empresa_id', empresaId);
    if (empresaStatus != null) _set('user_empresa_status', empresaStatus);
    if (plano != null) _set('user_plano', plano);
  }

  static Map<String, dynamic>? _getJwtPayload() {
    final token = _get('auth_token') as String?;
    if (token == null || token.isEmpty) return null;
    try {
      final parts = token.split('.');
      if (parts.length != 3) return null;
      return jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      ) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> getUserName() async => _get('user_name') as String?;
  static Future<String?> getUserEmail() async => _get('user_email') as String?;
  static Future<String?> getUserId() async => getUserIdSync();

  static String? getUserIdSync() {
    final payload = _getJwtPayload();
    if (payload != null && payload['sub'] != null) {
      return payload['sub'].toString();
    }
    if (payload != null && payload['id'] != null) {
      return payload['id'].toString();
    }
    return _get('user_id') as String?;
  }

  static Future<String?> getUserProfilePhoto() async => _get('user_profile_photo') as String?;

  /// Remove explicitamente a foto de perfil em cache (ex.: troca de conta sem foto).
  static Future<void> clearUserProfilePhoto() async {
    _remove('user_profile_photo');
  }

  /// Dispara atualização dos ouvintes que exibem dados do usuário (sidebar, drawer, etc.).
  static void notificarAtualizacao() {
    usuarioAtualizadoNotifier.value++;
  }

  /// `empresaId` é obtido do `/auth/me` (o JWT atual não contém `empresaId`).
  static Future<String?> getEmpresaId() async {
    return _get('user_empresa_id') as String?;
  }

  /// Extrai a função (`funcao`) gravada diretamente no payload do JWT assinado.
  static String? _getRoleDoJwt() {
    final payload = _getJwtPayload();
    if (payload != null) {
      if (payload['funcao'] != null && payload['funcao'].toString().trim().isNotEmpty) {
        return payload['funcao'].toString().trim();
      }
      if (payload['role'] != null && payload['role'].toString().trim().isNotEmpty) {
        return payload['role'].toString().trim();
      }
      if (payload['papel'] != null && payload['papel'].toString().trim().isNotEmpty) {
        return payload['papel'].toString().trim();
      }
      if (payload['perfil'] != null && payload['perfil'].toString().trim().isNotEmpty) {
        return payload['perfil'].toString().trim();
      }
    }
    return null;
  }

  /// Retorna o role decodificando diretamente do JWT token assinado (impede alteração manual no LocalStorage)
  static Future<String?> getUserRole() async {
    final jwtRole = _getRoleDoJwt();
    if (jwtRole != null) return jwtRole;
    final storedRole = _get('user_role') as String?;
    return storedRole?.trim();
  }

  static Future<String?> getUserPhone() async => _get('user_phone') as String?;
  static Future<String?> getUserMemberSince() async => _get('user_member_since') as String?;
  static Future<String?> getEmpresaStatus() async => _get('user_empresa_status') as String?;
  static Future<String?> getPlano() async => _get('user_plano') as String?;

  /// Retorna se é admin de empresa ativa: exige `funcao = ADMIN_EMPRESA`,
  /// `empresaId != null` e `empresaStatus = ATIVA` (não libera o menu empresarial
  /// apenas porque uma assinatura ficou ativa).
  ///
  /// Durante o boot (enquanto [_syncFuture] está em andamento e `empresaStatus`
  /// ainda é `null` no cache legado), preserva o estado local de `empresaId`
  /// para evitar oscilação visual do menu até o `/auth/me` concluir.
  static Future<bool> isEmpresaAdmin() async {
    final role = (await getUserRole())?.trim().toUpperCase();
    final isRoleAdmin = role == 'ADMIN_EMPRESA' || role == 'EMPRESA_ADMIN';
    if (!isRoleAdmin) return false;

    final empId = (await getEmpresaId())?.trim();
    if (empId == null || empId.isEmpty) return false;

    final empStatus = (await getEmpresaStatus())?.trim().toUpperCase();
    if (empStatus == null && _syncFuture != null) {
      return _get('user_is_empresa_admin') == true;
    }
    return empStatus == 'ATIVA';
  }

  /// Retorna `true` para admin ou funcionário com empresa vinculada e ativa:
  /// - `funcao` em `ADMIN_EMPRESA` / `EMPRESA_ADMIN` / `FUNCIONARIO_EMPRESA`
  /// - `empresaId != null`
  /// - `empresaStatus = ATIVA`
  ///
  /// Durante o boot (enquanto [_syncFuture] está em andamento e `empresaStatus`
  /// ainda é `null` no cache legado), diferencia "dados ainda carregando" de
  /// "usuário não pertence a uma empresa ativa" para evitar que o menu pisque.
  static Future<bool> temContextoEmpresarialAtivo() async {
    final role = (await getUserRole())?.trim().toUpperCase();
    final isRoleEmpresarial = role == 'ADMIN_EMPRESA' ||
        role == 'EMPRESA_ADMIN' ||
        role == 'FUNCIONARIO_EMPRESA';
    if (!isRoleEmpresarial) return false;

    final empId = (await getEmpresaId())?.trim();
    if (empId == null || empId.isEmpty) return false;

    final empStatus = (await getEmpresaStatus())?.trim().toUpperCase();
    if (empStatus == null && _syncFuture != null) {
      return true;
    }
    return empStatus == 'ATIVA';
  }

  /// Limpa o contexto empresarial após efetivação do downgrade ou 403 em rota empresarial.
  static Future<void> limparContextoEmpresarial() async {
    _remove('user_empresa_id');
    _setBool('user_is_empresa_admin', false);
    _remove('user_empresa_status');
    usuarioAtualizadoNotifier.value++;
  }

  static Future<void> clear() async {
    for (final key in _keys) {
      _remove(key);
    }
    usuarioAtualizadoNotifier.value++;
  }

  /// Retorna true se há token salvo em memória E ele ainda não expirou (validação síncrona).
  static bool isLoggedInSync() {
    final token = _get('auth_token') as String?;
    if (token == null || token.isEmpty) return false;

    try {
      final parts = token.split('.');
      if (parts.length != 3) return false;

      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      ) as Map<String, dynamic>;

      final exp = payload['exp'];
      final expirySeconds = exp is num ? exp.toInt() : int.tryParse('$exp');
      if (expirySeconds == null) {
        clear();
        return false;
      }

      final expiry = DateTime.fromMillisecondsSinceEpoch(
        expirySeconds * 1000,
        isUtc: true,
      );
      if (!DateTime.now().toUtc().isBefore(expiry)) {
        clear();
        return false;
      }
    } catch (_) {
      // Token mal formado → trata como inválido
      clear();
      return false;
    }

    return true;
  }

  /// Retorna true se há token salvo E ele ainda não expirou.
  static Future<bool> isLoggedIn() async {
    return isLoggedInSync();
  }

  static Future<bool>? _syncFuture;

  /// Sincroniza os dados do usuário via `GET /auth/me` e só faz refresh se a
  /// função (`funcao`) no banco divergir da função gravada no JWT.
  ///
  /// Fluxo:
  /// 1. `GET /auth/me` e atualização dos dados locais.
  /// 2. Comparação de `funcao` do `/auth/me` com a função do JWT (sem comparar
  ///    `empresaId`, pois o campo não existe no JWT).
  /// 3. Se a função mudou:
  ///    - `POST /auth/refresh` (centralizado e deduplicado no [ApiClient])
  ///    - Salva o token novo antes de chamadas subsequentes
  ///    - Reconecta o WebSocket com o token novo e reentra nas salas
  ///    - `GET /auth/me` novamente com o token novo e atualiza dados locais
  static Future<bool> atualizarUsuarioDoServidor() async {
    if (_syncFuture != null) {
      return _syncFuture!;
    }
    _syncFuture = _sincronizarUsuario();
    try {
      return await _syncFuture!;
    } finally {
      _syncFuture = null;
    }
  }

  /// Mantido por compatibilidade: delega para [atualizarUsuarioDoServidor], que
  /// verifica `/auth/me` primeiro e só executa refresh quando a função mudou.
  static Future<bool> renovarTokenEAtualizarUsuario() =>
      atualizarUsuarioDoServidor();

  static String _normalizarRole(String role) {
    final r = role.trim().toUpperCase();
    if (r == 'EMPRESA_ADMIN') return 'ADMIN_EMPRESA';
    return r;
  }

  static Future<bool> _sincronizarUsuario() async {
    // Se já houver um refresh em andamento no ApiClient, aguarda sua conclusão
    // antes de ler o token para o GET /auth/me.
    await ApiClient.aguardarRefreshEmAndamento();

    final token = await getToken();
    if (token == null || token.isEmpty) return false;

    final funcaoJwtAntes = _getRoleDoJwt();

    try {
      final me = await ApiClient.get('/auth/me', token: token);
      if (me.statusCode != 200) {
        loggerService.w(
          'Falha ao sincronizar /auth/me — status ${me.statusCode}',
        );
        return false;
      }
      final data = jsonDecode(me.body) as Map<String, dynamic>;

      await _salvarDadosDoMe(data);

      final funcaoMe = data['funcao']?.toString().trim();
      final funcaoJwtAtual = _getRoleDoJwt();

      final funcaoMudouEmRelacaoAoJwt = funcaoMe != null &&
          funcaoMe.isNotEmpty &&
          funcaoJwtAtual != null &&
          funcaoJwtAtual.isNotEmpty &&
          _normalizarRole(funcaoMe) != _normalizarRole(funcaoJwtAtual);

      if (funcaoMudouEmRelacaoAoJwt) {
        final resultado = await ApiClient.renovarToken(reconectarSocket: true);
        final novoToken = resultado.token;
        if (novoToken == null || novoToken.isEmpty) {
          usuarioAtualizadoNotifier.value++;
          return false;
        }

        final meNovo = await ApiClient.get('/auth/me', token: novoToken);
        if (meNovo.statusCode == 200) {
          final dataNovo = jsonDecode(meNovo.body) as Map<String, dynamic>;
          await _salvarDadosDoMe(dataNovo);
        } else {
          loggerService.w(
            'Falha ao buscar /auth/me após refresh — status ${meNovo.statusCode}',
          );
          usuarioAtualizadoNotifier.value++;
          return false;
        }
      } else if (funcaoJwtAntes != null &&
          funcaoJwtAtual != null &&
          funcaoJwtAntes.toUpperCase() != funcaoJwtAtual.toUpperCase()) {
        // Caso o próprio GET /auth/me tenha sofrido 401 e o interceptor já tenha
        // renovado o token com uma função nova, garante a reconexão do socket.
        final tokenAtual = getTokenSync();
        if (tokenAtual != null && tokenAtual.isNotEmpty) {
          socketService.reconectarComNovoToken(tokenAtual);
        }
      }

      usuarioAtualizadoNotifier.value++;
      return true;
    } catch (e, stackTrace) {
      loggerService.e(
        'Falha ao sincronizar usuário',
        error: e,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  static Future<void> _salvarDadosDoMe(Map<String, dynamic> data) async {
    final funcao = data['funcao']?.toString().trim();
    final empresaMap = data['empresa'] is Map ? data['empresa'] as Map : null;
    final empresaId = (data['empresaId'] ??
            empresaMap?['id'] ??
            empresaMap?['_id'])
        ?.toString()
        .trim();
    final empresaStatus =
        (data['empresaStatus'] ?? empresaMap?['status'])?.toString().trim();
    final plano = (data['plano'] is Map
            ? (data['plano']['planoChave'] ?? data['plano']['nome'])
            : data['plano'])
        ?.toString()
        .trim();

    final id = (data['id'] ?? data['usuarioId'] ?? data['userId'] ?? data['sub'])
        ?.toString()
        .trim();
    final nome = (data['nome'] ?? data['name'] ?? '').toString().trim();
    final sobrenome =
        (data['sobrenome'] ?? data['lastName'] ?? '').toString().trim();
    final nomeCompleto =
        [nome, sobrenome].where((s) => s.isNotEmpty).join(' ').trim();
    final email = (data['email'] ?? '').toString().trim();
    final telefone = (data['telefone'] ?? data['phone'] ?? data['celular'] ?? '')
        .toString()
        .trim();
    final memberSince = (data['memberSince'] ??
            data['createdAt'] ??
            data['dataCriacao'] ??
            data['created_at'] ??
            data['membroDesde'] ??
            '')
        .toString()
        .trim();

    final rUpper = funcao?.toUpperCase();
    final isAdmin = rUpper == 'ADMIN_EMPRESA' || rUpper == 'EMPRESA_ADMIN';

    // Não sobrescreve `user_profile_photo` via `/auth/me`: esse endpoint pode retornar
    // apenas a referência interna de blob (`usuarios/perfil/...`) sem URL assinada.
    await saveUser(
      id: (id != null && id.isNotEmpty) ? id : null,
      name: nomeCompleto.isNotEmpty ? nomeCompleto : null,
      email: email.isNotEmpty ? email : null,
      phone: telefone.isNotEmpty ? telefone : null,
      memberSince: memberSince.isNotEmpty ? memberSince : null,
      role: (funcao != null && funcao.isNotEmpty) ? funcao : null,
      isEmpresaAdmin: isAdmin,
      plano: (plano != null && plano.isNotEmpty) ? plano : null,
    );

    if (empresaId != null && empresaId.isNotEmpty) {
      await saveUser(empresaId: empresaId);
    } else {
      _remove('user_empresa_id'); // saveUser não apaga com null
    }

    if (empresaStatus != null && empresaStatus.isNotEmpty) {
      await saveUser(empresaStatus: empresaStatus);
    } else {
      _remove('user_empresa_status'); // limpa explicitamente quando nulo ou ausente
    }
  }

  /// Exposto apenas para testes unitários validarem o parsing do `/auth/me`.
  @visibleForTesting
  static Future<void> salvarDadosDoMeParaTeste(Map<String, dynamic> data) =>
      _salvarDadosDoMe(data);
}

