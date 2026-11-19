import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:autex/services/auth_storage.dart';
import 'package:autex/utils/profile_photo_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ProfilePhotoHelper', () {
    test('rejeita referencia blob nao resolvida como URL ou base64', () {
      const blobRef =
          'usuarios/perfil/2026-11-18/655d0353-1c02-4135-a2b8-a083fd271237.jpg';
      expect(ProfilePhotoHelper.resolveUrl(blobRef), isNull);
      expect(ProfilePhotoHelper.decodeBytes(blobRef), isNull);
      expect(ProfilePhotoHelper.isRenderable(blobRef), isFalse);
    });

    test('aceita URL HTTPS assinada e caminhos relativos servidos pela API', () {
      const sasUrl =
          'https://autex.blob.core.windows.net/midias/usuarios/perfil/foto.jpg?sv=2024';
      expect(ProfilePhotoHelper.resolveUrl(sasUrl), equals(sasUrl));
      expect(ProfilePhotoHelper.isRenderable(sasUrl), isTrue);

      expect(
        ProfilePhotoHelper.resolveUrl('/uploads/foto.jpg'),
        endsWith('/uploads/foto.jpg'),
      );
      expect(ProfilePhotoHelper.isRenderable('/uploads/foto.jpg'), isTrue);
      expect(ProfilePhotoHelper.isRenderable('foto.png'), isTrue);
    });

    test('aceita base64 de imagem real e rejeita strings curtas invalidas', () {
      final fakeBytes = Uint8List.fromList(List.generate(32, (i) => i));
      final base64Img = base64Encode(fakeBytes);
      expect(ProfilePhotoHelper.isRenderable(base64Img), isTrue);
      expect(
        ProfilePhotoHelper.isRenderable('data:image/jpeg;base64,$base64Img'),
        isTrue,
      );
      expect(ProfilePhotoHelper.isRenderable('null'), isFalse);
      expect(ProfilePhotoHelper.isRenderable('none'), isFalse);
      expect(ProfilePhotoHelper.isRenderable(''), isFalse);
    });
  });

  group('AuthStorage foto de perfil', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await AuthStorage.init();
      await AuthStorage.clear();
    });

    test('salvarDadosDoMeParaTeste nao sobrescreve foto propria com blob path do /auth/me', () async {
      const fotoPropria =
          'https://autex.blob.core.windows.net/midias/usuarios/perfil/foto-sas.jpg?sv=2024';
      await AuthStorage.saveUser(
        id: '8d054ee8-bf22-46e9-b378-53e28f808229',
        name: 'roger assistente',
        email: 'roger.assistente@v8chips.com',
        profilePhoto: fotoPropria,
      );

      await AuthStorage.salvarDadosDoMeParaTeste({
        'id': '8d054ee8-bf22-46e9-b378-53e28f808229',
        'nome': 'roger',
        'sobrenome': 'assistente',
        'email': 'roger.assistente@v8chips.com',
        'funcao': 'ASSISTENTE',
        'telefone': '000000000',
        'fotoPerfil':
            'usuarios/perfil/2026-11-18/655d0353-1c02-4135-a2b8-a083fd271237.jpg',
        'fotoPerfilRef':
            'usuarios/perfil/2026-11-18/655d0353-1c02-4135-a2b8-a083fd271237.jpg',
        'createdAt': '2026-09-12T20:26:49.800Z',
        'empresaId': '467d58a2-0809-4b80-bf71-1ee681b07180',
        'empresaStatus': 'ATIVA',
        'plano': {'planoChave': null},
      });

      expect(await AuthStorage.getUserProfilePhoto(), equals(fotoPropria));
      expect(await AuthStorage.getUserName(), equals('roger assistente'));
      expect(await AuthStorage.getUserPhone(), equals('000000000'));
    });

    test('salvarDadosDoMeParaTeste nao apaga foto propria se /auth/me retornar fotoPerfil null', () async {
      const fotoPropria =
          'https://autex.blob.core.windows.net/midias/usuarios/perfil/foto-sas.jpg?sv=2024';
      await AuthStorage.saveUser(profilePhoto: fotoPropria);

      await AuthStorage.salvarDadosDoMeParaTeste({
        'id': '123',
        'nome': 'Teste',
        'email': 'teste@v8chips.com',
        'funcao': 'CLIENTE',
        'fotoPerfil': null,
      });

      expect(await AuthStorage.getUserProfilePhoto(), equals(fotoPropria));
    });

    test('saveUser ignora tentativa de salvar blob path nao exibivel e init limpa lixo legado', () async {
      SharedPreferences.setMockInitialValues({
        'user_profile_photo':
            'usuarios/perfil/2026-11-18/655d0353-1c02-4135-a2b8-a083fd271237.jpg',
      });
      await AuthStorage.init();
      expect(await AuthStorage.getUserProfilePhoto(), isNull);

      const fotoValida =
          'https://autex.blob.core.windows.net/midias/usuarios/perfil/foto.jpg?sv=1';
      await AuthStorage.saveUser(profilePhoto: fotoValida);
      await AuthStorage.saveUser(
        profilePhoto:
            'usuarios/perfil/2026-11-18/655d0353-1c02-4135-a2b8-a083fd271237.jpg',
      );
      expect(await AuthStorage.getUserProfilePhoto(), equals(fotoValida));
    });
  });
}
