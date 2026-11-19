import 'package:flutter/foundation.dart';
import 'chat_service.dart';
import 'auth_storage.dart';
import '../models/conversa_model.dart';

/// Rastreador de mensagens não lidas por conversa.
///
/// Cache em memória da contagem real que vem do backend
/// (GET /conversas/nao-lidas), atualizada:
///   - ao realizar login ou iniciar o app (ChatReadTracker.carregarDaApi)
///   - ao abrir a lista (ChatHistoryScreen._carregarConversas)
///   - em tempo real via evento conversaAtualizada/novoChamado (socket)
///   - ao abrir uma conversa (zera localmente)
///
/// O [notifier] permite que widgets (ex: AppSidebar) se reconstruam
/// automaticamente via ValueListenableBuilder quando o tracker muda,
/// sem precisar de setState ou callbacks manuais.
class ChatReadTracker {
  // conversaId -> quantidade de mensagens não lidas
  static final Map<String, int> _naoLidas = {};

  static final Map<String, String> _conversaTipos = {};

  // Conversas que foram lidas pelo usuário na sessão atual para evitar
  // que estados desatualizados do backend as marquem como não lidas de novo
  static final Set<String> _lidasNaSessao = {};

  static bool foiLidaNaSessao(String conversaId) => _lidasNaSessao.contains(conversaId);

  // ID da conversa que o usuário está visualizando no momento.
  // Impede que eventos em tempo real marquem a conversa ativa como não lida.
  static String? _conversaAbertaId;
  static String? get conversaAbertaId => _conversaAbertaId;

  static int _meusAtendimentosCount = 0;
  static bool get temMeusAtendimentos => _meusAtendimentosCount > 0;

  static void setMeusAtendimentosCount(int count) {
    _meusAtendimentosCount = count;
    _notificar();
  }

  static void garantirMeusAtendimentosAtivo() {
    if (_meusAtendimentosCount <= 0) {
      _meusAtendimentosCount = 1;
      _notificar();
    }
  }

  static void limpar() {
    _naoLidas.clear();
    _conversaTipos.clear();
    _lidasNaSessao.clear();
    _conversaAbertaId = null;
    _meusAtendimentosCount = 0;
    _notificar();
  }

  /// Define qual conversa está aberta na tela do usuário.
  static void setConversaAberta(String? conversaId) {
    _conversaAbertaId = conversaId;
    if (conversaId != null) {
      markRead(conversaId);
    }
  }

  /// Limpa a conversa aberta apenas se ainda corresponder à tela que está
  /// sendo descartada (evita apagar a nova conversa durante `pushReplacement`).
  static void limparConversaAbertaSeIgual(String? conversaId) {
    if (conversaId != null && _conversaAbertaId == conversaId) {
      _conversaAbertaId = null;
    }
  }

  static void registrarTipo(String conversaId, String tipo) {
    _conversaTipos[conversaId] = tipo.trim().toUpperCase();
    _notificar();
  }

  static void registrarTipos(Iterable<dynamic> conversas) {
    for (final c in conversas) {
      final id = c is Map
          ? (c['conversaId'] ?? c['id'] ?? c['_id'] ?? c['conversa']?['id'])?.toString()
          : c.id?.toString();
      var tipo = c is Map
          ? (c['tipo'] ?? c['conversa']?['tipo'])?.toString()
          : c.tipo?.toString();

      if (c is Map && (tipo == null || tipo.isEmpty)) {
        if (c.containsKey('solicitacaoEsquema') || c.containsKey('marca') || c.containsKey('injecao')) {
          tipo = 'ESQUEMA_ELETRICO';
        }
      }

      if (id != null && id.isNotEmpty) {
        final finalTipo = (tipo != null && tipo.isNotEmpty) ? tipo.trim().toUpperCase() : 'DIAGNOSTICO';
        _conversaTipos[id] = finalTipo;
      }
    }
    _notificar();
  }

  /// Escuta esse notifier pra reconstruir automaticamente quando o badge muda.
  static final ValueNotifier<int> notifier = ValueNotifier<int>(0);

  static void _notificar() {
    notifier.value++;
  }

  static bool temConversaRegistrada(String conversaId) =>
      _conversaTipos.containsKey(conversaId);

  /// Regra única de verdade (compartilhada entre o badge da Sidebar/Drawer e a
  /// lista de `ChatHistoryScreen`) para decidir se uma conversa possui
  /// mensagem não lida.
  static bool temMensagemNaoLida(ConversaModel conv, String? myUserId) {
    final s = conv.status?.trim().toUpperCase() ?? '';
    if (s == 'ENCERRADA' || s == 'CONCLUIDA' || s == 'FECHADA') return false;
    if (foiLidaNaSessao(conv.id)) return false;
    if (_conversaAbertaId == conv.id) return false;

    final ultima = conv.ultimaMensagem;
    if (ultima == null) return false;
    if (ultima.readAt != null) return false;
    if (myUserId != null &&
        myUserId.isNotEmpty &&
        ultima.remetenteId == myUserId) {
      return false;
    }
    return true;
  }

  /// Busca as conversas ativas do usuário (`GET /conversas/atendente/me`) e
  /// calcula os badges usando exatamente a mesma regra da `ChatHistoryScreen`,
  /// evitando notificações fantasmas de conversas encerradas ou sem mensagem.
  static Future<void> carregarDaApi(String token) async {
    try {
      final myUserId = await AuthStorage.getUserId();
      final todas = <ConversaModel>[];
      int pagina = 1;
      int totalPaginas = 1;

      do {
        final convsRes = await ChatService.buscarMinhasConversas(
          token: token,
          pagina: pagina,
          porPagina: 50,
        );
        if (convsRes['success'] != true || convsRes['data'] is! List) break;
        final dados = (convsRes['data'] as List).whereType<ConversaModel>().toList();
        todas.addAll(dados);
        totalPaginas = (convsRes['totalPaginas'] as int?) ?? 1;
        if (dados.isEmpty) break;
        pagina++;
      } while (pagina <= totalPaginas && pagina <= 10);

      registrarTipos(todas);

      final ativas = todas.where((c) {
        final s = c.status?.trim().toUpperCase() ?? '';
        return s != 'ENCERRADA' && s != 'FECHADA' && s != 'CONCLUIDA';
      }).toList();

      _meusAtendimentosCount = ativas.length;

      final novosNaoLidos = <String, int>{};
      for (final conv in ativas) {
        if (temMensagemNaoLida(conv, myUserId)) {
          novosNaoLidos[conv.id] = 1;
        }
      }

      _lidasNaSessao.removeWhere((id) => !ativas.any((c) => c.id == id));
      _naoLidas
        ..clear()
        ..addAll(novosNaoLidos);
      _notificar();
    } catch (_) {}
  }

  /// Substitui o mapa inteiro com os dados vindos do backend.
  /// Chama isso logo após carregar a lista de conversas.
  static void popularDoBackend(List<Map<String, dynamic>> dados) {
    final Map<String, int> novosNaoLidos = {};
    for (final item in dados) {
      final id = (item['conversaId'] ?? item['id'] ?? item['_id'])?.toString();
      final count = int.tryParse(
            (item['naoLidas'] ?? item['count'] ?? item['total'] ?? item['unread'] ?? '0')
                .toString(),
          ) ??
          0;
      if (id != null && count > 0) {
        novosNaoLidos[id] = count;

        final tipo = item['tipo']?.toString() ?? item['conversa']?['tipo']?.toString();
        if (tipo != null && tipo.isNotEmpty) {
          _conversaTipos[id] = tipo.trim().toUpperCase();
        }
      }
    }

    _lidasNaSessao.removeWhere((id) => !novosNaoLidos.containsKey(id));

    _naoLidas.clear();
    novosNaoLidos.forEach((id, count) {
      // Se a conversa foi lida nesta sessão ou está aberta no momento, ignora o estado desatualizado do backend
      if (_lidasNaSessao.contains(id) || _conversaAbertaId == id) {
        return;
      }
      _naoLidas[id] = count;
    });
    _notificar();
  }

  /// Chamado quando chega evento de socket (nova mensagem ou novo chamado) —
  /// incrementa sem precisar rebater na API.
  static void incrementar(String conversaId) {
    // Se a conversa está aberta pelo usuário neste exato momento, não faz nada
    if (_conversaAbertaId == conversaId) {
      return;
    }
    // Nova mensagem recebida anula a leitura da sessão para esta conversa
    _lidasNaSessao.remove(conversaId);
    _naoLidas[conversaId] = (_naoLidas[conversaId] ?? 0) + 1;
    _notificar();
  }

  /// Define explicitamente se uma conversa tem mensagens não lidas.
  static void setUnread(String conversaId, {int count = 1}) {
    if (_conversaAbertaId == conversaId) return;
    _lidasNaSessao.remove(conversaId);
    _naoLidas[conversaId] = count > 0 ? count : 1;
    _notificar();
  }

  /// Chamado ao abrir uma conversa — zera localmente na hora (UX imediata).
  static void markRead(String conversaId) {
    _lidasNaSessao.add(conversaId);
    _naoLidas.remove(conversaId);
    _notificar();
  }

  /// Mantém apenas as contagens das conversas ativas/disponíveis fornecidas.
  static void manterApenas(Set<String> ids) {
    _naoLidas.removeWhere((key, _) => !ids.contains(key));
    _notificar();
  }

  static void manterApenasPorTipo(Set<String> ids, String tipo) {
    final tipoUpper = tipo.trim().toUpperCase();
    _naoLidas.removeWhere((key, _) {
      final itemTipo = _conversaTipos[key] ?? 'DIAGNOSTICO';
      if (itemTipo == tipoUpper) {
        return !ids.contains(key);
      }
      return false;
    });
    _notificar();
  }

  /// Tem mensagens não lidas nessa conversa?
  static bool hasUnread(String conversaId) {
    return (_naoLidas[conversaId] ?? 0) > 0;
  }

  /// Total de conversas com pelo menos uma não lida (pra badge do sidebar).
  static int get totalUnread => _naoLidas.values.where((n) => n > 0).length;

  static int get totalDiagnosticoUnread {
    return _naoLidas.entries.where((entry) {
      final tipo = _conversaTipos[entry.key] ?? 'DIAGNOSTICO';
      return tipo == 'DIAGNOSTICO' && entry.value > 0;
    }).length;
  }

  static int get totalEsquemaUnread {
    return _naoLidas.entries.where((entry) {
      final tipo = _conversaTipos[entry.key] ?? 'DIAGNOSTICO';
      return tipo == 'ESQUEMA_ELETRICO' && entry.value > 0;
    }).length;
  }

  /// Contagem exata de não lidas numa conversa específica.
  static int countFor(String conversaId) => _naoLidas[conversaId] ?? 0;
}