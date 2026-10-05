import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'firebase_options.dart';
import 'theme/app_theme.dart';
import 'screens/login/login_screen.dart';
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

class AutexApp extends StatelessWidget {
  final String initialRoute;
  const AutexApp({super.key, required this.initialRoute});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      scaffoldMessengerKey: scaffoldMessengerKey,
      title: 'Autex',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      initialRoute: initialRoute,
      routes: {
        '/login': (context) => const LoginScreen(),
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