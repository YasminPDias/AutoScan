import 'package:flutter/material.dart';
import 'package:socket_io_client/socket_io_client.dart' as IO;
import 'api_config.dart';
import 'auth_storage.dart';
import 'chat_read_tracker.dart';
import 'logger_service.dart';
import 'push_service.dart' show navigatorKey;

/// Conexão Socket.io única, compartilhada pelo app inteiro.
///
/// Conecta uma vez (no login, ou no boot se já havia sessão) e persiste
/// durante toda a sessão do app — diferente do antigo ChatRealtimeService,
/// que abria uma conexão nova por conversa. Isso é necessário porque os
/// eventos de fila (novoChamado, chamadoDisponivel) precisam chegar mesmo
/// com nenhum chat aberto na tela.
///
/// O ChatRealtimeService reaproveita essa mesma conexão pra entrar/sair de
/// salas de conversa específicas, em vez de abrir a própria.
class SocketService {
  static final SocketService _instance = SocketService._internal();
  factory SocketService() => _instance;
  SocketService._internal();

  IO.Socket? _socket;
  IO.Socket? get socket => _socket;
  bool get isConnected => _socket?.connected ?? false;

  // callbacks pros eventos de fila — a tela que for exibir isso registra aqui
  void Function(Map<String, dynamic>)? onNovoChamado;
  void Function(Map<String, dynamic>)? onChamadoDisponivel;
  void Function(Map<String, dynamic>)? onConversaReivindicada;

  // callback pra listas/históricos de chat atualizarem sem precisar estar
  // com aquela conversa especificamente aberta (entrarChat)
  void Function(Map<String, dynamic>)? onConversaAtualizada;

  /// Último token conhecido — usado no handshake das reconexões automáticas.
  String? _token;
  String? get token => _token;

  /// Token efetivamente usado no último handshake de conexão do socket.
  /// Permite saber se o socket já conectado realmente autenticou com o token novo,
  /// mesmo que [atualizarToken] tenha sido chamado antes de [reconectarComNovoToken].
  String? _tokenHandshakeAtivo;

  /// Salas de conversa (`conversaId`) ativas no momento.
  ///
  /// Como o Socket.IO não preserva salas entre reconexões, o [SocketService]
  /// reemite `entrarChat` para todas as salas ativas sempre que o evento
  /// `connect` dispara (inclusive após [reconectarComNovoToken]).
  final Set<String> _salasAtivas = {};

  /// Atualiza o token usado pelo próximo handshake do Socket.IO.
  void atualizarToken(String novoToken) {
    if (novoToken.isEmpty) return;
    _token = novoToken;
    final s = _socket;
    if (s != null) {
      s.io.options?['auth'] = {'token': novoToken};
      s.auth = {'token': novoToken};
    }
  }

  /// Atualiza o token, desconecta o socket atual e reconecta imediatamente.
  ///
  /// Necessário quando há mudança de função/privilégio no JWT: o backend valida
  /// o token apenas no handshake e não atualiza `socket.data.role` de conexões
  /// já abertas. Ao reconectar, o handler de `connect` reentra automaticamente
  /// em todas as [_salasAtivas].
  void reconectarComNovoToken(String novoToken) {
    if (novoToken.isEmpty) return;
    final tokenMudouNoHandshake = _tokenHandshakeAtivo != novoToken;
    atualizarToken(novoToken);

    final s = _socket;
    if (s == null) {
      conectar(novoToken);
      return;
    }

    // Não desconecta se o handshake ativo já foi feito com este mesmo token e está conectado.
    if (!tokenMudouNoHandshake && s.connected) {
      return;
    }

    loggerService.i('Reconectando WebSocket para aplicar novo token/função');
    _tokenHandshakeAtivo = novoToken;
    s.disconnect();
    s.connect();
  }

  /// Registra a sala como ativa e emite `entrarChat` se já estiver conectado.
  void entrarSala(String conversaId) {
    if (conversaId.isEmpty) return;
    _salasAtivas.add(conversaId);
    if (_socket?.connected == true) {
      _socket!.emit('entrarChat', {'conversaId': conversaId});
    }
  }

  /// Remove a sala da lista ativa e emite `sairChat`.
  void sairSala(String conversaId) {
    if (conversaId.isEmpty) return;
    _salasAtivas.remove(conversaId);
    _socket?.emit('sairChat', {'conversaId': conversaId});
  }

  void conectar(String token) {
    // O token salvo no AuthStorage é a fonte da verdade. Telas que guardaram
    // o token em cache (ex.: ChatScreen → ChatRealtimeService.start) não podem
    // rebaixar o handshake para um token já substituído por /auth/refresh.
    final salvo = AuthStorage.getTokenSync();
    if (salvo != null && salvo.isNotEmpty) token = salvo;

    _token = token;
    if (_socket != null) {
      atualizarToken(token);
      if (!_socket!.connected) {
        _tokenHandshakeAtivo = token;
        _socket!.connect();
      }
      return;
    }

    _tokenHandshakeAtivo = token;
    _socket = IO.io(
      ApiConfig.wsUrl,
      IO.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .setPath('/chatws')
          .setAuth({'token': token})
          .enableForceNew()
          .build(),
    );

    _socket!.on('connect', (_) {
      loggerService.i('Socket conectado');
      _tokenHandshakeAtivo = _token;
      for (final conversaId in _salasAtivas) {
        _socket?.emit('entrarChat', {'conversaId': conversaId});
      }
    });
    _socket!.on('disconnect', (_) => loggerService.w('Socket desconectado'));
    _socket!.on('connect_error', (e) {
      String mensagem = '';
      if (e is Map) {
        mensagem = e['message']?.toString() ?? e.toString();
      } else {
        mensagem = e?.toString() ?? '';
      }

      loggerService.w('Erro de conexão do socket: $mensagem');

      // se o erro for de sessão encerrada (token inválido ou expirado no Redis),
      // redireciona pro login — mesmo caminho que o ApiClient usa no 401
      if (mensagem.contains('Sessão encerrada') ||
          mensagem.contains('Token inválido') ||
          mensagem.contains('Token não fornecido')) {
        _redirecionarParaLogin(mensagem);
      }
    });

    // backend emite isso antes de desconectar forçadamente quando um novo
    // login acontece em outro dispositivo — faz logout automático aqui
    _socket!.on('sessaoEncerrada', (data) {
      loggerService.w('Sessão encerrada remotamente: $data');
      _fazerLogoutAutomatico();
    });

    _socket!.on('novoChamado', (data) {
      loggerService.i('novoChamado recebido');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        final conversaId = map['conversaId']?.toString();
        final tipo = map['tipo']?.toString();
        if (conversaId != null && conversaId.isNotEmpty) {
          if (tipo != null) ChatReadTracker.registrarTipo(conversaId, tipo);
          ChatReadTracker.incrementar(conversaId);
        }
        onNovoChamado?.call(map);
      }
    });
    _socket!.on('chamadoDisponivel', (data) {
      loggerService.i('chamadoDisponivel recebido');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        final conversaId = map['conversaId']?.toString();
        final tipo = map['tipo']?.toString();
        if (conversaId != null && conversaId.isNotEmpty) {
          if (tipo != null) ChatReadTracker.registrarTipo(conversaId, tipo);
          ChatReadTracker.incrementar(conversaId);
        }
        onChamadoDisponivel?.call(map);
      }
    });
    _socket!.on('conversaReivindicada', (data) {
      loggerService.i('conversaReivindicada recebido');
      if (data is Map) onConversaReivindicada?.call(Map<String, dynamic>.from(data));
    });
    _socket!.on('conversaAtualizada', (data) {
      if (data is Map) onConversaAtualizada?.call(Map<String, dynamic>.from(data));
    });
  }

  void desconectar() {
    _salasAtivas.clear();
    _socket?.disconnect();
    _socket?.dispose();
    _socket = null;
    _token = null;
    _tokenHandshakeAtivo = null;
  }

  Future<void> _redirecionarParaLogin([String? motivo]) async {
    desconectar();
    await AuthStorage.clear();
    final context = navigatorKey.currentContext;
    if (context != null && context.mounted) {
      Navigator.of(context).pushNamedAndRemoveUntil(
        '/login',
        (route) => false,
        arguments: {
          'mensagemErro': motivo?.isNotEmpty == true
              ? motivo
              : 'Sua sessão foi encerrada. Faça login novamente.',
        },
      );
    }
  }

  // mantido por compatibilidade — agora delega pro _redirecionarParaLogin
  Future<void> _fazerLogoutAutomatico() => _redirecionarParaLogin();
}

final socketService = SocketService();