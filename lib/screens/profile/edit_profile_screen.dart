import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'dart:convert';
import '../../theme/app_colors.dart';
import '../../layouts/desktop_layout.dart';
import '../../utils/responsive.dart';
import '../../utils/api_error_helper.dart';
import '../../services/auth_storage.dart';
import '../../services/auth_service.dart';
import '../../services/api_config.dart';
import '../../services/logger_service.dart';
import '../../widgets_defaults/network_avatar_image.dart';

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nomeController = TextEditingController();
  final _sobrenomeController = TextEditingController();
  final _telefoneController = TextEditingController();

  Uint8List? _newProfilePhotoBytes;
  String? _newProfilePhotoPath;
  Uint8List? _currentProfilePhotoBytes;
  String? _currentProfilePhotoUrl;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _loadUserData();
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

  Future<void> _loadUserData() async {
    final nome = await AuthStorage.getUserName() ?? '';
    final phone = await AuthStorage.getUserPhone() ?? '';
    final photo = await AuthStorage.getUserProfilePhoto();

    // Dividir nome em nome e sobrenome
    final parts = nome.split(' ');
    final firstName = parts.isNotEmpty ? parts[0] : '';
    final lastName = parts.length > 1 ? parts.skip(1).join(' ') : '';

    Uint8List? photoBytes;
    String? photoUrl;
    if (photo != null && photo.trim().isNotEmpty) {
      final normalized = photo.trim();
      photoUrl = _resolvePhotoUrl(normalized);
      photoBytes = photoUrl == null ? _decodePhotoBytes(normalized) : null;
    }

    if (mounted) {
      setState(() {
        _nomeController.text = firstName;
        _sobrenomeController.text = lastName;
        _telefoneController.text = phone;
        _currentProfilePhotoBytes = photoBytes;
        _currentProfilePhotoUrl = photoUrl;
      });
    }
  }

  static const int _maxFotoSize = 10 * 1024 * 1024; // 10 MB

  Future<void> _pickProfilePhoto() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
        withData: true,
      );

      if (result != null && result.files.isNotEmpty) {
        final pickedFile = result.files.first;
        if (pickedFile.size > _maxFotoSize) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Arquivo muito grande. Máximo 10MB.'),
              ),
            );
          }
          return;
        }

        Uint8List? bytes = pickedFile.bytes;
        if (bytes == null && pickedFile.path != null) {
          final file = File(pickedFile.path!);
          if (await file.exists()) {
            bytes = await file.readAsBytes();
          }
        }

        if (bytes != null) {
          if (bytes.length > _maxFotoSize) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Arquivo muito grande. Máximo 10MB.'),
                ),
              );
            }
            return;
          }

          // Comprimir imagem nativamente sem travar a UI thread
          Uint8List compressedBytes = bytes;
          if (!kIsWeb) {
            try {
              compressedBytes = await FlutterImageCompress.compressWithList(
                bytes,
                minWidth: 512,
                minHeight: 512,
                quality: 80,
                format: CompressFormat.jpeg,
              );
            } catch (_) {
              compressedBytes = bytes;
            }
          }

          if (mounted) {
            setState(() {
              _newProfilePhotoBytes = compressedBytes;
              _newProfilePhotoPath = pickedFile.name;
            });
          }
        }
      }
    } catch (e) {
      loggerService.e('Erro ao selecionar foto: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível processar a foto selecionada.'),
          ),
        );
      }
    }
  }

  Future<void> _atualizarPerfil() async {
    if (!_formKey.currentState!.validate()) return;

    final token = await AuthStorage.getToken();
    if (token == null || token.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sessão expirada. Faça login novamente.')),
        );
      }
      return;
    }

    setState(() => _isLoading = true);

    try {
      final result = await AuthService.atualizarPerfil(
        token: token,
        nome: _nomeController.text.trim(),
        sobrenome: _sobrenomeController.text.trim(),
        telefone: _telefoneController.text.trim(),
        fotoPerfilArquivoBytes: _newProfilePhotoBytes,
        fotoPerfilArquivoNome: _newProfilePhotoPath,
      );

      if (mounted) {
        if (result['success'] == true) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Perfil atualizado com sucesso!')),
          );
          Navigator.pop(context, true);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                result['message'] ?? 'Erro ao atualizar perfil',
              ),
            ),
          );
        }
      }
    } catch (e) {
      loggerService.e('Erro ao atualizar perfil: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ApiErrorHelper.formatarErroRede(e))),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  void dispose() {
    _nomeController.dispose();
    _sobrenomeController.dispose();
    _telefoneController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DesktopLayout(
      currentRoute: '/edit-profile',
      title: 'Editar Perfil',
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
      padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 32),
      child: Center(
        child: SizedBox(
          width: 600,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(40),
              child: _buildFormContent(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMobileLayout(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            decoration: const BoxDecoration(
              color: AppColors.primaryRed,
              borderRadius: BorderRadius.only(
                bottomLeft: Radius.circular(24),
                bottomRight: Radius.circular(24),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                  onPressed: () => Navigator.pop(context),
                ),
                const Text(
                  'Editar Perfil',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: _buildFormContent(context),
          ),
        ],
      ),
    );
  }

  Widget _buildAvatar() {
    if (_newProfilePhotoBytes != null) {
      return Stack(
        children: [
          CircleAvatar(
            radius: 60,
            backgroundImage: MemoryImage(_newProfilePhotoBytes!),
          ),
          Positioned(
            bottom: 0,
            right: 0,
            child: GestureDetector(
              onTap: () {
                setState(() {
                  _newProfilePhotoBytes = null;
                  _newProfilePhotoPath = null;
                });
              },
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: const BoxDecoration(
                  color: AppColors.primaryRed,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.close,
                  color: Colors.white,
                  size: 16,
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (_currentProfilePhotoBytes != null) {
      return CircleAvatar(
        radius: 60,
        backgroundImage: MemoryImage(_currentProfilePhotoBytes!),
      );
    }

    if (_currentProfilePhotoUrl != null && _currentProfilePhotoUrl!.isNotEmpty) {
      return ClipOval(
        child: SizedBox(
          width: 120,
          height: 120,
          child: NetworkAvatarImage(
            imageUrl: _currentProfilePhotoUrl!,
            fit: BoxFit.cover,
            fallback: Container(
              width: 120,
              height: 120,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.primaryRed.withOpacity(0.1),
                border: Border.all(
                  color: AppColors.primaryRed,
                  width: 2,
                ),
              ),
              child: const Icon(
                Icons.person,
                size: 60,
                color: AppColors.primaryRed,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      width: 120,
      height: 120,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.primaryRed.withOpacity(0.1),
        border: Border.all(
          color: AppColors.primaryRed,
          width: 2,
        ),
      ),
      child: const Icon(
        Icons.person,
        size: 60,
        color: AppColors.primaryRed,
      ),
    );
  }

  Widget _buildFormContent(BuildContext context) {
    final hasPhoto = _newProfilePhotoBytes != null ||
        _currentProfilePhotoBytes != null ||
        (_currentProfilePhotoUrl != null && _currentProfilePhotoUrl!.isNotEmpty);

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Foto de Perfil',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 16),
          Center(
            child: Column(
              children: [
                _buildAvatar(),
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  onPressed: _isLoading ? null : _pickProfilePhoto,
                  icon: const Icon(Icons.image),
                  label: Text(hasPhoto ? 'Alterar Foto' : 'Selecionar Foto'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 32),
          const Text(
            'Informações Pessoais',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _nomeController,
            enabled: !_isLoading,
            decoration: InputDecoration(
              labelText: 'Nome',
              hintText: 'Seu nome',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              prefixIcon: const Icon(Icons.person),
            ),
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return 'Nome é obrigatório';
              }
              return null;
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _sobrenomeController,
            enabled: !_isLoading,
            decoration: InputDecoration(
              labelText: 'Sobrenome',
              hintText: 'Seu sobrenome',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              prefixIcon: const Icon(Icons.person),
            ),
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return 'Sobrenome é obrigatório';
              }
              return null;
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _telefoneController,
            enabled: !_isLoading,
            decoration: InputDecoration(
              labelText: 'Telefone',
              hintText: '(XX) XXXXX-XXXX',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              prefixIcon: const Icon(Icons.phone),
            ),
            keyboardType: TextInputType.phone,
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return 'Telefone é obrigatório';
              }
              return null;
            },
          ),
          const SizedBox(height: 32),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _isLoading ? null : () => Navigator.pop(context),
                  child: const Text('Cancelar'),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: ElevatedButton(
                  onPressed: _isLoading ? null : _atualizarPerfil,
                  child: _isLoading
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor:
                                AlwaysStoppedAnimation<Color>(Colors.white),
                          ),
                        )
                      : const Text('Salvar Alterações'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
