import 'dart:async';
import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:autex/screens/register/email_verificacao_screen.dart';
import 'package:flutter/material.dart';
import 'dart:convert';
import '../../theme/app_colors.dart';
import '../../utils/responsive.dart';
import '../../utils/api_error_helper.dart';
import '../../utils/profile_photo_helper.dart';
import '../../services/auth_service.dart';
import '../../services/auth_storage.dart';
import '../../services/socket_service.dart';
import '../../services/push_service.dart';
import '../../services/empresa/empresa_service.dart';
import '../../services/chat_read_tracker.dart';
import '../../services/api_client.dart';
import '../../services/payment/apple_iap_service.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _emailController = TextEditingController();
  final _senhaController = TextEditingController();
  bool _obscurePassword = true;
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map && args['mensagemErro'] != null) {
      final mensagem = args['mensagemErro'].toString();

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;

        // ─── NOVO: redirect se veio de um 401 com "não verificado" ───
        if (mensagem.toLowerCase().contains('não verificado') &&
            args['email'] != null) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => EmailVerificacaoScreen(
                email: args['email'].toString(),
              ),
            ),
          );
          return;
        }
        // ─────────────────────────────────────────────────────────────

        setState(() => _errorMessage = mensagem);
      });
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _senhaController.dispose();
    super.dispose();
  }

  Map<String, dynamic>? _extractJwtPayload(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return null;
      String payload = parts[1];

      switch (payload.length % 4) {
        case 2:
          payload += '==';
          break;
        case 3:
          payload += '=';
          break;
      }
      final decoded = utf8.decode(base64Url.decode(payload));
      return jsonDecode(decoded) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> _login() async {
    final email = _emailController.text.trim();
    final senha = _senhaController.text;

    if (email.isEmpty || senha.isEmpty) {
      setState(() => _errorMessage = 'Preencha todos os campos.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final result = await AuthService.login(email: email, senha: senha);

      if (!mounted) return;

      if (result['success'] == true) {
        final token = result['token'] ?? '';
        if (token.isNotEmpty) {
          await AuthStorage.saveToken(token);
        }

        final jwtPayload = token.isNotEmpty ? _extractJwtPayload(token) : null;

        String nome = (result['nome'] ?? '').toString().trim();
        String sobrenome = (result['sobrenome'] ?? '').toString().trim();

        if (nome.isEmpty) {
          nome =
              (jwtPayload?['nome'] ??
                      jwtPayload?['name'] ??
                      jwtPayload?['given_name'] ??
                      '')
                  .toString()
                  .trim();
        }
        if (sobrenome.isEmpty) {
          sobrenome =
              (jwtPayload?['sobrenome'] ??
                      jwtPayload?['family_name'] ??
                      jwtPayload?['surname'] ??
                      '')
                  .toString()
                  .trim();
        }

        String userEmail = (result['email'] ?? '').toString().trim();
        if (userEmail.isEmpty) {
          userEmail = (jwtPayload?['email'] ?? jwtPayload?['mail'] ?? '')
              .toString()
              .trim();
        }
        if (userEmail.isEmpty) userEmail = email;

        String? userId = (result['id'] ?? result['userId'])?.toString();
        if (userId == null || userId.trim().isEmpty) {
          userId =
              (jwtPayload?['sub'] ?? jwtPayload?['id'] ?? jwtPayload?['userId'])
                  ?.toString();
        }

        final rawLoginPhoto = (result['fotoPerfil'] ?? '').toString().trim();
        String? fotoPerfil = ProfilePhotoHelper.isRenderable(rawLoginPhoto)
            ? rawLoginPhoto
            : null;
        if (fotoPerfil == null) {
          final claimPhoto =
              (jwtPayload?['fotoPerfil'] ??
                      jwtPayload?['picture'] ??
                      jwtPayload?['avatar'])
                  ?.toString()
                  .trim();
          if (ProfilePhotoHelper.isRenderable(claimPhoto)) {
            fotoPerfil = claimPhoto;
          }
        }

        String userRole = (result['funcao'] ?? '').toString().trim();
        if (userRole.isEmpty) {
          userRole =
              (jwtPayload?['funcao'] ??
                      jwtPayload?['role'] ??
                      jwtPayload?['perfil'] ??
                      '')
                  .toString()
                  .trim();
        }

        String userPhone = (result['telefone'] ?? '').toString().trim();
        if (userPhone.isEmpty) {
          userPhone =
              (jwtPayload?['telefone'] ??
                      jwtPayload?['phone'] ??
                      jwtPayload?['celular'] ??
                      '')
                  .toString()
                  .trim();
        }

        String userMemberSince = (result['memberSince'] ?? '')
            .toString()
            .trim();
        if (userMemberSince.isEmpty) {
          userMemberSince =
              (jwtPayload?['createdAt'] ??
                      jwtPayload?['dataCriacao'] ??
                      jwtPayload?['created_at'] ??
                      '')
                  .toString()
                  .trim();
        }

        if (token.isNotEmpty) {
          final fullProfile = await AuthService.buscarPerfilCompleto(
            token: token,
            userId: userId,
            email: userEmail,
          );

          if (fullProfile['success'] == true) {
            final fullNome = (fullProfile['nome'] ?? '').toString().trim();
            final fullSobrenome = (fullProfile['sobrenome'] ?? '')
                .toString()
                .trim();
            final mergedName = [
              if (fullNome.isNotEmpty) fullNome,
              if (fullSobrenome.isNotEmpty) fullSobrenome,
            ].join(' ').trim();

            if (mergedName.isNotEmpty) {
              nome = fullNome;
              sobrenome = fullSobrenome;
            }

            final fullEmail = (fullProfile['email'] ?? '').toString().trim();
            if (fullEmail.isNotEmpty) userEmail = fullEmail;

            final fullId = (fullProfile['id'] ?? '').toString().trim();
            if (fullId.isNotEmpty) userId = fullId;

            final fullPhoto = (fullProfile['fotoPerfil'] ?? '')
                .toString()
                .trim();
            if (ProfilePhotoHelper.isRenderable(fullPhoto)) {
              fotoPerfil = fullPhoto;
            }

            final fullRole = (fullProfile['funcao'] ?? '').toString().trim();
            if (fullRole.isNotEmpty) userRole = fullRole;

            final fullPhone = (fullProfile['telefone'] ?? '').toString().trim();
            if (fullPhone.isNotEmpty) userPhone = fullPhone;

            final fullMemberSince = (fullProfile['memberSince'] ?? '')
                .toString()
                .trim();
            if (fullMemberSince.isNotEmpty) userMemberSince = fullMemberSince;
          }
        }

        final resolvedFullName = [
          nome,
          sobrenome,
        ].where((s) => s.toString().trim().isNotEmpty).join(' ').trim();

        final currentName = await AuthStorage.getUserName();
        final currentEmail = await AuthStorage.getUserEmail();
        final currentPhoto = await AuthStorage.getUserProfilePhoto();
        final isSameUser =
            currentEmail != null && currentEmail.trim() == userEmail.trim();

        bool isEmpresaAdmin = false;
        String? empresaId;
        try {
          if (token.isNotEmpty) {
            final me = await ApiClient.get('/auth/me', token: token);
            if (me.statusCode == 200) {
              final d = jsonDecode(me.body) as Map<String, dynamic>;
              final role = d['funcao']?.toString();
              isEmpresaAdmin = role == 'ADMIN_EMPRESA' || role == 'EMPRESA_ADMIN';
              empresaId = d['empresaId']?.toString() ?? 
                          d['empresa']?['id']?.toString() ?? 
                          d['empresa']?['_id']?.toString();
              final empresaStatus = d['empresaStatus']?.toString() ?? d['empresa']?['status']?.toString();
              final plano = d['plano']?.toString();

              final resolvedPhoto = fotoPerfil ??
                  (isSameUser && ProfilePhotoHelper.isRenderable(currentPhoto)
                      ? currentPhoto
                      : null);

              await AuthStorage.saveUser(
                id: userId,
                name: resolvedFullName.isNotEmpty
                    ? resolvedFullName
                    : (isSameUser &&
                              currentName != null &&
                              currentName.trim().isNotEmpty
                          ? currentName
                          : null),
                email: userEmail,
                profilePhoto: resolvedPhoto,
                role: userRole.isNotEmpty ? userRole : null,
                phone: userPhone.isNotEmpty ? userPhone : null,
                memberSince: userMemberSince.isNotEmpty ? userMemberSince : null,
                isEmpresaAdmin: isEmpresaAdmin,
                empresaId: empresaId,
                empresaStatus: empresaStatus,
                plano: plano,
              );
              if (resolvedPhoto == null) {
                await AuthStorage.clearUserProfilePhoto();
              }
            }
          }
        } catch (_) {}

        if (token.isNotEmpty) {
          socketService.conectar(token);
          unawaited(AppleIapService.instancia.reprocessarPendentes());
          unawaited(pushService.inicializar().catchError((_) {}));
          unawaited(ChatReadTracker.carregarDaApi(token).catchError((_) {}));
        }

        if (!mounted) return;
        await AssinaturaStore.instancia.carregar();
        if (!mounted) return;
        Navigator.pushReplacementNamed(context, '/home');

      // ─── ALTERADO: trata "email não verificado" no erro ────────────
      } else {
        final message = (result['message'] ?? 'Credenciais inválidas.').toString();

        if (message.toLowerCase().contains('não verificado')) {
          if (!mounted) return;
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => EmailVerificacaoScreen(email: email),
            ),
          );
          return;
        }

        setState(() => _errorMessage = message);
      }
      // ───────────────────────────────────────────────────────────────

    } catch (e) {
      setState(() => _errorMessage = ApiErrorHelper.formatarErroRede(e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: context.isDesktop ? 450 : double.infinity,
              ),
              child: Card(
                child: Padding(
                  padding: EdgeInsets.all(context.isDesktop ? 48 : 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Image.asset(
                        'lib/assets/Logo Autex.png',
                        width: context.isDesktop ? 260 : 210,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(height: 35),
                      const Text(
                        'Diagnósticos Inteligentes de Veículos',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 18,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 35),
                      TextField(
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(
                          hintText: 'Email',
                          prefixIcon: Icon(Icons.email_outlined),
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _senhaController,
                        obscureText: _obscurePassword,
                        decoration: InputDecoration(
                          hintText: 'Senha',
                          prefixIcon: const Icon(Icons.lock_outline),
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscurePassword
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                            ),
                            onPressed: () {
                              setState(
                                () => _obscurePassword = !_obscurePassword,
                              );
                            },
                          ),
                        ),
                        onSubmitted: (_) => _login(),
                      ),
                      if (_errorMessage != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primaryRed.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: AppColors.primaryRed.withValues(
                                alpha: 0.3,
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.error_outline,
                                color: AppColors.primaryRed,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: AppColors.primaryRed,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: _isLoading ? null : _login,
                          child: _isLoading
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('Entrar'),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _isLoading
                            ? null
                            : () => Navigator.pushNamed(
                                  context,
                                  '/forgot-password',
                                ),
                        child: const Text(
                          'Esqueci minha senha',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppColors.primaryRed,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Text(
                            'Não tem uma conta?',
                            style: TextStyle(
                              fontSize: 14,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              Navigator.pushNamed(context, '/register');
                            },
                            child: const Text(
                              'Cadastrar-se',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primaryRed,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}