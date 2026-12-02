import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:autex/services/payment/apple_iap_service.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:typed_data';
import '../../theme/app_colors.dart';
import '../../layouts/desktop_layout.dart';
import '../../utils/responsive.dart';
import '../../utils/profile_photo_helper.dart';
import '../../widgets_defaults/diagnostic_item.dart';
import '../../services/auth_storage.dart';
import '../../services/auth_service.dart';
import '../../services/diagnostic_service.dart';
import '../../services/push_service.dart';
import '../../widgets_defaults/network_avatar_image.dart';
import '../../widgets_defaults/card_assinatura.dart';
import '../../utils/date_formatter.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  String _userName = 'Usuário';
  String _userEmail = '';
  String _userRole = '';
  String _userPhone = '';
  String _memberSince = '';
  String _totalDiagnostics = '--';
  List<Map<String, dynamic>> _recentDiagnostics = [];
  Uint8List? _profilePhotoBytes;
  String? _profilePhotoUrl;
  bool _photoLoadFailed = false;
  bool _notificationsEnabled = false;

  String _formatRole(String role) {
    final normalized = role.trim().toUpperCase();
    switch (normalized) {
      case 'ADMIN':
        return 'Administrador';
      case 'ADMIN_EMPRESA':
      case 'EMPRESA_ADMIN':
        return 'Adm da Empresa';
      case 'FUNCIONARIO_EMPRESA':
        return 'Funcionário';
      case 'ASSISTENTE':
        return 'Assistente';
      case 'CLIENTE':
        return 'Cliente';
      case 'MECANICO':
        return 'Mecânico';
      default:
        return role.trim().isNotEmpty ? role : 'Não informado';
    }
  }

  String _formatDateShort(String isoDate) {
    if (isoDate.trim().isEmpty) return 'Não informado';
    return DateFormatter.formatData(isoDate);
  }

  String _formatMemberSince(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return 'Não informado';
    try {
      final dt = DateFormatter.parseApiDate(value);
      const meses = [
        'Janeiro',
        'Fevereiro',
        'Março',
        'Abril',
        'Maio',
        'Junho',
        'Julho',
        'Agosto',
        'Setembro',
        'Outubro',
        'Novembro',
        'Dezembro',
      ];
      return '${meses[dt.month - 1]} ${dt.year}';
    } catch (_) {
      return value;
    }
  }

  DiagnosticStatus _mapStatus(dynamic rawStatus) {
    final status = rawStatus?.toString().toUpperCase() ?? '';
    switch (status) {
      case 'CONCLUIDO':
        return DiagnosticStatus.resolved;
      case 'INCONCLUSIVO':
        return DiagnosticStatus.urgent;
      case 'PENDENTE':
      case 'EM_ANALISE':
      default:
        return DiagnosticStatus.pending;
    }
  }

  Future<void> _loadRecentDiagnostics() async {
    try {
      final token = await AuthStorage.getToken();
      if (token == null || token.isEmpty) return;

      final result = await DiagnosticService.buscarMeuHistorico(token: token);
      if (result['success'] != true) return;

      final List data = (result['data'] as List?) ?? [];
      final recent = data.take(3).map((item) {
        final map = item as Map<String, dynamic>;
        final dados = map['dadosParaDiagnostico'] as Map<String, dynamic>? ?? {};
        final codigo = (dados['codigoODB2'] ?? '').toString();
        final marca = (dados['marcaVeiculo'] ?? '').toString();
        final modelo = (dados['modeloVeiculo'] ?? '').toString();
        final ano = (dados['anoVeiculo'] ?? '').toString();
        final createdAt = (map['createdAt'] ?? '').toString();
        final conversa = map['conversa'] as Map<String, dynamic>?;

        return {
          'id': map['id']?.toString() ?? map['_id']?.toString(),
          'conversaId': conversa?['id']?.toString() ?? conversa?['_id']?.toString(),
          'rawMap': map,
          'code': codigo.isNotEmpty ? 'Código: $codigo' : 'Código: -',
          'vehicle': '$marca $modelo $ano'.trim().isEmpty
              ? 'Veículo não informado'
              : '$marca $modelo $ano'.trim(),
          'date': _formatDateShort(createdAt),
          'status': _mapStatus(map['status']),
        };
      }).toList();

      if (!mounted) return;
      setState(() {
        _totalDiagnostics = data.length.toString();
        _recentDiagnostics = recent;
      });
    } catch (_) {}
  }

  void _abrirDiagnosticoDoItem(Map<String, dynamic> item) {
    final rawMap = item['rawMap'] as Map<String, dynamic>?;
    if (rawMap != null) {
      Navigator.pushNamed(
        context,
        '/diagnostic-result',
        arguments: rawMap,
      );
    }
  }

  Future<void> _alternarNotificacoes(bool enabled) async {
    if (enabled) {
      final granted = await pushService.solicitarPermissao();
      if (!mounted) return;
      setState(() {
        _notificationsEnabled = granted;
      });
      if (granted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Notificações ativadas com sucesso!'),
            backgroundColor: Color(0xFF2E7D32),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Permissão de notificação negada no navegador/dispositivo.'),
            backgroundColor: AppColors.primaryRed,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } else {
      await pushService.desregistrar();
      if (!mounted) return;
      setState(() {
        _notificationsEnabled = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Notificações desativadas.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _loadUserData();
  }

  Future<void> _aplicarDadosLocaisNaTela() async {
    final name = await AuthStorage.getUserName();
    final email = await AuthStorage.getUserEmail();
    final photo = await AuthStorage.getUserProfilePhoto();
    final role = await AuthStorage.getUserRole();
    final phone = await AuthStorage.getUserPhone();
    final memberSince = await AuthStorage.getUserMemberSince();
    final notifEnabled = await pushService.checarPermissao();

    final photoUrl = ProfilePhotoHelper.resolveUrl(photo);
    final photoBytes =
        photoUrl == null ? ProfilePhotoHelper.decodeBytes(photo) : null;

    if (!mounted) return;
    setState(() {
      _userName = name ?? 'Usuário';
      _userEmail = email ?? '';
      _userRole = role ?? '';
      _userPhone = phone ?? '';
      _memberSince = memberSince ?? '';
      _profilePhotoBytes = photoBytes;
      _profilePhotoUrl = photoUrl;
      _photoLoadFailed = false;
      _notificationsEnabled = notifEnabled;
    });
  }

  Future<void> _sincronizarFotoDoUsuario() async {
    final token = await AuthStorage.getToken();
    final userId = AuthStorage.getUserIdSync();
    if (token == null ||
        token.isEmpty ||
        userId == null ||
        userId.trim().isEmpty) {
      return;
    }

    final email = await AuthStorage.getUserEmail();
    final fullProfile = await AuthService.buscarPerfilCompleto(
      token: token,
      userId: userId,
      email: email,
      tentarListaGeral: false,
    );
    if (fullProfile['success'] != true) return;

    final fullPhoto = (fullProfile['fotoPerfil'] ?? '').toString().trim();
    if (!ProfilePhotoHelper.isRenderable(fullPhoto)) return;

    final currentPhoto = await AuthStorage.getUserProfilePhoto();
    if (currentPhoto != fullPhoto) {
      await AuthStorage.saveUser(profilePhoto: fullPhoto);
      AuthStorage.notificarAtualizacao();
    }
  }

  Future<void> _loadUserData() async {
    await _aplicarDadosLocaisNaTela();
    await AuthStorage.atualizarUsuarioDoServidor();
    if (!mounted) return;
    await _sincronizarFotoDoUsuario();
    if (!mounted) return;
    await _aplicarDadosLocaisNaTela();

    await _loadRecentDiagnostics();
    // Sem await: o card aparece quando os dados chegarem, via
    // ValueListenableBuilder. Segurar aqui atrasaria a tela inteira.
    AssinaturaStore.instancia.carregar();
  }

  Widget _buildProfileAvatar({required double radius}) {
    if (_profilePhotoBytes != null) {
      return CircleAvatar(
        radius: radius,
        backgroundImage: MemoryImage(_profilePhotoBytes!),
      );
    }
    if (!_photoLoadFailed &&
        _profilePhotoUrl != null &&
        _profilePhotoUrl!.isNotEmpty) {
      return ClipOval(
        child: SizedBox(
          width: radius * 2,
          height: radius * 2,
          child: NetworkAvatarImage(
            imageUrl: _profilePhotoUrl!,
            fit: BoxFit.cover,
            fallback: Container(
              color: AppColors.primaryRed,
              alignment: Alignment.center,
              child: Icon(
                Icons.person,
                size: radius * 1.2,
                color: Colors.white,
              ),
            ),
          ),
        ),
      );
    }
    return CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.primaryRed,
      child: Icon(Icons.person, size: radius * 1.2, color: Colors.white),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DesktopLayout(
      currentRoute: '/profile',
      title: 'Perfil',
      showAppBar: !context.isDesktop,
      child: Container(
        color: AppColors.background,
        child: context.isDesktop
            ? _buildDesktopLayout(context)
            : _buildMobileLayout(context),
      ),
    );
  }

  Widget _buildDesktopLayout(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(40),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 300,
            child: Column(
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      children: [
                        _buildProfileAvatar(radius: 80),
                        const SizedBox(height: 24),
                        Text(
                          _userName,
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        if (_userEmail.isNotEmpty)
                          Text(
                            _userEmail,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.textSecondary,
                            ),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            onPressed: () async {
                              final result = await Navigator.pushNamed(
                                context,
                                '/edit-profile',
                              );
                              if (result == true) {
                                await _loadUserData();
                              }
                            },
                            icon: const Icon(Icons.edit, size: 20),
                            label: const Text('Editar Perfil'),
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: () => AuthService.logout(context),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.primaryRed,
                              side: const BorderSide(
                                color: AppColors.primaryRed,
                                width: 2,
                              ),
                            ),
                            icon: const Icon(Icons.logout, size: 20),
                            label: const Text('Sair da Conta'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 24),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Informação da Conta',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _buildInfoCard(
                        icon: Icons.business_center,
                        label: 'Tipo de Conta',
                        value: _formatRole(_userRole),
                        valueColor: AppColors.primaryRed,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: _buildInfoCard(
                        icon: Icons.phone,
                        label: 'Telefone',
                        value: _userPhone.isNotEmpty
                            ? _userPhone
                            : 'Não informado',
                        valueColor: AppColors.primaryRed,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: _buildInfoCard(
                        icon: Icons.assessment,
                        label: 'Total Diagnóstico',
                        value: _totalDiagnostics,
                        valueColor: AppColors.primaryRed,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _buildInfoCard(
                  icon: Icons.calendar_today,
                  label: 'Membro desde',
                  value: _formatMemberSince(_memberSince),
                  valueColor: AppColors.primaryRed,
                ),
                const SizedBox(height: 32),
                const Text(
                  'Assinatura',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 16),
                CardAssinatura(userRole: _userRole),

                
                const SizedBox(height: 32),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Histórico Recente',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        Navigator.pushNamed(context, '/history');
                      },
                      child: const Text('Ver mais'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (_recentDiagnostics.isEmpty)
                  const Text(
                    'Nenhum diagnóstico recente.',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                    ),
                  )
                else
                  ..._recentDiagnostics.map(
                    (item) => DiagnosticItem(
                      code: item['code'] as String,
                      vehicle: item['vehicle'] as String,
                      date: item['date'] as String,
                      status: item['status'] as DiagnosticStatus,
                      onTap: () => _abrirDiagnosticoDoItem(item),
                    ),
                  ),
                const SizedBox(height: 32),
                const Text(
                  'Configurações da Conta',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 16),
                _buildSettingItem(
                  icon: Icons.notifications,
                  title: 'Notificações',
                  trailing: Switch(
                    value: _notificationsEnabled,
                    onChanged: _alternarNotificacoes,
                    activeThumbColor: AppColors.primaryRed,
                  ),
                ),
                _buildSettingItem(
                  icon: Icons.lock,
                  title: 'Alterar Senha',
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.pushNamed(context, '/change-password');
                  },
                ),
                _buildSettingItem(
                  icon: Icons.help,
                  title: 'Ajuda e Suporte',
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _mostrarDialogoAjudaSuporte(context),
                ),
                _buildSettingItem(
                  icon: Icons.info,
                  title: 'Sobre o App',
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _mostrarDialogoSobreApp(context),
                ),
                _buildSettingItem(
                  icon: Icons.delete_forever_outlined,
                  title: 'Excluir minha conta',
                  iconColor: AppColors.primaryRed,
                  textColor: AppColors.primaryRed,
                  trailing: const Icon(
                    Icons.chevron_right,
                    color: AppColors.primaryRed,
                  ),
                  onTap: () => _mostrarDialogoExcluirConta(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileLayout(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.only(top: 5, bottom: 24, left: 24, right: 14),
            decoration: const BoxDecoration(
              color: AppColors.primaryRed,
              borderRadius: BorderRadius.only(
                bottomLeft: Radius.circular(24),
                bottomRight: Radius.circular(24),
              ),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit, color: Colors.white),
                      onPressed: () async {
                        final result = await Navigator.pushNamed(
                          context,
                          '/edit-profile',
                        );
                        if (result == true) {
                          await _loadUserData();
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _buildProfileAvatar(radius: 50),
                const SizedBox(height: 16),
                Text(
                  _userName,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                if (_userEmail.isNotEmpty)
                  Text(
                    _userEmail,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Informação da Conta',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 16),
                _buildInfoCard(
                  icon: Icons.business_center,
                  label: 'Tipo de Conta',
                  value: _formatRole(_userRole),
                  valueColor: AppColors.primaryRed,
                ),
                const SizedBox(height: 12),
                _buildInfoCard(
                  icon: Icons.phone,
                  label: 'Telefone',
                  value: _userPhone.isNotEmpty ? _userPhone : 'Não informado',
                  valueColor: AppColors.primaryRed,
                ),
                const SizedBox(height: 12),
                _buildInfoCard(
                  icon: Icons.assessment,
                  label: 'Total Diagnóstico',
                  value: _totalDiagnostics,
                  valueColor: AppColors.primaryRed,
                ),
                const SizedBox(height: 12),
                _buildInfoCard(
                  icon: Icons.calendar_today,
                  label: 'Membro desde',
                  value: _formatMemberSince(_memberSince),
                  valueColor: AppColors.primaryRed,
                ),
                const SizedBox(height: 24),
                const Text(
                  'Assinatura',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                CardAssinatura(userRole: _userRole),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Histórico Recente',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        Navigator.pushNamed(context, '/history');
                      },
                      child: const Text(
                        'Ver mais',
                        style: TextStyle(
                          fontSize: 14,
                          color: AppColors.primaryRed,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_recentDiagnostics.isEmpty)
                  const Text(
                    'Nenhum diagnóstico recente.',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                    ),
                  )
                else
                  ..._recentDiagnostics.map(
                    (item) => DiagnosticItem(
                      code: item['code'] as String,
                      vehicle: item['vehicle'] as String,
                      date: item['date'] as String,
                      status: item['status'] as DiagnosticStatus,
                      onTap: () => _abrirDiagnosticoDoItem(item),
                    ),
                  ),
                const SizedBox(height: 24),
                const Text(
                  'Configurações da Conta',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 16),
                _buildSettingItem(
                  icon: Icons.notifications,
                  title: 'Notificações',
                  trailing: Switch(
                    value: _notificationsEnabled,
                    onChanged: _alternarNotificacoes,
                    activeThumbColor: AppColors.primaryRed,
                  ),
                ),
                _buildSettingItem(
                  icon: Icons.lock,
                  title: 'Alterar Senha',
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.pushNamed(context, '/change-password');
                  },
                ),
                _buildSettingItem(
                  icon: Icons.help,
                  title: 'Ajuda e Suporte',
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _mostrarDialogoAjudaSuporte(context),
                ),
                _buildSettingItem(
                  icon: Icons.info,
                  title: 'Sobre o App',
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _mostrarDialogoSobreApp(context),
                ),
                _buildSettingItem(
                  icon: Icons.delete_forever_outlined,
                  title: 'Excluir minha conta',
                  iconColor: AppColors.primaryRed,
                  textColor: AppColors.primaryRed,
                  trailing: const Icon(
                    Icons.chevron_right,
                    color: AppColors.primaryRed,
                  ),
                  onTap: () => _mostrarDialogoExcluirConta(context),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: () => AuthService.logout(context),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primaryRed,
                      side: const BorderSide(
                        color: AppColors.primaryRed,
                        width: 2,
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Sair da Conta',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoCard({
    required IconData icon,
    required String label,
    required String value,
    required Color valueColor,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(icon, color: AppColors.textSecondary),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 14,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            Text(
              value,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: valueColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSettingItem({
    required IconData icon,
    required String title,
    required Widget trailing,
    VoidCallback? onTap,
    Color? iconColor,
    Color? textColor,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: Icon(icon, color: iconColor ?? AppColors.textPrimary),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 15,
            color: textColor ?? AppColors.textPrimary,
            fontWeight: textColor != null ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
        trailing: trailing,
        onTap: onTap,
      ),
    );
  }

  void _limparCacheTelaPerfil() {
    if (!mounted) return;
    setState(() {
      _userName = '';
      _userEmail = '';
      _userRole = '';
      _userPhone = '';
      _memberSince = '';
      _totalDiagnostics = '--';
      _recentDiagnostics = [];
      _profilePhotoBytes = null;
      _profilePhotoUrl = null;
    });
  }

  void _mostrarDialogoExcluirConta(BuildContext context) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _ExcluirContaDialog(
        onContaExcluida: () {
          _limparCacheTelaPerfil();
          if (mounted) {
            Navigator.of(context).pushNamedAndRemoveUntil(
              '/login',
              (route) => false,
            );
          }
          scaffoldMessengerKey.currentState?.clearSnackBars();
          scaffoldMessengerKey.currentState?.showSnackBar(
            const SnackBar(
              content: Text('Sua conta foi excluída permanentemente.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        },
        onSessaoEncerrada: (mensagem) {
          _limparCacheTelaPerfil();
          if (mounted) {
            Navigator.of(context).pushNamedAndRemoveUntil(
              '/login',
              (route) => false,
              arguments: {'mensagemErro': mensagem},
            );
          }
        },
      ),
    );
  }

  void _mostrarDialogoAjudaSuporte(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.85,
          ),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.primaryRed.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.help_outline, color: AppColors.primaryRed, size: 24),
                  ),
                  const SizedBox(width: 12),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ajuda & Suporte Técnico',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                      ),
                      Text(
                        'Tire suas dúvidas ou fale com nossa equipe',
                        style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Perguntas Frequentes (FAQ)',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                      ),
                      const SizedBox(height: 10),
                      _buildFaqItem(
                        pergunta: 'Como solicitar um diagnóstico via IA?',
                        resposta: 'Acesse a aba "Diagnóstico Inteligente" na tela inicial, informe o código OBD2, os dados do veículo e os sintomas. A inteligência artificial irá gerar a análise em instantes.',
                      ),
                      _buildFaqItem(
                        pergunta: 'Como funciona o Suporte a Esquema Elétrico?',
                        resposta: 'Nossos clientes e oficinas parceiras podem solicitar diagramas elétricos automotivos pelo menu "Suporte a Esquema Elétrico". Nossos especialistas analisam e disponibilizam o diagrama no chat.',
                      ),
                      _buildFaqItem(
                        pergunta: 'Como falar com um assistente ou mecânico?',
                        resposta: 'Após realizar um diagnóstico ou solicitar um esquema elétrico, o chamado fica aberto e nossa equipe técnica assume o atendimento via chat para tirar todas as dúvidas.',
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Canais de Contato',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.email_outlined, size: 20, color: AppColors.primaryRed),
                                SizedBox(width: 12),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('E-mail de Suporte', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                                    Text('suporte@autexcorp.com', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.textPrimary)),
                                  ],
                                ),
                              ],
                            ),
                            const Divider(height: 24),
                            const Row(
                              children: [
                                Icon(Icons.access_time, size: 20, color: AppColors.primaryRed),
                                SizedBox(width: 12),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Horário de Atendimento', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                                    Text('Seg. a Sex. 08h às 18h | Sáb. 08h às 12h', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryRed,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Fechar', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _mostrarDialogoSobreApp(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) {
        return Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 480),
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 72,
                  height: 72,
                  padding: const EdgeInsets.all(12),
                  decoration: const BoxDecoration(
                    color: AppColors.lightRed,
                    shape: BoxShape.circle,
                  ),
                  child: Image.asset('lib/assets/Logo Autex.png', fit: BoxFit.contain),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Autex',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.primaryRed.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'Versão 1.5.0 (Build 2026.1)',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppColors.primaryRed),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'O Autex é a plataforma completa para diagnósticos veiculares inteligentes, integração de inteligência artificial com códigos OBD2 e solicitação de esquemas elétricos automotivos.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.4),
                ),
                const SizedBox(height: 20),
                const Divider(),
                const SizedBox(height: 12),
                _buildSobreRecurso(Icons.psychology_outlined, 'IA de Diagnóstico OBD2 Avançada'),
                _buildSobreRecurso(Icons.electrical_services_outlined, 'Diagramas e Esquemas Elétricos'),
                _buildSobreRecurso(Icons.support_agent_outlined, 'Suporte Técnico em Tempo Real'),
                const SizedBox(height: 20),
                const Text(
                  '© 2026 Autex. Todos os direitos reservados.',
                  style: TextStyle(fontSize: 11, color: AppColors.textLight),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(context),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryRed,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('OK', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildFaqItem({required String pergunta, required String resposta}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: ExpansionTile(
        title: Text(
          pergunta,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: Text(
              resposta,
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSobreRecurso(IconData icon, String texto) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppColors.primaryRed),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              texto,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExcluirContaDialog extends StatefulWidget {
  final VoidCallback onContaExcluida;
  final void Function(String mensagem) onSessaoEncerrada;

  const _ExcluirContaDialog({
    required this.onContaExcluida,
    required this.onSessaoEncerrada,
  });

  @override
  State<_ExcluirContaDialog> createState() => _ExcluirContaDialogState();
}

class _ExcluirContaDialogState extends State<_ExcluirContaDialog> {
  final TextEditingController _senhaController = TextEditingController();
  bool _obscurePassword = true;
  bool _isSubmitting = false;
  String? _errorMessage;

  bool get _senhaPreenchida => _senhaController.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _senhaController.addListener(_onSenhaChanged);
  }

  void _onSenhaChanged() {
    if (!mounted) return;
    setState(() {
      if (_errorMessage != null && _senhaController.text.isNotEmpty) {
        _errorMessage = null;
      }
    });
  }

  @override
  void dispose() {
    _senhaController.removeListener(_onSenhaChanged);
    _senhaController.clear();
    _senhaController.dispose();
    super.dispose();
  }

  Future<void> _confirmarExclusao() async {
    if (_isSubmitting || !_senhaPreenchida) return;

    final senha = _senhaController.text;
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    final result = await AuthService.excluirConta(senha: senha);

    if (!mounted) return;

    if (result['success'] == true) {
      _senhaController.clear();
      widget.onContaExcluida();
      return;
    }

    if (result['sessaoInvalida'] == true) {
      _senhaController.clear();
      final msg = (result['message'] ??
              'Sua sessão foi encerrada. Faça login novamente.')
          .toString();
      widget.onSessaoEncerrada(msg);
      return;
    }

    final statusCode = result['statusCode'] as int? ?? 0;
    if (statusCode == 400 || statusCode == 401) {
      _senhaController.clear();
    }

    setState(() {
      _isSubmitting = false;
      _errorMessage = (result['message'] ??
              'Não foi possível concluir a exclusão da conta. Tente novamente.')
          .toString();
    });
  }

  @override
  Widget build(BuildContext context) {
    final podeConfirmar = _senhaPreenchida && !_isSubmitting;

    return PopScope(
      canPop: !_isSubmitting,
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.primaryRed.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.warning_amber_rounded,
                        color: AppColors.primaryRed,
                        size: 26,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Excluir minha conta?',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.primaryRed.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: AppColors.primaryRed.withValues(alpha: 0.25),
                    ),
                  ),
                  child: const Text(
                    'Essa ação é permanente. Seus dados pessoais, diagnósticos, conversas, tokens de dispositivo e assinaturas serão removidos/cancelados. A empresa, quando existente, não é apagada automaticamente.',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.textPrimary,
                      height: 1.45,
                    ),
                  ),
                ),
                if (AssinaturaStore.instancia.atual?.isApple == true) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF9A825).withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFFF9A825).withValues(alpha: 0.4),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Excluir a conta não cancela a assinatura da Apple. Cancele-a nos Ajustes do iPhone para não continuar sendo cobrado.',
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.textPrimary,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: () async {
                            final uri = Uri.parse(
                              AppleIapService.urlGerenciarAssinaturaApple,
                            );
                            if (await canLaunchUrl(uri)) {
                              await launchUrl(
                                uri,
                                mode: LaunchMode.externalApplication,
                              );
                            }
                          },
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, 32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(
                            Icons.open_in_new,
                            size: 16,
                            color: AppColors.primaryRed,
                          ),
                          label: const Text(
                            'Gerenciar assinatura na Apple',
                            style: TextStyle(
                              color: AppColors.primaryRed,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                const Text(
                  'Digite sua senha para confirmar.',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _senhaController,
                  enabled: !_isSubmitting,
                  obscureText: _obscurePassword,
                  enableSuggestions: false,
                  autocorrect: false,
                  autofillHints: null,
                  onSubmitted: (_) {
                    if (podeConfirmar) _confirmarExclusao();
                  },
                  decoration: InputDecoration(
                    hintText: 'Senha atual',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      onPressed: _isSubmitting
                          ? null
                          : () {
                              setState(
                                () => _obscurePassword = !_obscurePassword,
                              );
                            },
                    ),
                  ),
                ),
                if (_errorMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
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
                ],
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _isSubmitting
                            ? null
                            : () {
                                _senhaController.clear();
                                Navigator.of(context).pop();
                              },
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text('Cancelar'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: podeConfirmar ? _confirmarExclusao : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primaryRed,
                          disabledBackgroundColor:
                              AppColors.primaryRed.withValues(alpha: 0.35),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: _isSubmitting
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text(
                                'Excluir conta',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                ),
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
    );
  }
}