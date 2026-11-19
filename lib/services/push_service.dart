import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:http/http.dart' as http;
import 'api_client.dart';
import 'api_config.dart';
import 'auth_storage.dart';
import 'chat_read_tracker.dart';
import 'logger_service.dart';

/// Usado tanto pro MaterialApp (navigatorKey:) quanto pro deep-link ao tocar
/// numa notificação — mora aqui porque só é usado por causa do push.
final navigatorKey = GlobalKey<NavigatorState>();

/// Pra mostrar SnackBar de fora de qualquer tela específica (ex: push
/// chegando em foreground enquanto o usuário está em outra tela).
final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

// precisa estar fora de qualquer classe: roda em isolate separado
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // apenas garante que o app "acorde" pra entregar o push; navegação real
  // acontece em onMessageOpenedApp / getInitialMessage quando o usuário toca
}

class PushService {
  static final PushService _instance = PushService._internal();
  factory PushService() => _instance;
  PushService._internal();

  String? _tokenAtual;
  StreamSubscription<RemoteMessage>? _onMessageSub;
  StreamSubscription<RemoteMessage>? _onMessageOpenedAppSub;
  StreamSubscription<String>? _onTokenRefreshSub;
  bool _initialMessageChecked = false;
  final Set<String> _mensagensAbertasIds = <String>{};
  String? _ultimaConversaAbertaId;
  DateTime? _ultimoToqueEm;

  Future<bool> checarPermissao() async {
    try {
      final settings = await FirebaseMessaging.instance.getNotificationSettings();
      return settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
    } catch (e) {
      loggerService.w('Erro ao checar permissão de notificação: $e');
      return false;
    }
  }

  Future<bool> solicitarPermissao() async {
    try {
      final settings = await FirebaseMessaging.instance.requestPermission();
      final granted = settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
      if (granted) {
        await inicializar();
      }
      return granted;
    } catch (e) {
      loggerService.w('Erro ao solicitar permissão de notificação: $e');
      return false;
    }
  }

  Future<void> inicializar() async {
    // Cancela assinaturas anteriores caso inicializar() seja chamado mais de uma
    // vez (ex.: boot + login + solicitarPermissao), evitando empilhar N telas de /chat.
    await _onMessageSub?.cancel();
    _onMessageSub = FirebaseMessaging.onMessage.listen((message) {
      loggerService.i('Push recebido em foreground: ${message.data}');
      _tratarPushEmForeground(message);
    });

    await _onMessageOpenedAppSub?.cancel();
    _onMessageOpenedAppSub = FirebaseMessaging.onMessageOpenedApp.listen(_tratarToque);

    // Executa a solicitação de permissão e o registro do token em segundo plano
    // para nunca bloquear a inicialização ou o fluxo de login
    _inicializarFCMBackground();
  }

  Future<void> _inicializarFCMBackground() async {
    try {
      await FirebaseMessaging.instance.requestPermission();
    } catch (e) {
      loggerService.w('Permissão de notificação não concedida: $e');
      // segue sem push — isso nunca deve travar login ou qualquer outro fluxo
    }

    try {
      final token = kIsWeb
          ? await FirebaseMessaging.instance.getToken(vapidKey: ApiConfig.vapidKey)
          : await FirebaseMessaging.instance.getToken();
      _tokenAtual = token;
      if (kDebugMode) {
        debugPrint('FCM TOKEN: $token');
      }
      if (token != null) await _registrarTokenNoBackend(token);
      await _onTokenRefreshSub?.cancel();
      _onTokenRefreshSub = FirebaseMessaging.instance.onTokenRefresh.listen((novoToken) {
        _tokenAtual = novoToken;
        _registrarTokenNoBackend(novoToken);
      });
    } catch (e) {
      loggerService.w('Não foi possível obter/registrar o token FCM: $e');
    }

    if (!_initialMessageChecked) {
      _initialMessageChecked = true;
      try {
        final mensagemInicial = await FirebaseMessaging.instance.getInitialMessage();
        if (mensagemInicial != null) _tratarToque(mensagemInicial);
      } catch (e) {
        loggerService.w('Não foi possível obter mensagem inicial do FCM: $e');
      }
    }
  }

  void _tratarPushEmForeground(RemoteMessage message) {
    final conversaId = message.data['conversaId']?.toString();
    final titulo = message.data['titulo']?.toString();
    final corpo = message.data['corpo']?.toString();

    // Se o usuário já está com esta conversa aberta na tela, não precisa
    // incrementar badge nem exibir toast para a própria conversa ativa.
    if (conversaId != null &&
        conversaId.isNotEmpty &&
        ChatReadTracker.conversaAbertaId == conversaId) {
      return;
    }

    if (conversaId != null && conversaId.isNotEmpty) {
      ChatReadTracker.incrementar(conversaId);
    }

    if (titulo == null) return;

    final context = navigatorKey.currentContext;
    if (context == null) return;

    _mostrarNotificacaoOverlay(
      context: context,
      titulo: titulo,
      corpo: corpo,
      conversaId: conversaId,
    );
  }

  void _mostrarNotificacaoOverlay({
    required BuildContext context,
    required String titulo,
    String? corpo,
    String? conversaId,
  }) {
    scaffoldMessengerKey.currentState?.clearSnackBars();
    scaffoldMessengerKey.currentState?.showSnackBar(
      SnackBar(
        // duração generosa — o X fecha antes se o usuário quiser
        duration: const Duration(seconds: 6),
        // padding zero pra o widget customizado preencher tudo
        padding: EdgeInsets.zero,
        // fundo transparente — a cor vem do Container interno
        backgroundColor: Colors.transparent,
        // sem sombra própria do SnackBar — a do Container já faz isso
        elevation: 0,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: 16,
        ),
        content: _AutexToastContent(
          titulo: titulo,
          corpo: corpo,
          conversaId: conversaId,
          onVerPressed: (conversaId != null && conversaId.isNotEmpty)
              ? () {
                  scaffoldMessengerKey.currentState?.clearSnackBars();
                  _abrirConversaDoPush(conversaId);
                }
              : null,
          onDismiss: () => scaffoldMessengerKey.currentState?.clearSnackBars(),
        ),
      ),
    );
  }

  void _tratarToque(RemoteMessage message) {
    final msgId = message.messageId;
    if (msgId != null && msgId.isNotEmpty) {
      if (!_mensagensAbertasIds.add(msgId)) return;
    }
    final conversaId = message.data['conversaId']?.toString();
    if (conversaId != null && conversaId.isNotEmpty) {
      _abrirConversaDoPush(conversaId);
    }
  }

  void _abrirConversaDoPush(String conversaId) {
    final agora = DateTime.now();
    if (_ultimaConversaAbertaId == conversaId &&
        _ultimoToqueEm != null &&
        agora.difference(_ultimoToqueEm!).inMilliseconds < 1500) {
      return;
    }
    _ultimaConversaAbertaId = conversaId;
    _ultimoToqueEm = agora;

    // Se já está visualizando exatamente esta conversa, não empilha outra tela igual
    if (ChatReadTracker.conversaAbertaId == conversaId) {
      return;
    }

    // Se já está em outra conversa no /chat, substitui em vez de empilhar várias
    if (ChatReadTracker.conversaAbertaId != null) {
      navigatorKey.currentState?.pushReplacementNamed(
        '/chat',
        arguments: {'conversaId': conversaId},
      );
      return;
    }

    navigatorKey.currentState?.pushNamed(
      '/chat',
      arguments: {'conversaId': conversaId},
    );
  }

  /// Chama isso no logout, ANTES de limpar o token de autenticação salvo
  /// (o DELETE precisa do Bearer ainda válido). Remove o token desse
  /// dispositivo do backend e invalida ele no Firebase também, pra esse
  /// aparelho parar de receber push dessa conta a partir de agora.
  Future<void> desregistrar() async {
    if (_tokenAtual == null) return;

    try {
      final authToken = await AuthStorage.getToken();
      if (authToken != null) {
        await http
            .delete(
              Uri.parse('${ApiConfig.baseUrl}/dispositivos'),
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer $authToken',
              },
              body: jsonEncode({'fcmToken': _tokenAtual}),
            )
            .timeout(const Duration(seconds: 4));
      }
      await FirebaseMessaging.instance
          .deleteToken()
          .timeout(const Duration(seconds: 4));
      _tokenAtual = null;
    } catch (e) {
      loggerService.w('Falha ao desregistrar token no logout: $e');
    }
  }

  /// Limpa apenas o token FCM local no dispositivo sem fazer requisição ao
  /// backend (usado após exclusão de conta ou sessão já invalidada no servidor).
  Future<void> limparTokenLocal() async {
    try {
      await FirebaseMessaging.instance.deleteToken();
    } catch (e) {
      loggerService.w('Falha ao remover token FCM local: $e');
    } finally {
      _tokenAtual = null;
    }
  }

  Future<void> _registrarTokenNoBackend(String token) async {
    final authToken = await AuthStorage.getToken();
    if (authToken == null) return; // ainda não logado — tenta de novo após login

    try {
      final response = await ApiClient.post(
        '/dispositivos',
        token: authToken,
        body: {
          'fcmToken': token,
          'platform': kIsWeb ? 'web' : (Platform.isIOS ? 'ios' : 'android'),
        },
      );
      loggerService.d('Registro de device token → ${response.statusCode}');
    } catch (e) {
      loggerService.w('Falha ao registrar device token: $e');
    }
  }
}

final pushService = PushService();

/// Conteúdo do toast de notificação no estilo Autex.
/// Usado dentro de um SnackBar customizado — fundo branco,
/// borda esquerda vermelha, ícone de chat, botão "Ver" e X pra fechar.
class _AutexToastContent extends StatelessWidget {
  final String titulo;
  final String? corpo;
  final String? conversaId;
  final VoidCallback? onVerPressed;
  final VoidCallback onDismiss;

  const _AutexToastContent({
    required this.titulo,
    this.corpo,
    this.conversaId,
    this.onVerPressed,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE8E8E8)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // barra vermelha esquerda
            Container(
              width: 4,
              decoration: const BoxDecoration(
                color: Color(0xFFDC143C),
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(12),
                  bottomLeft: Radius.circular(12),
                ),
              ),
            ),
            // ícone
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFFDC143C).withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.chat_bubble_outline_rounded,
                  color: Color(0xFFDC143C),
                  size: 18,
                ),
              ),
            ),
            // texto
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 14, bottom: 14, right: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      titulo,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1A1A1A),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (corpo != null && corpo!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        corpo!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF6B6B6B),
                          height: 1.3,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (onVerPressed != null) ...[
                      const SizedBox(height: 8),
                      GestureDetector(
                        onTap: onVerPressed,
                        child: const Text(
                          'Ver conversa →',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFDC143C),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            // botão fechar
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 8),
              child: GestureDetector(
                onTap: onDismiss,
                child: const Icon(
                  Icons.close,
                  size: 32,
                  color: Color(0xFFAAAAAA),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}