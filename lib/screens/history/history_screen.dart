import 'package:flutter/material.dart';
import '../../theme/app_colors.dart';
import '../../layouts/desktop_layout.dart';
import '../../utils/responsive.dart';
import '../../utils/api_error_helper.dart';
import '../../widgets_defaults/diagnostic_item.dart';
import '../../services/diagnostic_service.dart';
import '../../services/auth_storage.dart';
import '../../utils/date_formatter.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  List<Map<String, dynamic>> _diagnosticItems = [];

  final ScrollController _scrollController = ScrollController();
  int _currentPage = 1;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  static const int _limit = 10;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadHistory();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 200 &&
        !_isLoading &&
        !_isLoadingMore &&
        _hasMore) {
      _loadMore();
    }
  }

  Future<void> _loadHistory() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _currentPage = 1;
      _hasMore = true;
    });

    try {
      final token = await AuthStorage.getToken();
      if (token == null || token.isEmpty) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'Sessão expirada. Faça login novamente.';
        });
        return;
      }

      final result = await DiagnosticService.buscarMeuHistorico(
        token: token,
        pagina: _currentPage,
        porPagina: _limit,
      );

      if (!mounted) return;

      if (result['success'] == true) {
        final List data = result['data'] as List;
        
        if (data.length < _limit) {
          _hasMore = false;
        }

        setState(() {
          _diagnosticItems = data.map((item) => _parseDiagnosticItem(item)).toList();
          _isLoading = false;
        });
      } else {
        setState(() {
          _isLoading = false;
          _errorMessage = result['message'] ?? 'Erro ao carregar histórico.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = ApiErrorHelper.formatarErroRede(e);
      });
    }
  }

  Future<void> _loadMore() async {
    setState(() {
      _isLoadingMore = true;
    });

    try {
      final token = await AuthStorage.getToken();
      if (token == null || token.isEmpty) {
        if (mounted) setState(() => _isLoadingMore = false);
        return;
      }

      final nextPage = _currentPage + 1;
      final result = await DiagnosticService.buscarMeuHistorico(
        token: token,
        pagina: nextPage,
        porPagina: _limit,
      );

      if (!mounted) return;

      if (result['success'] == true) {
        final List data = result['data'] as List;

        _currentPage = nextPage;
        if (data.isEmpty || data.length < _limit) {
          _hasMore = false;
        }

        setState(() {
          _diagnosticItems.addAll(data.map((item) => _parseDiagnosticItem(item)).toList());
          _isLoadingMore = false;
        });
      } else {
        setState(() {
          _isLoadingMore = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result['message']?.toString() ??
                  'Não foi possível carregar mais itens.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingMore = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ApiErrorHelper.formatarErroRede(e)),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Map<String, dynamic> _parseDiagnosticItem(dynamic item) {
    final dados = item['dadosParaDiagnostico'] as Map<String, dynamic>? ?? {};
    final codigo = dados['codigoODB2'] ?? '';
    final marca = dados['marcaVeiculo'] ?? '';
    final modelo = dados['modeloVeiculo'] ?? '';
    final ano = dados['anoVeiculo']?.toString() ?? '';
    final createdAt = item['createdAt'] ?? '';
    final status = item['status'] ?? 'PENDENTE';

    DiagnosticStatus diagStatus;
    switch (status) {
      case 'CONCLUIDO':
        diagStatus = DiagnosticStatus.resolved;
        break;
      case 'PENDENTE':
      case 'EM_ANALISE':
        diagStatus = DiagnosticStatus.pending;
        break;
      case 'INCONCLUSIVO':
        diagStatus = DiagnosticStatus.urgent;
        break;
      default:
        diagStatus = DiagnosticStatus.pending;
    }

    return {
      'code': codigo,
      'vehicle': '$marca $modelo $ano'.trim(),
      'date': _formatDate(createdAt),
      'status': diagStatus,
      'fullData': item,
    };
  }

  String _formatDate(String isoDate) {
    return DateFormatter.formatData(isoDate);
  }

  @override
  Widget build(BuildContext context) {
    return DesktopLayout(
      currentRoute: '/history',
      title: '',
      showAppBar: false,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: context.isDesktop
            ? null
            : AppBar(
                title: const Text('Histórico'),
                leading: IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () {
                    if (Navigator.canPop(context)) {
                      Navigator.pop(context);
                    } else {
                      Navigator.pushReplacementNamed(context, '/home');
                    }
                  },
                ),
              ),
        body: _isLoading
            ? const Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CircularProgressIndicator(color: AppColors.primaryRed),
                    SizedBox(height: 16),
                    Text(
                      'Carregando histórico...',
                      style: TextStyle(
                        fontSize: 14,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              )
            : RefreshIndicator(
                onRefresh: _loadHistory,
                color: AppColors.primaryRed,
                child: SingleChildScrollView(
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.all(context.isDesktop ? 40 : 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text(
                            'Histórico Completo',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            icon: const Icon(Icons.refresh),
                            onPressed: _loadHistory,
                            tooltip: 'Atualizar',
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      if (_errorMessage != null) ...[
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: AppColors.primaryRed.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: AppColors.primaryRed.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline,
                                  color: AppColors.primaryRed, size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: AppColors.primaryRed,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: _loadHistory,
                                child: const Text('Tentar novamente'),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ] else if (_diagnosticItems.isEmpty) ...[
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 60),
                            child: Column(
                              children: [
                                Icon(
                                  Icons.history,
                                  size: 64,
                                  color: AppColors.textLight,
                                ),
                                const SizedBox(height: 16),
                                const Text(
                                  'Nenhum diagnóstico encontrado',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                const Text(
                                  'Seus diagnósticos aparecerão aqui após serem processados.',
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: AppColors.textLight,
                                  ),
                                ),
                                const SizedBox(height: 24),
                                ElevatedButton.icon(
                                  onPressed: () {
                                    Navigator.pushNamed(context, '/diagnostic');
                                  },
                                  icon: const Icon(Icons.add),
                                  label: const Text('Novo Diagnóstico'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ] else ...[
                        Text(
                          'Listando ${_diagnosticItems.length} diagnóstico(s)',
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 16),
                        context.isDesktop
                            ? GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 2,
                                  crossAxisSpacing: 10,
                                  mainAxisSpacing: 10,
                                  childAspectRatio: 4.0,
                                ),
                                itemCount: _diagnosticItems.length,
                                itemBuilder: (context, index) {
                                  final item = _diagnosticItems[index];
                                  return DiagnosticItem(
                                    code: 'Código: ${item['code']}',
                                    vehicle: item['vehicle'] as String,
                                    date: item['date'] as String,
                                    status: item['status'] as DiagnosticStatus,
                                    onTap: () {
                                      Navigator.pushNamed(
                                        context,
                                        '/diagnostic-result',
                                        arguments: item['fullData'],
                                      );
                                    },
                                  );
                                },
                              )
                            : Column(
                                children: _diagnosticItems.map((item) {
                                  return DiagnosticItem(
                                    code: 'Código: ${item['code']}',
                                    vehicle: item['vehicle'] as String,
                                    date: item['date'] as String,
                                    status: item['status'] as DiagnosticStatus,
                                    onTap: () {
                                      Navigator.pushNamed(
                                        context,
                                        '/diagnostic-result',
                                        arguments: item['fullData'],
                                      );
                                    },
                                  );
                                }).toList(),
                              ),
                        if (_isLoadingMore)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 20),
                            child: Center(
                              child: CircularProgressIndicator(color: AppColors.primaryRed),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
