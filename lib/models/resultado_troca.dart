import 'resultado_assinatura.dart';

/// Resposta de `POST /pagamentos/trocar-plano`.
///
/// O mesmo endpoint responde aos dois caminhos, e o `tipo` diz qual foi —
/// a tela precisa saber para escolher entre "pronto" e "pague a diferença".
class ResultadoTroca {
  final TipoTroca tipo;
  final String planoDestino;

  /// Quando a troca vale: agora, no upgrade já pago; o vencimento, no
  /// downgrade ou upgrade pendente.
  final DateTime? vigenteEm;

  /// Diferença proporcional. Null ou zero no downgrade.
  final int? valorCobradoCentavos;

  final bool requerAcao;
  final String? clientSecret;
  final DadosBoleto? boleto;
  final DadosPix? pix;

  const ResultadoTroca({
    required this.tipo,
    required this.planoDestino,
    this.vigenteEm,
    this.valorCobradoCentavos,
    this.requerAcao = false,
    this.clientSecret,
    this.boleto,
    this.pix,
  });

  factory ResultadoTroca.deJson(Map<String, dynamic> j) {
    return ResultadoTroca(
      tipo: j['tipo'] == 'UPGRADE' ? TipoTroca.upgrade : TipoTroca.downgrade,
      planoDestino: j['planoDestino']?.toString() ?? '',
      vigenteEm: DateTime.tryParse(j['vigenteEm']?.toString() ?? ''),
      valorCobradoCentavos:
          int.tryParse(j['valorCobradoCentavos']?.toString() ?? ''),
      requerAcao: j['requerAcao'] == true,
      clientSecret: j['clientSecret']?.toString(),
      boleto: DadosBoleto.deJson(j['boleto'] as Map<String, dynamic>?),
      pix: DadosPix.deJson(j['pix'] as Map<String, dynamic>?),
    );
  }

  /// Nada pendente: a troca já valeu.
  bool get concluida => !requerAcao && boleto == null && pix == null;

  /// Cobrança emitida e aguardando pagamento.
  bool get aguardandoPagamento => boleto != null || pix != null;
}

enum TipoTroca { upgrade, downgrade }
