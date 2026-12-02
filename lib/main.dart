import 'dart:async';
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'firebase_options.dart';
import 'theme/app_theme.dart';
import 'screens/login/login_screen.dart';
import 'screens/login/esqueci_senha_screen.dart';
import 'screens/register/register_screen.dart';
import 'screens/register/email_verificacao_screen.dart';
import 'screens/home/home_screen.dart';
import 'screens/dashboard/dashboard_screen.dart';
import 'screens/profile/profile_screen.dart';
import 'screens/profile/edit_profile_screen.dart';
import 'screens/profile/change_password_screen.dart';
import 'screens/history/history_screen.dart';
import 'screens/diagnostic/diagnostic_screen.dart';
import 'screens/diagnostic/diagnostic_result_screen.dart';
import 'screens/plans/plans_screen.dart';
import 'screens/payment/payment_screen.dart';
import 'screens/chat/chat_screen.dart';
import 'screens/chat/chat_history_screen.dart';
import 'screens/empresa/criar_empresa_screen.dart';
import 'screens/empresa/empresa_funcionario_screen.dart';
import 'screens/admin/users_screen.dart';
import 'screens/esquema/solicitar_esquema_screen.dart';
import 'screens/esquema/minhas_solicitacoes_screen.dart';
import 'services/auth_storage.dart';
import 'services/logger_service.dart';
import 'services/socket_service.dart';
import 'services/push_service.dart';
import 'services/chat_read_tracker.dart';
import 'services/version/version_watcher.dart';
import 'services/payment/apple_iap_service.dart';
import 'screens/payment/assinatura_store.dart';
import 'widgets/auth_guard.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  FlutterError.onError = (FlutterErrorDetails details) {
    loggerService.e(
      'Erro de Flutter capturado: ${details.exceptionAsString()}',
      error: details.exception,
      stackTrace: details.stack,
    );
  };

  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    loggerService.e(
      'Erro assíncrono não tratado: $error',
      error: error,
      stackTrace: stack,
    );
    return true;
  };

  ErrorWidget.builder = (FlutterErrorDetails details) {
    loggerService.e(
      'Falha ao renderizar widget: ${details.exceptionAsString()}',
      error: details.exception,
      stackTrace: details.stack,
    );
    return Material(
      color: Colors.transparent,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'Não foi possível exibir este componente.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
          ),
        ),
      ),
    );
  };

  await AuthStorage.init();
  AppleIapService.instancia.iniciar();
  try {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  } catch (e) {
    loggerService.w('Falha ao inicializar Firebase (continuando sem push): $e');
  }

  logN.i('App iniciado');

  final loggedIn = await AuthStorage.isLoggedIn();

  if (loggedIn) {
    final token = await AuthStorage.getToken();
    if (token != null) {
      socketService.conectar(token);
      unawaited(AppleIapService.instancia.reprocessarPendentes());
      unawaited(
        pushService.inicializar().catchError((Object e) {
          loggerService.w('Falha ao inicializar PushService: $e');
        }),
      );
      unawaited(
        ChatReadTracker.carregarDaApi(token).catchError((Object e) {
          loggerService.w('Falha ao carregar contadores de leitura no boot: $e');
        }),
      );
      unawaited(AuthStorage.atualizarUsuarioDoServidor());
      unawaited(AssinaturaStore.instancia.verificarStatusAcompanhamento());
    }
  }

  final conversaIdDaUrl = kIsWeb ? Uri.base.queryParameters['conversaId'] : null;

  runApp(AutexApp(initialRoute: loggedIn ? '/home' : '/login'));

  // Na web, checa a cada 5 min se há build novo e recarrega sozinho.
  // Fora da web o start() retorna na hora (if (!kIsWeb) return).
  versionWatcher.start();

  if (loggedIn && conversaIdDaUrl != null) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      navigatorKey.currentState
          ?.pushNamed('/chat', arguments: {'conversaId': conversaIdDaUrl});
    });
  }
}

class AutexApp extends StatefulWidget {
  final String initialRoute;
  const AutexApp({super.key, required this.initialRoute});

  @override
  State<AutexApp> createState() => _AutexAppState();
}

class _AutexAppState extends State<AutexApp> with WidgetsBindingObserver {
  late final _SessionRouteObserver _routeObserver;
  Timer? _sessionTimer;
  String _currentRoute = '';
  bool _redirectingToLogin = false;

  static bool isPublicRoute(String path) {
    final cleanPath = path.split('?').first.trim();
    return cleanPath == '/login' ||
        cleanPath == '/register' ||
        cleanPath == '/forgot-password' ||
        cleanPath == '/esqueci-senha' ||
        cleanPath == '/verificar-codigo' ||
        cleanPath == '/verificar-email' ||
        cleanPath == '/email-verificacao';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentRoute = widget.initialRoute;
    _routeObserver = _SessionRouteObserver((routeName) {
      _currentRoute = routeName;
      if (routeName == '/home') _redirectingToLogin = false;
    });
    _sessionTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      _checkSession();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sessionTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      if (AuthStorage.isLoggedInSync()) {
        unawaited(AppleIapService.instancia.reprocessarPendentes());
        AssinaturaStore.instancia.verificarStatusAcompanhamento();
      }
    }
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) {
    final uri = routeInformation.uri;
    final path = uri.path.isEmpty ? '/' : uri.path;
    return _interceptRouteNavigation(path);
  }

  @override
  Future<bool> didPushRoute(String route) {
    final uri = Uri.parse(route);
    final path = uri.path.isEmpty ? '/' : uri.path;
    return _interceptRouteNavigation(path);
  }

  Future<bool> _interceptRouteNavigation(String path) async {
    final loggedIn = AuthStorage.isLoggedInSync();
    final isPublic = isPublicRoute(path);

    // Se NÃO está logado e tentou acessar qualquer rota privada pela barra de endereços
    if (!loggedIn && !isPublic) {
      logN.w('Tentativa de acesso não autorizado à rota: $path');
      if (_currentRoute == '/login') {
        _restoreBrowserUrl('/login');
        return true; // Já está no login; cancela push repetido
      } else {
        navigatorKey.currentState?.pushNamedAndRemoveUntil(
          '/login',
          (route) => false,
          arguments: const {
            'mensagemErro': 'Você precisa estar logado para acessar esta página.',
          },
        );
        return true;
      }
    }

    // Se JÁ está logado e tentou acessar tela de login/registro
    if (loggedIn && (path == '/login' || path == '/register' || path == '/forgot-password' || path == '/esqueci-senha')) {
      if (_currentRoute == '/home') {
        _restoreBrowserUrl('/home');
        return true;
      } else {
        navigatorKey.currentState?.pushNamedAndRemoveUntil(
          '/home',
          (route) => false,
        );
        return true;
      }
    }

    return false;
  }

  void _restoreBrowserUrl(String route) {
    if (kIsWeb) {
      try {
        SystemNavigator.routeInformationUpdated(uri: Uri.parse(route));
      } catch (_) {}
    }
  }

  Future<void> _checkSession() async {
    if (isPublicRoute(_currentRoute) || _redirectingToLogin) {
      return;
    }

    final loggedIn = AuthStorage.isLoggedInSync();
    if (loggedIn || !mounted || _currentRoute == '/login') return;

    _redirectingToLogin = true;
    socketService.desconectar();
    try {
      await pushService.desregistrar();
    } catch (_) {}
    if (!mounted) return;

    navigatorKey.currentState?.pushNamedAndRemoveUntil(
      '/login',
      (route) => false,
      arguments: const {
        'mensagemErro': 'Sua sessão expirou. Faça login novamente.',
      },
    );
  }

  static Route<dynamic> _buildRoute(RouteSettings settings) {
    final name = settings.name ?? '/login';
    final uri = Uri.parse(name);
    final path = uri.path.isEmpty ? '/' : uri.path;

    Widget page;

    switch (path) {
      case '/':
        final loggedIn = AuthStorage.isLoggedInSync();
        page = loggedIn ? const HomeScreen() : const LoginScreen();
        break;

      // ─── Telas de Autenticação (Públicas) ──────────────────────────
      case '/login':
        page = const LoginScreen();
        break;
      case '/forgot-password':
      case '/esqueci-senha':
        page = const EsqueciSenhaScreen();
        break;
      case '/register':
        page = const RegisterScreen();
        break;
      case '/verificar-codigo':
      case '/verificar-email':
      case '/email-verificacao':
        String email = '';
        if (settings.arguments is Map) {
          email = (settings.arguments as Map)['email']?.toString() ?? '';
        } else if (settings.arguments is String) {
          email = settings.arguments as String;
        } else if (uri.queryParameters.containsKey('email')) {
          email = uri.queryParameters['email']!;
        }
        if (email.isEmpty) {
          page = const LoginScreen();
        } else {
          page = EmailVerificacaoScreen(email: email);
        }
        break;

      // ─── Telas do Sistema (Privadas / Protegidas) ───────────────────
      case '/home':
        page = const HomeScreen();
        break;
      case '/dashboard':
        page = const DashboardScreen();
        break;
      case '/profile':
        page = const ProfileScreen();
        break;
      case '/edit-profile':
        page = const EditProfileScreen();
        break;
      case '/history':
        page = const HistoryScreen();
        break;
      case '/diagnostic':
        page = const DiagnosticScreen();
        break;
      case '/diagnostic-result':
        page = const DiagnosticResultScreen();
        break;
      case '/plans':
        page = const PlansScreen();
        break;
      case '/pagamento':
        page = AppleIapService.suportado
            ? const PlansScreen()
            : const PaymentScreen();
        break;
      case '/chat':
        page = const ChatScreen();
        break;
      case '/chat-history':
        page = const ChatHistoryScreen();
        break;
      case '/change-password':
        page = const ChangePasswordScreen();
        break;
      case '/empresa/criar':
      case '/criar-empresa':
        page = const CriarEmpresaScreen();
        break;
      case '/empresa/funcionarios':
        page = const EmpresaFuncionariosScreen();
        break;
      case '/admin/users':
        page = const UsersScreen();
        break;
      case '/solicitar-esquema':
        page = const SolicitarEsquemaScreen();
        break;
      case '/minhas-solicitacoes':
        page = const MinhasSolicitacoesScreen();
        break;

      default:
        final loggedIn = AuthStorage.isLoggedInSync();
        page = loggedIn ? const HomeScreen() : const LoginScreen();
        break;
    }

    // Se for uma rota privada, protege também via AuthGuard
    if (!isPublicRoute(path)) {
      page = AuthGuard(child: page);
    }

    return MaterialPageRoute(
      settings: settings,
      builder: (_) => page,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      scaffoldMessengerKey: scaffoldMessengerKey,
      title: 'Autex',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      navigatorObservers: [_routeObserver],
      initialRoute: widget.initialRoute,
      builder: (context, child) => SafeArea(
        top: false,
        maintainBottomViewPadding: true,
        child: child ?? const SizedBox.shrink(),
      ),
      onGenerateInitialRoutes: (initialRouteName) {
        final uri = Uri.parse(initialRouteName);
        final path = uri.path.isEmpty ? '/' : uri.path;
        final loggedIn = AuthStorage.isLoggedInSync();

        if (!loggedIn && !isPublicRoute(path)) {
          return [
            MaterialPageRoute(
              settings: const RouteSettings(name: '/login'),
              builder: (_) => const LoginScreen(),
            ),
          ];
        }

        if (loggedIn && (path == '/' || isPublicRoute(path))) {
          return [
            MaterialPageRoute(
              settings: const RouteSettings(name: '/home'),
              builder: (_) => const HomeScreen(),
            ),
          ];
        }

        return [
          _buildRoute(RouteSettings(name: initialRouteName)),
        ];
      },
      onGenerateRoute: (settings) {
        final name = settings.name ?? '/login';
        final uri = Uri.parse(name);
        final path = uri.path.isEmpty ? '/' : uri.path;
        final loggedIn = AuthStorage.isLoggedInSync();

        // 1. Bloqueia acesso a rotas privadas se deslogado
        if (!loggedIn && !isPublicRoute(path)) {
          return MaterialPageRoute(
            settings: const RouteSettings(name: '/login'),
            builder: (_) => const LoginScreen(),
          );
        }

        // 2. Se já estiver logado e tentar abrir /login ou /register, manda pra /home
        if (loggedIn && (path == '/login' || path == '/register' || path == '/forgot-password' || path == '/esqueci-senha')) {
          return MaterialPageRoute(
            settings: const RouteSettings(name: '/home'),
            builder: (_) => const HomeScreen(),
          );
        }

        // 3. Monta a rota autorizada
        return _buildRoute(settings);
      },
      onUnknownRoute: (settings) {
        final loggedIn = AuthStorage.isLoggedInSync();
        final targetRoute = loggedIn ? '/home' : '/login';
        return MaterialPageRoute(
          settings: RouteSettings(name: targetRoute),
          builder: (_) => loggedIn ? const HomeScreen() : const LoginScreen(),
        );
      },
    );
  }
}

class _SessionRouteObserver extends NavigatorObserver {
  final void Function(String routeName) onRouteChanged;

  _SessionRouteObserver(this.onRouteChanged);

  void _notify(Route<dynamic>? route) {
    final name = route?.settings.name;
    if (name != null) onRouteChanged(name);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _notify(route);
    super.didPush(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _notify(newRoute);
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _notify(previousRoute);
    super.didPop(route, previousRoute);
  }
}