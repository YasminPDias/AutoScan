import 'package:autex/screens/payment/assinatura_store.dart';
import 'package:flutter/material.dart';
import '../../theme/app_colors.dart';
import '../../layouts/desktop_layout.dart';
import '../../utils/responsive.dart';
import '../../models/plano_model.dart';
import '../../services/empresa/plano_service.dart';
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

  Future<void> _assinar(PlanoModel plano) async {
    if (plano.isFree) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Você já está no plano Free+'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Já é cliente: o caminho é TROCA, não nova assinatura. Mandar para
    // /pagamento daria um formulário inteiro que o backend recusa no fim —
    // era o buraco que deixava assinar tendo plano ativo.
    if (AssinaturaStore.instancia.temAcesso) {
      await _trocarDePlano(plano);
      return;
    }

    final token = await AuthStorage.getToken();
    if (!mounted) return;
    if (token == null) {
      Navigator.pushReplacementNamed(context, '/login');
      return;
    }

    if (plano.isEmpresarial) {
      Navigator.pushNamed(
        context,
        '/empresa/criar',
        arguments: {'planoId': plano.id, 'planoNome': plano.nome},
      );
    } else {
      Navigator.pushNamed(
        context,
        '/pagamento',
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
      // Sem saber o plano atual não dá para montar o diálogo. Acontece se o
      // /status não devolver planoChave.
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Não foi possível identificar seu plano atual. '
            'Abra "Minha assinatura".'),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }

    final trocou = await TrocaPlanoFlow.iniciar(
      context,
      destino: destino,
      atual: atual,
    );

    if (trocou && mounted) await _carregar();
  }

  /// "Assinar agora" só para quem ainda não assina. Quem já é cliente vê o
  /// que vai acontecer de fato — e "Fazer upgrade" converte melhor que um
  /// "Assinar" genérico.
  String _rotuloAcao(PlanoModel plano) {
    if (!AssinaturaStore.instancia.temAcesso) return 'Assinar agora';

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
    // Determina número de colunas baseado na largura disponível real do container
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

    // Dividir os planos em linhas de `columns` itens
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
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.primaryRed.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: AppColors.primaryRed.withValues(alpha: 0.2)),
                  ),
                  child: const Text(
                    'Atual',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.primaryRed,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ] else if (plano.chave != null &&
                  plano.chave == AssinaturaStore.instancia.atual?.planoAgendadoChave) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9A825).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'Agendado',
                    style: TextStyle(
                      fontSize: 12,
                      color: Color(0xFFF9A825),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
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
          ...BeneficiosPlano.itensCompletos(plano.chave)
              .map(_buildFeature),

          if (plano.maxUsuarios != null)
            _buildFeature(
                BeneficiosPlano.limiteUsuarios(plano.maxUsuarios!)),

          if (!isSingleColumn) const Spacer() else const SizedBox(height: 20),

          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              // Desabilitado no plano atual. Antes ele chamava
              // _assinar() e o backend recusava com "Já existe uma
              // assinatura ativa" — erro sem informação nenhuma
              // para quem só queria conferir o que já tem.
              onPressed: isAtual
                  ? null
                  : isSelected
                      ? () => _assinar(plano)
                      : () => _selecionarPlano(plano),
              style: ElevatedButton.styleFrom(
                backgroundColor: isSelected
                    ? AppColors.primaryRed
                    : Colors.white,
                foregroundColor: isSelected
                    ? Colors.white
                    : AppColors.primaryRed,
                disabledBackgroundColor: AppColors.divider,
                disabledForegroundColor: AppColors.textSecondary,
                side: BorderSide(
                  color: isAtual
                      ? AppColors.divider
                      : AppColors.primaryRed,
                  width: isSelected ? 0 : 2,
                ),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (isSelected && !isAtual)
                    const Padding(
                      padding: EdgeInsets.only(right: 8),
                      child: Icon(Icons.arrow_forward, size: 18),
                    ),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        isAtual
                            ? 'Plano atual'
                            : isSelected
                                ? plano.isFree
                                    ? 'Usar grátis'
                                    : plano.isEmpresarial
                                        ? 'Cadastrar empresa'
                                        : _rotuloAcao(plano)
                                : 'Selecionar',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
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