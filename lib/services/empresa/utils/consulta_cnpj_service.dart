import 'dart:convert';

import 'package:autex/services/empresa/utils/cnpj_validator.dart';
import 'package:http/http.dart' as http;

/// Dados públicos de um CNPJ, usados só para PRÉ-PREENCHER o formulário.
/// O usuário sempre pode editar, e o backend continua sendo a fonte da verdade.
class DadosCnpj {
  final String? razaoSocial;
  final String? nomeFantasia;
  final String? email;
  final String? telefone;
  final String? cep;
  final String? logradouro;
  final String? numero;
  final String? complemento;
  final String? bairro;
  final String? cidade;
  final String? uf;
  final String? situacao;

  const DadosCnpj({
    this.razaoSocial,
    this.nomeFantasia,
    this.email,
    this.telefone,
    this.cep,
    this.logradouro,
    this.numero,
    this.complemento,
    this.bairro,
    this.cidade,
    this.uf,
    this.situacao,
  });

  bool get ativa => situacao == null || situacao!.toUpperCase() == 'ATIVA';
}

/// Consulta pública via BrasilAPI. Qualquer falha (rede, timeout, CNPJ não
/// encontrado, CNPJ alfanumérico ainda não suportado) devolve `null` e o
/// formulário simplesmente segue em modo manual — nunca bloqueia o cadastro.
class ConsultaCnpjService {
  ConsultaCnpjService._();

  static const _timeout = Duration(seconds: 6);

  static Future<DadosCnpj?> buscar(String cnpj) async {
    final limpo = CnpjValidator.limpar(cnpj);
    if (!CnpjValidator.isValid(limpo)) return null;

    try {
      final resp = await http
          .get(Uri.parse('https://brasilapi.com.br/api/cnpj/v1/$limpo'))
          .timeout(_timeout);
      if (resp.statusCode != 200) return null;

      final j = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      String? s(String k) {
        final v = j[k]?.toString().trim();
        return (v == null || v.isEmpty) ? null : v;
      }

      final logradouro = [s('descricao_tipo_de_logradouro'), s('logradouro')]
          .whereType<String>()
          .join(' ');

      return DadosCnpj(
        razaoSocial: s('razao_social'),
        nomeFantasia: s('nome_fantasia'),
        email: s('email')?.toLowerCase(),
        telefone: s('ddd_telefone_1')?.replaceAll(RegExp(r'\D'), ''),
        cep: s('cep')?.replaceAll(RegExp(r'\D'), ''),
        logradouro: logradouro.isEmpty ? null : logradouro,
        numero: s('numero'),
        complemento: s('complemento'),
        bairro: s('bairro'),
        cidade: s('municipio'),
        uf: s('uf')?.toUpperCase(),
        situacao: s('descricao_situacao_cadastral'),
      );
    } catch (_) {
      return null;
    }
  }
}