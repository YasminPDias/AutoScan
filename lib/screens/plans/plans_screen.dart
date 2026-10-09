import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:flutter/material.dart';
import '../../theme/app_colors.dart';
import '../../layouts/desktop_layout.dart';
import '../../utils/responsive.dart';
import '../../models/plano_model.dart';
import '../../services/empresa/plano_service.dart';
import '../../services/empresa/empresa_service.dart';
import '../../services/auth_storage.dart';
import 'beneficios_plano.dart';
import '../payment/troca_plano_flow.dart';

class PlansScreen extends StatefulWidget {
  const PlansScreen({super.key});

  @override
  State<PlansScreen> createState() => _PlansScreenState();
}

class _PlansScreenState extends State<PlansScreen> {
  List<PlanoModel> _planos = [];
  bool _isLoading = true;
  String? _errorMessage;
  String? _planoSelecionadoId;

  /// Plano cujo botão está processando (evita duplo clique).
  String? _processandoId;

  /// Chave do plano que o usuário já assina.
  ///
  /// Comparação por CHAVE, não por nome: nome muda com marketing e o badge
  /// "Atual" pararia de aparecer sem ninguém perceber.
  String? _planoAtualChave;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    // O store é carregado no boot. Se ainda estiver vazio, carrega aqui —
    // a tela de planos é justamente onde o cliente precisa ver o que já tem.
    final store = AssinaturaStore.instancia;
    if (store.atual == null) await store.carregar();

    final result = await PlanoService.listarTodos();
    if (!mounted) return;

    if (result['success'] == true) {
      final planos = result['data'] as List<PlanoModel>;
      setState(() {
        _planos = planos;
        _isLoading = false;
        _planoAtualChave = store.planoChave;

        // Pré-seleciona o plano atual em vez do primeiro da lista: é o
        // contexto em que o cliente está.
        final atual = planos
            .where((p) => p.chave != null && p.chave == _planoAtualChave)
            .firstOrNull;
        _planoSelecionadoId =
            atual?.id ?? (planos.isNotEmpty ? planos.first.id : null);
      });
    } else {
      setState(() {
        _isLoading = false;
        _errorMessage = result['message']?.toString();
      });
    }
  }

  void _selecionarPlano(PlanoModel plano) {
    if (!mounted) return;
    setState(() => _planoSelecionadoId = plano.id);
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _assinar(PlanoModel plano) async {
    if (_processandoId != null) return;
    setState(() {
      _planoSelecionadoId = plano.id;
      _processandoId = plano.id;
    });
    try {
      await _executarAssinatura(plano);
    } finally {
      if (mounted) setState(() => _processandoId = null);
    }
  }

  Future<void> _executarAssinatura(PlanoModel plano) async {
    final temAcesso = AssinaturaStore.instancia.temAcesso;

    // Já é cliente: o caminho é TROCA, não nova assinatura. Mandar para
    // /pagamento daria um formulário inteiro que o backend recusa no fim.
    // (Testado ANTES do isFree: quem tem plano pago e clica no Free quer
    // fazer downgrade, não ver "você já está no Free+".)
    if (temAcesso) {
      await _trocarDePlano(plano);
      return;
    }

    if (plano.isFree) {
      _snack('Você já está no plano Free+');
      return;
    }

    final token = await AuthStorage.getToken();
    if (!mounted) return;
    if (token == null) {
      Navigator.pushReplacementNamed(context, '/login');
      return;
    }

    if (!plano.isEmpresarial) {
      Navigator.pushNamed(
        context,
        '/pagamento',
        arguments: {'planoId': plano.id, 'planoNome': plano.nome},
      );
      return;
    }

    // Plano empresarial: se o usuário já cadastrou a empresa e parou no
    // pagamento, retoma de lá em vez de criar outra empresa (que daria
    // "CNPJ já cadastrado" ou deixaria empresa órfã).
    String? empresaPendenteId;
    try {
      final pend = await EmpresaService.buscarPendente(token: token);
      if (pend['success'] == true) {
        empresaPendenteId = (pend['data'] as Map<String, dynamic>?)?['id']?.toString();
      }
    } catch (_) {
      // Sem resposta: segue para o cadastro. O POST /empresas idempotente
      // no backend devolve a pendente se ela existir.
    }
    if (!mounted) return;

    if (empresaPendenteId != null) {
      _snack('Retomando o cadastro da sua empresa…');
      Navigator.pushNamed(
        context,
        '/pagamento',
        arguments: {
          'planoId': plano.id,
          'planoNome': plano.nome,
          'empresaId': empresaPendenteId,
        },
      );
    } else {
      Navigator.pushNamed(
        context,
        '/empresa/criar',
        arguments: {'planoId': plano.id, 'planoNome': plano.nome},
      );
    }
  }

  /// Troca de plano para quem já assina.
  ///
  /// A direção (upgrade ou downgrade) é decidida pelo BACKEND comparando os
  /// preços. Aqui a comparação serve só para o texto do diálogo — se as duas
  /// divergirem, quem manda é o servidor.
  Future<void> _trocarDePlano(PlanoModel destino) async {
    final store = AssinaturaStore.instancia;
    final atual = _planos
        .where((p) => p.chave != null && p.chave == store.planoChave)
        .firstOrNull;

    if (atual == null) {
      _snack('Não foi possível identificar seu plano atual. Abra "Minha assinatura".');
      return;
    }

    // Pessoal → empresarial NÃO é uma simples troca de preço: exige empresa
    // cadastrada e a promoção para ADMIN_EMPRESA. Se o TrocaPlanoFlow /
    // backend não tratar isso, o cliente fica com plano empresarial sem
    // empresa. Ver NOTAS_BACKEND.md, item 5.
    if (destino.isEmpresarial && !atual.isEmpresarial) {
      final ok = await _confirmarMigracaoEmpresarial(destino);
      if (ok != true || !mounted) return;
      Navigator.pushNamed(
        context,
        '/empresa/criar',
        arguments: {'planoId': destino.id, 'planoNome': destino.nome, 'migracao': true},
      );
      return;
    }

    final trocou = await TrocaPlanoFlow.iniciar(
      context,
      destino: destino,
      atual: atual,
    );

    if (trocou && mounted) await _carregar();
  }

  Future<bool?> _confirmarMigracaoEmpresarial(PlanoModel destino) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Migrar para ${destino.nome}'),
        content: const Text(
          'Para usar o plano empresarial, precisamos dos dados da sua empresa. '
          'Sua assinatura atual continua ativa até o novo plano ser confirmado.',
          style: TextStyle(height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Agora não', style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continuar',
                style: TextStyle(color: AppColors.primaryRed, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  /// Texto do botão. Um clique já executa a ação (sem a etapa intermediária
  /// "Selecionar"), então o rótulo precisa dizer exatamente o que acontece.
  String _rotuloAcao(PlanoModel plano) {
    final temAcesso = AssinaturaStore.instancia.temAcesso;

    if (!temAcesso) {
      if (plano.isFree) return 'Usar grátis';
      if (plano.isEmpresarial) return 'Assinar para minha empresa';
      return 'Assinar agora';
    }

    final atual = _planos
        .where((p) => p.chave != null && p.chave == _planoAtualChave)
        .firstOrNull;
    if (atual == null) return 'Mudar para este plano';

    return plano.precoMensal > atual.precoMensal
        ? 'Fazer upgrade'
        : 'Mudar para este plano';
  }

  @override
  Widget build(BuildContext context) {
    return DesktopLayout(
      currentRoute: '/plans',
      title: 'Planos e Assinaturas',
      showAppBar: !context.isDesktop,
      child: Container(
        color: AppColors.background,
        child: _isLoading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.primaryRed),
              )
            : _errorMessage != null
                ? _buildErro()
                : SingleChildScrollView(
                    padding: EdgeInsets.symmetric(
                      horizontal: context.isDesktop ? 32 : 16,
                      vertical: 32,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1300),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Center(
                              child: Column(
                                children: [
                                  Text(
                                    'Escolha o Plano Ideal',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: context.isDesktop ? 32 : 24,
                                      fontWeight: FontWeight.bold,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'Selecione o plano que melhor atende suas necessidades',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: context.isDesktop ? 16 : 14,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 40),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                return _buildGridPlanos(constraints.maxWidth);
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
      ),
    );
  }

  Widget _buildErro() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.error_outline, color: AppColors.primaryRed, size: 48),
          const SizedBox(height: 16),
          Text(_errorMessage!,
              style: const TextStyle(color: AppColors.textSecondary)),
          const SizedBox(height: 24),
          ElevatedButton(
            onPressed: _carregar,
            style:
                ElevatedButton.styleFrom(backgroundColor: AppColors.primaryRed),
            child: const Text('Tentar novamente',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Widget _buildGridPlanos(double availableWidth) {
    int columns = 1;
    if (availableWidth >= 1100) {
      columns = 4;
    } else if (availableWidth >= 620) {
      columns = 2;
    }

    if (columns == 1) {
      return Column(
        children: _planos.asMap().entries.map((entry) {
          final plano = entry.value;
          return Padding(
            padding: EdgeInsets.only(
                bottom: entry.key < _planos.length - 1 ? 20 : 0),
            child: _buildCard(plano, isSingleColumn: true),
          );
        }).toList(),
      );
    }

    final List<List<PlanoModel>> rows = [];
    for (int i = 0; i < _planos.length; i += columns) {
      final end = (i + columns < _planos.length) ? i + columns : _planos.length;
      rows.add(_planos.sublist(i, end));
    }

    return Column(
      children: rows.asMap().entries.map((rowEntry) {
        final rowIndex = rowEntry.key;
        final rowPlanos = rowEntry.value;

        return Padding(
          padding: EdgeInsets.only(bottom: rowIndex < rows.length - 1 ? 24 : 0),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rowPlanos.asMap().entries.map((itemEntry) {
                final planoIndex = itemEntry.key;
                final plano = itemEntry.value;

                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: planoIndex < rowPlanos.length - 1 ? 16 : 0,
                    ),
                    child: _buildCard(plano, isSingleColumn: false),
                  ),
                );
              }).toList(),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildCard(PlanoModel plano, {required bool isSingleColumn}) {
    final isSelected = _planoSelecionadoId == plano.id;
    final isAtual =
        _planoAtualChave != null && plano.chave == _planoAtualChave;
    final processando = _processandoId == plano.id;
    final bloqueado = isAtual || (_processandoId != null && !processando);

    final cardContent = Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    plano.nome,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ),
              if (isAtual) ...[
                const SizedBox(width: 8),
                _badge('Atual', AppColors.primaryRed),
              ] else if (plano.chave != null &&
                  plano.chave == AssinaturaStore.instancia.atual?.planoAgendadoChave) ...[
                const SizedBox(width: 8),
                _badge('Agendado', const Color(0xFFF9A825)),
              ],
            ],
          ),
          const SizedBox(height: 14),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  plano.precoTexto,
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryRed,
                  ),
                ),
                if (!plano.isFree) ...[
                  const SizedBox(width: 4),
                  const Text(
                    '/mês',
                    style: TextStyle(
                      fontSize: 15,
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),

          // itensCompletos, não `itens`: aqui os cards ficam lado a
          // lado e o cliente compara. Com herança implícita ("Tudo
          // do Pro, mais:"), o PREMIUM pareceria ter MENOS que o PRO.
          ...BeneficiosPlano.itensCompletos(plano.chave).map(_buildFeature),

          if (plano.maxUsuarios != null)
            _buildFeature(BeneficiosPlano.limiteUsuarios(plano.maxUsuarios!)),

          if (!isSingleColumn) const Spacer() else const SizedBox(height: 20),

          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              // Um clique executa a ação. O destaque visual de "selecionado"
              // continua, mas não é mais uma etapa obrigatória.
              onPressed: bloqueado ? null : () => _assinar(plano),
              style: ElevatedButton.styleFrom(
                backgroundColor: isSelected ? AppColors.primaryRed : Colors.white,
                foregroundColor: isSelected ? Colors.white : AppColors.primaryRed,
                disabledBackgroundColor: AppColors.divider,
                disabledForegroundColor: AppColors.textSecondary,
                side: BorderSide(
                  color: isAtual ? AppColors.divider : AppColors.primaryRed,
                  width: isSelected ? 0 : 2,
                ),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: processando
                  ? SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: isSelected ? Colors.white : AppColors.primaryRed,
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              isAtual ? 'Plano atual' : _rotuloAcao(plano),
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        if (!isAtual)
                          const Padding(
                            padding: EdgeInsets.only(left: 8),
                            child: Icon(Icons.arrow_forward, size: 18),
                          ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );

    return GestureDetector(
      onTap: () => _selecionarPlano(plano),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? AppColors.primaryRed : AppColors.divider,
            width: isSelected ? 2 : 1,
          ),
          boxShadow: [
            if (isSelected)
              BoxShadow(
                color: AppColors.primaryRed.withValues(alpha: 0.12),
                blurRadius: 16,
                offset: const Offset(0, 4),
              )
            else
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
          ],
        ),
        child: isSingleColumn
            ? cardContent
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Expanded(child: cardContent)],
              ),
      ),
    );
  }

  Widget _badge(String texto, Color cor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cor.withValues(alpha: 0.25)),
      ),
      child: Text(
        texto,
        style: TextStyle(fontSize: 12, color: cor, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _buildFeature(String texto) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.check_circle, color: AppColors.primaryRed, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              texto,
              style: const TextStyle(
                fontSize: 13.5,
                color: AppColors.textPrimary,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}