import 'package:autex/services/logger_service.dart';
import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:typed_data';
import '../theme/app_colors.dart';
import '../services/auth_storage.dart';
import '../services/auth_service.dart';
import '../services/api_config.dart';
import '../services/chat_read_tracker.dart';
import '../services/socket_service.dart';
import 'network_avatar_image.dart';
import '../services/payment/recursos.dart';
import '../widgets/recurso_visivel.dart';

class AppSidebar extends StatefulWidget {
  final String currentRoute;

  const AppSidebar({super.key, required this.currentRoute});

  @override
  State<AppSidebar> createState() => _AppSidebarState();
}

class _AppSidebarState extends State<AppSidebar> {
  String _userName = '';
  String _userEmail = '';
  String _userRole = '';
  bool _isEmpresaAdmin = false;
  Uint8List? _profilePhotoBytes;
  String? _profilePhotoUrl;
  bool _photoLoadFailed = false;

  bool get _isAdminOrAssistente {
    final role = _userRole.trim().toUpperCase();
    return role == 'ADMIN' || role == 'ASSISTENTE';
  }

  bool get _isEmpresa {
    final role = _userRole.trim().toUpperCase();
    return role == 'ADMIN_EMPRESA' || role == 'FUNCIONARIO_EMPRESA' || role == 'EMPRESA_ADMIN';
  }

  bool get _deveExibirAtendimentos {
    final role = _userRole.trim().toUpperCase();
    if (role == 'ASSISTENTE') return true;
    if (role == 'ADMIN') return ChatReadTracker.temMeusAtendimentos;
    return false;
  }

  Uint8List? _decodePhotoBytes(String rawPhoto) {
    try {
      final normalized = rawPhoto.trim();
      if (normalized.isEmpty) return null;

      final commaIndex = normalized.indexOf(',');
      final base64Part = normalized.startsWith('data:image') && commaIndex > -1
          ? normalized.substring(commaIndex + 1)
          : normalized;

      return base64Decode(base64Part);
    } catch (_) {
      return null;
    }
  }

  String? _resolvePhotoUrl(String rawPhoto) {
    final normalized = rawPhoto.trim();
    if (normalized.isEmpty) return null;
    final lower = normalized.toLowerCase();

    final looksLikeImageFile =
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp');

    if (normalized.startsWith('http://') || normalized.startsWith('https://')) {
      return normalized;
    }

    final looksRelativePath =
        normalized.startsWith('/') ||
        normalized.startsWith('uploads/') ||
        normalized.startsWith('images/') ||
        normalized.startsWith('storage/') ||
        normalized.contains('/uploads/') ||
        normalized.contains('/images/');

    if (looksLikeImageFile && !normalized.contains('/')) {
      return '${ApiConfig.baseUrl}/uploads/$normalized';
    }

    if (!looksRelativePath) return null;
    if (normalized.startsWith('/')) {
      return '${ApiConfig.baseUrl}$normalized';
    }

    return '${ApiConfig.baseUrl}/$normalized';
  }

  Widget _buildAvatar() {
    if (_profilePhotoBytes != null) {
      return CircleAvatar(
        radius: 20,
        backgroundImage: MemoryImage(_profilePhotoBytes!),
      );
    }
    if (!_photoLoadFailed &&
        _profilePhotoUrl != null &&
        _profilePhotoUrl!.isNotEmpty) {
      return ClipOval(
        child: SizedBox(
          width: 40,
          height: 40,
          child: NetworkAvatarImage(
            imageUrl: _profilePhotoUrl!,
            fit: BoxFit.cover,
            fallback: Container(
              color: AppColors.primaryRed,
              alignment: Alignment.center,
              child: const Icon(Icons.person, color: Colors.white, size: 24),
            ),
          ),
        ),
      );
    }
    return const CircleAvatar(
      radius: 20,
      backgroundColor: AppColors.primaryRed,
      child: Icon(Icons.person, color: Colors.white, size: 24),
    );
  }

  @override
  void initState() {
    super.initState();
    _loadUserData();
    AuthStorage.usuarioAtualizadoNotifier.addListener(_loadUserData);

    socketService.onNovoChamado = (data) {
      final conversaId = data['conversaId']?.toString();
      final tipo = data['tipo']?.toString();
      if (conversaId != null) {
        if (tipo != null) ChatReadTracker.registrarTipo(conversaId, tipo);
        ChatReadTracker.incrementar(conversaId);
      }
    };
    socketService.onChamadoDisponivel = (data) {
      final conversaId = data['conversaId']?.toString();
      final tipo = data['tipo']?.toString();
      if (conversaId != null) {
        if (tipo != null) ChatReadTracker.registrarTipo(conversaId, tipo);
        ChatReadTracker.incrementar(conversaId);
      }
    };
  }

  @override
  void dispose() {
    AuthStorage.usuarioAtualizadoNotifier.removeListener(_loadUserData);
    // limpa os callbacks pra não vazar depois que a sidebar for desmontada
    if (socketService.onNovoChamado != null) socketService.onNovoChamado = null;
    if (socketService.onChamadoDisponivel != null) socketService.onChamadoDisponivel = null;
    super.dispose();
  }


  Future<void> _loadUserData() async {
    final name = await AuthStorage.getUserName();
    final email = await AuthStorage.getUserEmail();
    final photo = await AuthStorage.getUserProfilePhoto();
    final role = await AuthStorage.getUserRole();
    final isEmpAdmin = await AuthStorage.isEmpresaAdmin();

    Uint8List? photoBytes;
    String? photoUrl;
    if (photo != null && photo.trim().isNotEmpty) {
      final normalized = photo.trim();
      photoUrl = _resolvePhotoUrl(normalized);
      photoBytes = photoUrl == null ? _decodePhotoBytes(normalized) : null;
    }

    if (mounted) {
      loggerService.i('DEBUG APP_SIDEBAR: name="$name", role="$role", isEmpAdmin=$isEmpAdmin');
      setState(() {
        _userName = name ?? 'Usuário';
        _userEmail = email ?? '';
        _userRole = role ?? '';
        _isEmpresaAdmin = isEmpAdmin;
        _profilePhotoBytes = photoBytes;
        _profilePhotoUrl = photoUrl;
        _photoLoadFailed = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 250,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(right: BorderSide(color: AppColors.divider, width: 1)),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Image.asset(
                'lib/assets/Logo Autex.png',
                width: 150,
                fit: BoxFit.contain,
              ),
            ),
          ),
          const Divider(height: 1),
          const SizedBox(height: 16),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                _buildNavItem(
                  context,
                  icon: Icons.home_outlined,
                  activeIcon: Icons.home,
                  label: 'Home',
                  route: '/home',
                ),
                _buildNavItem(
                  context,
                  icon: Icons.analytics_outlined,
                  activeIcon: Icons.analytics,
                  label: 'Diagnóstico',
                  route: '/diagnostic',
                ),
                if (!_isAdminOrAssistente)
                  if (_isEmpresa)
                    _buildNavItem(
                      context,
                      icon: Icons.electrical_services_outlined,
                      activeIcon: Icons.electrical_services,
                      label: 'Esquema Elétrico',
                      route: '/minhas-solicitacoes',
                    )
                  else
                    RecursoVisivel(
                      recurso: Recursos.esquemaEletrico,
                      child: _buildNavItem(
                        context,
                        icon: Icons.electrical_services_outlined,
                        activeIcon: Icons.electrical_services,
                        label: 'Esquema Elétrico',
                        route: '/minhas-solicitacoes',
                      ),
                    ),
                if (widget.currentRoute == '/chat')
                  _buildNavItem(
                    context,
                    icon: Icons.chat_outlined,
                    activeIcon: Icons.chat,
                    label: 'Chat',
                    route: '/chat',
                  ),
                if (_deveExibirAtendimentos)
                  ValueListenableBuilder<int>(
                    valueListenable: ChatReadTracker.notifier,
                    builder: (context, _, __) {
                      final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
                      final tipoArg = args?['tipo']?.toString();
                      final isHistory = widget.currentRoute == '/chat-history';
                      final isDiagAtendimento = isHistory && tipoArg != 'ESQUEMA_ELETRICO';
                      final isEsqAtendimento = isHistory && tipoArg == 'ESQUEMA_ELETRICO';

                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                           _buildNavItem(
                            context,
                            icon: Icons.support_agent_outlined,
                            activeIcon: Icons.support_agent,
                            label: 'Atend. Diagnósticos',
                            route: '/chat-history',
                            arguments: const {'tipo': 'DIAGNOSTICO'},
                            isSelected: isDiagAtendimento,
                            badge: ChatReadTracker.totalDiagnosticoUnread,
                          ),
                          _buildNavItem(
                            context,
                            icon: Icons.electrical_services_outlined,
                            activeIcon: Icons.electrical_services,
                            label: 'Atend. Esquemas',
                            route: '/chat-history',
                            arguments: const {'tipo': 'ESQUEMA_ELETRICO'},
                            isSelected: isEsqAtendimento,
                            badge: ChatReadTracker.totalEsquemaUnread,
                          ),
                        ],
                      );
                    },
                  ),
                  if (_isEmpresaAdmin || _userRole.trim().toUpperCase() == 'ADMIN_EMPRESA')
                  _buildNavItem(
                    context,
                    icon: Icons.business_outlined,
                    activeIcon: Icons.business,
                    label: 'Empresa',
                    route: '/empresa/funcionarios',
                  ),
                if (_userRole.trim().toUpperCase() == 'ADMIN')
                  _buildNavItem(
                    context,
                    icon: Icons.manage_accounts_outlined,
                    activeIcon: Icons.manage_accounts,
                    label: 'Gestão do Sistema',
                    route: '/admin/users',
                  ),
                _buildNavItem(
                  context,
                  icon: Icons.history_outlined,
                  activeIcon: Icons.history,
                  label: 'Histórico',
                  route: '/history',
                ),
                if (_userRole.trim().toUpperCase() != 'FUNCIONARIO_EMPRESA')
                  _buildNavItem(
                    context,
                    icon: Icons.description_outlined,
                    activeIcon: Icons.description,
                    label: 'Planos',
                    route: '/plans',
                  ),
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 16),
                _buildNavItem(
                  context,
                  icon: Icons.person_outline,
                  activeIcon: Icons.person,
                  label: 'Perfil',
                  route: '/profile',
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Container(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                _buildAvatar(),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _userName.isNotEmpty ? _userName : 'Usuário',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (_userEmail.isNotEmpty)
                        Text(
                          _userEmail,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.logout, size: 20),
                  color: AppColors.textSecondary,
                  onPressed: () => AuthService.logout(context),
                  tooltip: 'Sair',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNavItem(
    BuildContext context, {
    required IconData icon,
    required IconData activeIcon,
    required String label,
    required String route,
    Object? arguments,
    bool? isSelected,
    int badge = 0,
  }) {
    final active = isSelected ?? (widget.currentRoute == route);

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            if (!active) {
              Navigator.pushReplacementNamed(context, route, arguments: arguments);
            }
          },
          borderRadius: BorderRadius.circular(8),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              color: active ? AppColors.lightRed : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(
                  active ? activeIcon : icon,
                  size: 22,
                  color: active
                      ? AppColors.primaryRed
                      : AppColors.textSecondary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: active
                          ? FontWeight.w600
                          : FontWeight.normal,
                      color: active
                          ? AppColors.primaryRed
                          : AppColors.textPrimary,
                    ),
                  ),
                ),
                if (badge > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.primaryRed,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$badge',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}