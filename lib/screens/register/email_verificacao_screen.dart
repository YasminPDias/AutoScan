import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../theme/app_colors.dart';
import '../../utils/responsive.dart';
import '../../services/auth_service.dart';

/// Tela de verificação de email — recebe só o email, sem token.
///
/// Uso (após registro ou login com email não verificado):
/// ```dart
/// Navigator.push(
///   context,
///   MaterialPageRoute(
///     builder: (_) => EmailVerificacaoScreen(email: email),
///   ),
/// );
/// ```
class EmailVerificacaoScreen extends StatefulWidget {
  final String email;

  const EmailVerificacaoScreen({
    super.key,
    required this.email,
  });

  @override
  State<EmailVerificacaoScreen> createState() => _EmailVerificacaoScreenState();
}

class _EmailVerificacaoScreenState extends State<EmailVerificacaoScreen> {
  final List<TextEditingController> _controllers =
      List.generate(6, (_) => TextEditingController());
  final List<FocusNode> _focusNodes = List.generate(6, (_) => FocusNode());

  bool _isLoading = false;
  String? _errorMessage;
  String? _successMessage;

  int _cooldownSegundos = 60;
  Timer? _cooldownTimer;

  @override
  void initState() {
    super.initState();
    _iniciarCooldown();
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  void _iniciarCooldown() {
    _cooldownSegundos = 60;
    _cooldownTimer?.cancel();
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_cooldownSegundos <= 0) {
        timer.cancel();
      } else {
        setState(() => _cooldownSegundos--);
      }
    });
  }

  String get _codigo => _controllers.map((c) => c.text).join();

  void _limparCampos() {
    for (final c in _controllers) {
      c.clear();
    }
    if (_focusNodes.isNotEmpty) {
      _focusNodes[0].requestFocus();
    }
  }

  // ─── Verificar código ──────────────────────────────────────────────

  Future<void> _verificarCodigo() async {
    final codigo = _codigo;
    if (codigo.length != 6) {
      setState(() => _errorMessage = 'Digite o código completo de 6 dígitos.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _successMessage = null;
    });

    try {
      final result = await AuthService.verificarEmail(
        email: widget.email,
        codigo: codigo,
      );

      if (!mounted) return;

      if (result['success'] == true) {
        setState(() => _successMessage = 'Email verificado com sucesso!');
        await Future.delayed(const Duration(milliseconds: 800));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Email verificado! Faça seu login.'),
            backgroundColor: Colors.green,
          ),
        );
        Navigator.pushReplacementNamed(context, '/login');
      } else {
        _limparCampos();
        setState(
          () => _errorMessage = result['message'] ?? 'Código inválido.',
        );
      }
    } catch (e) {
      setState(() => _errorMessage = 'Erro de conexão. Tente novamente.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ─── Reenviar código ───────────────────────────────────────────────

  Future<void> _reenviarCodigo() async {
    if (_cooldownSegundos > 0) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _successMessage = null;
    });

    try {
      final result = await AuthService.reenviarCodigoEmail(
        email: widget.email,
      );

      if (!mounted) return;

      if (result['success'] == true) {
        _limparCampos();
        _iniciarCooldown();
        setState(() => _successMessage = 'Código reenviado com sucesso.');
      } else {
        setState(
          () => _errorMessage = result['message'] ?? 'Erro ao reenviar código.',
        );
      }
    } catch (e) {
      setState(() => _errorMessage = 'Erro de conexão. Tente novamente.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ─── Build ─────────────────────────────────────────────────────────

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
                      Icon(
                        Icons.mark_email_unread_outlined,
                        size: 64,
                        color: AppColors.primaryRed,
                      ),
                      const SizedBox(height: 24),
                      const Text(
                        'Verificação de email',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Enviamos um código de 6 dígitos para',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        widget.email,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text.rich(
                          TextSpan(
                            text: 'Email errado? ',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.normal,
                              color: AppColors.textSecondary,
                            ),
                            children: [
                              TextSpan(
                                text: 'Voltar ao cadastro',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.primaryRed,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 32),

                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(6, (i) => _buildDigitField(i)),
                      ),
                      const SizedBox(height: 16),

                      if (_successMessage != null) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.green.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Colors.green.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.check_circle_outline,
                                color: Colors.green,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _successMessage!,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Colors.green,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      if (_errorMessage != null) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primaryRed.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: AppColors.primaryRed.withValues(alpha: 0.3),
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
                        const SizedBox(height: 16),
                      ],

                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: _isLoading ? null : _verificarCodigo,
                          child: _isLoading
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('Verificar'),
                        ),
                      ),
                      const SizedBox(height: 16),

                      TextButton(
                        onPressed: _cooldownSegundos > 0 || _isLoading
                            ? null
                            : _reenviarCodigo,
                        child: Text(
                          _cooldownSegundos > 0
                              ? 'Reenviar código em ${_cooldownSegundos}s'
                              : 'Reenviar código',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: _cooldownSegundos > 0
                                ? AppColors.textSecondary
                                : AppColors.primaryRed,
                          ),
                        ),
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

  Widget _buildDigitField(int index) {
    return Container(
      width: 44,
      height: 54,
      margin: EdgeInsets.only(
        left: index == 0 ? 0 : 4,
        right: index == 5 ? 0 : 4,
      ),
      child: TextField(
        controller: _controllers[index],
        focusNode: _focusNodes[index],
        textAlign: TextAlign.center,
        textAlignVertical: TextAlignVertical.center,
        keyboardType: TextInputType.number,
        style: const TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.bold,
          color: AppColors.textPrimary,
        ),
        decoration: InputDecoration(
          counterText: '',
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppColors.divider),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppColors.divider),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppColors.primaryRed, width: 2),
          ),
        ),
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(6),
        ],
        onChanged: (value) {
          // Trata cola de código completo (ex: colar 123456)
          if (value.length > 1) {
            final digits = value.replaceAll(RegExp(r'\D'), '');
            for (int i = 0; i < 6; i++) {
              _controllers[i].text = i < digits.length ? digits[i] : '';
            }
            if (digits.length >= 6) {
              _focusNodes[5].requestFocus();
              _verificarCodigo();
            } else if (digits.isNotEmpty) {
              final nextIndex = digits.length < 6 ? digits.length : 5;
              _focusNodes[nextIndex].requestFocus();
            }
            return;
          }

          if (value.isNotEmpty && index < 5) {
            _focusNodes[index + 1].requestFocus();
          }
          if (value.isEmpty && index > 0) {
            _focusNodes[index - 1].requestFocus();
          }
          if (_codigo.length == 6) {
            _verificarCodigo();
          }
        },
      ),
    );
  }
}