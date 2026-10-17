import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'firebase_options.dart';
import 'theme/app_theme.dart';
import 'screens/login/login_screen.dart';
import 'screens/login/esqueci_senha_screen.dart';
import 'screens/register/register_screen.dart';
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

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AuthStorage.init();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

  logN.i('App iniciado');

  final loggedIn = await AuthStorage.isLoggedIn();

  if (loggedIn) {
    final token = await AuthStorage.getToken();
    if (token != null) {
      socketService.conectar(token);
      await pushService.inicializar();
      await ChatReadTracker.carregarDaApi(token);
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

class _AutexAppState extends State<AutexApp> {
  late final _SessionRouteObserver _routeObserver;
  Timer? _sessionTimer;
  String _currentRoute = '';
  bool _redirectingToLogin = false;

  @override
  void initState() {
    super.initState();
    _currentRoute = widget.initialRoute;
    _routeObserver = _SessionRouteObserver((routeName) {
      _currentRoute = routeName;
      if (routeName == '/home') _redirectingToLogin = false;
    });
    _sessionTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      _checkSession();
    });
  }

  Future<void> _checkSession() async {
    if (_currentRoute == '/login' ||
        _currentRoute == '/forgot-password' ||
        _redirectingToLogin) {
      return;
    }

    final loggedIn = await AuthStorage.isLoggedIn();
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

  @override
  void dispose() {
    _sessionTimer?.cancel();
    super.dispose();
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
      routes: {
        '/login': (context) => const LoginScreen(),
        '/forgot-password': (context) => const EsqueciSenhaScreen(),
        '/register': (context) => const RegisterScreen(),
        '/home': (context) => const HomeScreen(),
        '/dashboard': (context) => const DashboardScreen(),
        '/profile': (context) => const ProfileScreen(),
        '/edit-profile': (context) => const EditProfileScreen(),
        '/history': (context) => const HistoryScreen(),
        '/diagnostic': (context) => const DiagnosticScreen(),
        '/diagnostic-result': (context) => const DiagnosticResultScreen(),
        '/plans': (context) => const PlansScreen(),
        '/pagamento': (context) => const PaymentScreen(),
        '/chat': (context) => const ChatScreen(),
        '/chat-history': (context) => const ChatHistoryScreen(),
        '/change-password': (context) => const ChangePasswordScreen(),
        '/empresa/criar': (context) => const CriarEmpresaScreen(),
        '/empresa/funcionarios': (context) => const EmpresaFuncionariosScreen(),
        '/admin/users': (context) => const UsersScreen(),
        '/solicitar-esquema': (context) => const SolicitarEsquemaScreen(),
        '/minhas-solicitacoes': (context) => const MinhasSolicitacoesScreen(),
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