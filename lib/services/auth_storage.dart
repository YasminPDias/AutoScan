import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_client.dart';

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
        if (val != null) _mem[key] = val;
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
    if (profilePhoto != null) _set('user_profile_photo', profilePhoto);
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
  static Future<String?> getUserId() async {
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

  static Future<String?> getEmpresaId() async {
    final payload = _getJwtPayload();
    if (payload != null && payload['empresaId'] != null && payload['empresaId'].toString().trim().isNotEmpty) {
      return payload['empresaId'].toString().trim();
    }
    return _get('user_empresa_id') as String?;
  }

  /// Retorna o role decodificando diretamente do JWT token assinado (impede alteração manual no LocalStorage)
  static Future<String?> getUserRole() async {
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
    final storedRole = _get('user_role') as String?;
    return storedRole?.trim();
  }

  static Future<String?> getUserPhone() async => _get('user_phone') as String?;
  static Future<String?> getUserMemberSince() async => _get('user_member_since') as String?;
  static Future<String?> getEmpresaStatus() async => _get('user_empresa_status') as String?;
  static Future<String?> getPlano() async => _get('user_plano') as String?;

  /// Retorna se é admin da empresa verificando o JWT token assinado
  static Future<bool> isEmpresaAdmin() async {
    final payload = _getJwtPayload();
    if (payload != null && payload['isEmpresaAdmin'] != null) {
      return payload['isEmpresaAdmin'] == true;
    }
    final role = await getUserRole();
    if (role != null) {
      final rUpper = role.trim().toUpperCase();
      if ( rUpper == 'EMPRESA_ADMIN' || rUpper == 'ADMIN_EMPRESA') {
        return true;
      }
    }
    return _get('user_is_empresa_admin') == true;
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

  static Future<bool>? _refreshFuture;

  /// Relê o usuário do servidor e troca o token.
  ///
  /// Executa sem disparar chamadas paralelas com o token antigo (single-flight).
  /// A função mora no JWT: sem o refresh, getUserRole()/isEmpresaAdmin()
  /// continuam dizendo CLIENTE depois da promoção ou vice-versa.
  static Future<bool> atualizarUsuarioDoServidor() async {
    if (_refreshFuture != null) {
      return _refreshFuture!;
    }
    _refreshFuture = _executarAtualizacaoUsuario();
    try {
      return await _refreshFuture!;
    } finally {
      _refreshFuture = null;
    }
  }

  static Future<bool> _executarAtualizacaoUsuario() async {
    final token = await getToken();
    if (token == null) return false;

    try {
      final refresh = await ApiClient.post('/auth/refresh', token: token);
      if (refresh.statusCode != 200) return false;
      final novoToken = _lerToken(refresh.body);
      if (novoToken.isEmpty) return false;
      await saveToken(novoToken);

      final me = await ApiClient.get('/auth/me', token: novoToken);
      if (me.statusCode != 200) return false;
      final data = jsonDecode(me.body) as Map<String, dynamic>;

      final funcao = data['funcao']?.toString();
      final empresaId = data['empresaId']?.toString();
      final empresaStatus = data['empresaStatus']?.toString() ??
          (data['empresa'] is Map ? data['empresa']['status']?.toString() : null);
      final plano = data['plano'] is Map
          ? (data['plano']['planoChave'] ?? data['plano']['nome'])?.toString()
          : data['plano']?.toString();

      await saveUser(
        role: funcao,
        isEmpresaAdmin: funcao == 'ADMIN_EMPRESA',
        empresaStatus: empresaStatus,
        plano: plano,
      );
      if (empresaId != null && empresaId.isNotEmpty) {
        await saveUser(empresaId: empresaId);
      } else {
        _remove('user_empresa_id'); // saveUser não apaga com null
      }
      usuarioAtualizadoNotifier.value++;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// O backend devolve o token como texto puro (igual ao login).
  static String _lerToken(String body) {
    try {
      final d = jsonDecode(body);
      if (d is String) return d;
      if (d is Map && d['token'] != null) return d['token'].toString();
    } catch (_) {}
    return body.trim();
  }
}

