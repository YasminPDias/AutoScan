import 'package:flutter/material.dart';

// ─────────────────────────────── Enums ───────────────────────────────

/// Movido do payment_screen: agora o model também precisa dele.
enum MetodoPagamento { cartao, pix, boleto }

extension MetodoPagamentoX on MetodoPagamento {
  String get valorApi => switch (this) {
        MetodoPagamento.cartao => 'CARTAO',
        MetodoPagamento.pix => 'PIX',
        MetodoPagamento.boleto => 'BOLETO',
      };

  String get label => switch (this) {
        MetodoPagamento.cartao => 'Cartão',
        MetodoPagamento.pix => 'PIX',
        MetodoPagamento.boleto => 'Boleto',
      };

  IconData get icone => switch (this) {
        MetodoPagamento.cartao => Icons.credit_card,
        MetodoPagamento.pix => Icons.qr_code,
        MetodoPagamento.boleto => Icons.receipt_long,
      };

  static MetodoPagamento? deApi(String? v) => switch (v) {
        'CARTAO' => MetodoPagamento.cartao,
        'PIX' => MetodoPagamento.pix,
        'BOLETO' => MetodoPagamento.boleto,
        _ => null,
      };
}

enum StatusAssinatura { ativa, pendente, inadimplente, cancelada, desconhecido }

extension StatusAssinaturaX on StatusAssinatura {
  static StatusAssinatura deApi(String? v) => switch (v) {
        'ATIVA' => StatusAssinatura.ativa,
        'PENDENTE' => StatusAssinatura.pendente,
        'INADIMPLENTE' => StatusAssinatura.inadimplente,
        'CANCELADA' => StatusAssinatura.cancelada,
        _ => StatusAssinatura.desconhecido,
      };
}

// ────────────────────────── Dados por método ──────────────────────────

class DadosPix {
  /// String EMV — o "copia e cola".
  final String copiaECola;
  final String? qrCodeUrlPng;
  final String? qrCodeUrlSvg;
  final String? instrucoesUrl;
  final DateTime? expiraEm;

  const DadosPix({
    required this.copiaECola,
    this.qrCodeUrlPng,
    this.qrCodeUrlSvg,
    this.instrucoesUrl,
    this.expiraEm,
  });

  /// Dê preferência a `qrCodeUrlPng` e use `qrCodeUrlSvg` como alternativa (Seção 14.5)
  String? get qrCodeUrl => qrCodeUrlPng ?? qrCodeUrlSvg;

  static DadosPix? deJson(Map<String, dynamic>? j) {
    if (j == null) return null;
    final copia = j['copiaECola']?.toString() ?? '';
    final png = j['qrCodeUrlPng']?.toString();
    final svg = j['qrCodeUrlSvg']?.toString();
    if (copia.isEmpty && png == null && svg == null) return null;

    return DadosPix(
      copiaECola: copia,
      qrCodeUrlPng: png,
      qrCodeUrlSvg: svg,
      instrucoesUrl: j['instrucoesUrl']?.toString(),
      expiraEm: DateTime.tryParse(j['expiraEm']?.toString() ?? ''),
    );
  }
}

class DadosBoleto {
  final String? linhaDigitavel;
  final String? pdfUrl;
  final DateTime? vencimento;

  const DadosBoleto({this.linhaDigitavel, this.pdfUrl, this.vencimento});

  static DadosBoleto? deJson(Map<String, dynamic>? j) {
    if (j == null) return null;
    return DadosBoleto(
      linhaDigitavel: j['linhaDigitavel']?.toString(),
      pdfUrl: j['pdfUrl']?.toString(),
      vencimento: DateTime.tryParse(j['vencimento']?.toString() ?? ''),
    );
  }
}

// ─────────────────────── Resposta do /assinar ───────────────────────

class ResultadoAssinatura {
  final String assinaturaId;
  final StatusAssinatura status;
  final MetodoPagamento? metodoPagamento;

  /// Cartão parado em 3DS. Antes o backend nem devolvia isso, e o app
  /// mandava o cliente pra /home achando que tinha assinado.
  final bool requerAcao;
  final String? clientSecret;

  final DadosPix? pix;
  final DadosBoleto? boleto;
  final String? urlFatura;

  const ResultadoAssinatura({
    required this.assinaturaId,
    required this.status,
    this.metodoPagamento,
    this.requerAcao = false,
    this.clientSecret,
    this.pix,
    this.boleto,
    this.urlFatura,
  });

  factory ResultadoAssinatura.deJson(Map<String, dynamic> j) {
    return ResultadoAssinatura(
      assinaturaId: j['assinaturaId']?.toString() ?? '',
      status: StatusAssinaturaX.deApi(j['status']?.toString()),
      metodoPagamento: MetodoPagamentoX.deApi(j['metodoPagamento']?.toString()),
      requerAcao: j['requerAcao'] == true,
      clientSecret: j['clientSecret']?.toString(),
      pix: DadosPix.deJson(j['pix'] as Map<String, dynamic>?),
      boleto: DadosBoleto.deJson(j['boleto'] as Map<String, dynamic>?),
      urlFatura: j['urlFatura']?.toString(),
    );
  }

  // ── Os quatro estados que a tela precisa distinguir ──
  //
  // A versão anterior só sabia "tem urlFatura ou não", e por isso mandava
  // o cartão pra /home mesmo sem o 3DS concluído.

  bool get liberado => status == StatusAssinatura.ativa;
  bool get precisaConfirmarCartao => requerAcao && clientSecret != null;
  bool get aguardandoPagamento =>
      status == StatusAssinatura.pendente && (pix != null || boleto != null);

  /// Link pra reabrir a cobrança: PDF do boleto ou instruções do Pix.
  String? get linkCobranca => boleto?.pdfUrl ?? pix?.instrucoesUrl ?? urlFatura;

  DateTime? get expiraEm => boleto?.vencimento ?? pix?.expiraEm;
}

// ─────────────────────── Cartão registrado ───────────────────────

/// PaymentMethod que o backend tem como default da assinatura.
///
/// O backend pode mandar só o id (`paymentMethodId`) ou um objeto com
/// bandeira/final — o parse aceita os dois para não quebrar quando o
/// contrato evoluir.
class CartaoRegistrado {
  final String? paymentMethodId;
  final String? bandeira;
  final String? ultimos4;

  const CartaoRegistrado({this.paymentMethodId, this.bandeira, this.ultimos4});

  static CartaoRegistrado? deJson(Map<String, dynamic> j) {
    final bruto = j['paymentMethod'] ?? j['cartao'];
    if (bruto is Map) {
      final m = Map<String, dynamic>.from(bruto);
      final card = m['card'] is Map ? Map<String, dynamic>.from(m['card']) : m;
      return CartaoRegistrado(
        paymentMethodId: (m['id'] ?? m['paymentMethodId'])?.toString(),
        bandeira: (card['bandeira'] ?? card['brand'])?.toString(),
        ultimos4: (card['ultimos4'] ?? card['last4'])?.toString(),
      );
    }
    final id = (bruto ?? j['paymentMethodId'])?.toString();
    if (id == null || id.isEmpty) return null;
    return CartaoRegistrado(paymentMethodId: id);
  }

  /// "Visa •••• 4242" quando há detalhes; senão um texto neutro.
  String get descricao {
    if (ultimos4 == null || ultimos4!.isEmpty) return 'Cartão cadastrado';
    final b = bandeira == null || bandeira!.isEmpty
        ? 'Cartão'
        : '${bandeira![0].toUpperCase()}${bandeira!.substring(1)}';
    return '$b •••• $ultimos4';
  }
}

// ─────────────────────── Resposta do /status ───────────────────────

class StatusPagamento {
  final String? assinaturaId;
  final String? provedor;
  final StatusAssinatura status;
  final bool temAcesso;
  final String? motivo;          // OK | SEM_ASSINATURA | VENCIDA | PENDENTE | INADIMPLENTE | CANCELADA
  final String? origem;          // EMPRESA | PESSOAL
  final String? empresaId;
  final String? empresaStatus;   // PENDENTE_PAGAMENTO | ATIVA | SUSPENSA
  final bool podeGerenciar;
  final String? planoNome;
  final String? planoChave;
  final String? planoAgendadoChave;
  final String? planoAgendadoNome;
  final MetodoPagamento? metodoPagamento;

  /// Método que passa a valer depois de [proximoVencimento]. O vigente
  /// continua sendo [metodoPagamento] até o webhook confirmar a cobrança.
  final MetodoPagamento? metodoPagamentoAgendado;
  final DateTime? proximoVencimento;
  final bool cancelamentoAgendado;
  final String? urlFatura;
  final CartaoRegistrado? cartao;

  const StatusPagamento({
    this.assinaturaId,
    this.provedor,
    required this.status,
    required this.temAcesso,
    this.motivo,
    this.origem,
    this.empresaId,
    this.empresaStatus,
    this.podeGerenciar = true,
    this.planoNome,
    this.planoChave,
    this.planoAgendadoChave,
    this.planoAgendadoNome,
    this.metodoPagamento,
    this.metodoPagamentoAgendado,
    this.proximoVencimento,
    this.cancelamentoAgendado = false,
    this.urlFatura,
    this.cartao,
  });

  factory StatusPagamento.deJson(Map<String, dynamic> j) {
    return StatusPagamento(
      assinaturaId: j['assinaturaId']?.toString(),
      provedor: j['provedor']?.toString(),
      status: StatusAssinaturaX.deApi(j['status']?.toString()),
      temAcesso: j['temAcesso'] == true,
      motivo: j['motivo']?.toString(),
      origem: j['origem']?.toString(),
      empresaId: j['empresaId']?.toString(),
      empresaStatus: j['empresaStatus']?.toString(),
      podeGerenciar: j['podeGerenciar'] as bool? ?? true,
      planoNome: j['planoNome']?.toString(),
      planoChave: j['planoChave']?.toString(),
      planoAgendadoChave: j['planoAgendadoChave']?.toString(),
      planoAgendadoNome: j['planoAgendadoNome']?.toString(),
      metodoPagamento: MetodoPagamentoX.deApi(j['metodoPagamento']?.toString()),
      metodoPagamentoAgendado:
          MetodoPagamentoX.deApi(j['metodoPagamentoAgendado']?.toString()),
      proximoVencimento: DateTime.tryParse(j['proximoVencimento']?.toString() ?? ''),
      cancelamentoAgendado: j['cancelamentoAgendado'] == true,
      urlFatura: j['urlFatura']?.toString(),
      cartao: CartaoRegistrado.deJson(j),
    );
  }

  bool get isApple => provedor == 'APPLE';

  // ── Leituras derivadas ──
  //
  // Cartão → boleto usa `cancel_at_period_end` no Stripe, então o backend
  // pode reportar `cancelamentoAgendado` mesmo sem o cliente ter cancelado.
  // Sem separar os dois casos, a tela diria "Cancelada" para quem só trocou
  // a forma de pagamento.

  /// Existe troca de forma de pagamento aguardando o próximo ciclo.
  bool get trocaMetodoAgendada =>
      metodoPagamentoAgendado != null && metodoPagamentoAgendado != metodoPagamento;

  /// Cancelamento de fato — não o efeito colateral de cartão → boleto.
  bool get cancelamentoEfetivo => cancelamentoAgendado && !trocaMetodoAgendada;

  /// Método que será usado na próxima cobrança.
  MetodoPagamento? get metodoProximoCiclo =>
      trocaMetodoAgendada ? metodoPagamentoAgendado : metodoPagamento;

  /// A próxima cobrança acontece sozinha (Apple IAP ou subscription no cartão).
  bool get renovaAutomaticamente {
    if (isApple) return !cancelamentoAgendado;
    if (trocaMetodoAgendada) return metodoPagamentoAgendado == MetodoPagamento.cartao;
    return metodoPagamento == MetodoPagamento.cartao && !cancelamentoAgendado;
  }

  /// Troca de plano ou de método já pendente — o backend recusa outra
  /// com TROCA_PENDENTE, então a UI nem oferece.
  bool get temTrocaPendente => planoAgendadoChave != null || trocaMetodoAgendada;

  /// Downgrade de plano agendado para o próximo vencimento.
  bool get isDowngradeAgendado =>
      planoAgendadoChave != null && planoAgendadoChave!.trim().isNotEmpty;

  /// Conta empresarial ativa (origem=EMPRESA, status=ATIVA, plano=EMPRESARIAL).
  bool get isContaEmpresarialAtiva =>
      origem == 'EMPRESA' && empresaStatus == 'ATIVA' && planoChave == 'EMPRESARIAL';

  /// Downgrade agendado a partir de uma conta empresarial.
  bool get isDowngradeEmpresarialAgendado =>
      isContaEmpresarialAtiva && isDowngradeAgendado;

  /// Contexto pessoal ativo.
  bool get isPessoal => origem == 'PESSOAL';

  /// Detecta se a transição para cliente individual foi concluída pela API.
  bool isEfetivadoCliente(String? funcao) =>
      funcao == 'CLIENTE' && origem == 'PESSOAL' && planoAgendadoChave == null;
}

/// Alias para o modelo de status do plano conforme especificação.
typedef StatusPlano = StatusPagamento;
