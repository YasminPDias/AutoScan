import 'package:flutter/material.dart';
import '../services/auth_storage.dart';
import '../services/push_service.dart' show navigatorKey;
import '../theme/app_colors.dart';

/// Guarda que protege telas autenticadas no Autex.
/// Se o usuário não estiver logado, exibe um loader e redireciona imediatamente para o /login.
class AuthGuard extends StatefulWidget {
  final Widget child;

  const AuthGuard({super.key, required this.child});

  @override
  State<AuthGuard> createState() => _AuthGuardState();
}

class _AuthGuardState extends State<AuthGuard> {
  bool _checked = false;
  bool _allowed = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  void _check() {
    final loggedIn = AuthStorage.isLoggedInSync();
    if (!loggedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        navigatorKey.currentState?.pushNamedAndRemoveUntil(
          '/login',
          (route) => false,
          arguments: const {
            'mensagemErro': 'Você precisa estar logado para acessar esta página.',
          },
        );
      });
      if (mounted) {
        setState(() {
          _checked = true;
          _allowed = false;
        });
      }
    } else {
      if (mounted) {
        setState(() {
          _checked = true;
          _allowed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthStorage.isLoggedInSync()) {
      return const Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: CircularProgressIndicator(color: AppColors.primaryRed),
        ),
      );
    }

    if (!_checked || !_allowed) {
      return const Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: CircularProgressIndicator(color: AppColors.primaryRed),
        ),
      );
    }

    return widget.child;
  }
}
