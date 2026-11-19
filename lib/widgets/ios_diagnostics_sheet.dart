import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import '../services/ios_native_audio_recorder.dart';
import '../theme/app_colors.dart';

class IosDiagnosticsSheet extends StatefulWidget {
  final Future<void> Function(File capturedPhoto)? onSendCapturedPhoto;

  const IosDiagnosticsSheet({
    super.key,
    this.onSendCapturedPhoto,
  });

  static Future<void> show(
    BuildContext context, {
    Future<void> Function(File capturedPhoto)? onSendCapturedPhoto,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF121417),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.90,
        child: IosDiagnosticsSheet(
          onSendCapturedPhoto: onSendCapturedPhoto,
        ),
      ),
    );
  }

  @override
  State<IosDiagnosticsSheet> createState() => _IosDiagnosticsSheetState();
}

class _IosDiagnosticsSheetState extends State<IosDiagnosticsSheet> {
  final IosNativeAudioRecorder _recorder = IosNativeAudioRecorder();
  List<String> _logs = const [];
  String _engineMode = 'aacRecorder';
  bool _useDirectCamera = false;
  bool _isRunningStep = false;
  String _lastStepSummary = 'Toque em qualquer passo abaixo para testar isoladamente.';

  @override
  void initState() {
    super.initState();
    _carregarTudo();
  }

  Future<void> _carregarTudo() async {
    final cfg = await _recorder.getConfig();
    final logs = await _recorder.getCombinedLogs();
    if (!mounted) return;
    setState(() {
      _engineMode = (cfg['engineMode'] as String?) ?? 'aacRecorder';
      _useDirectCamera = (cfg['useDirectCamera'] as bool?) ?? false;
      _logs = logs;
    });
  }

  Future<void> _atualizarLogs() async {
    final logs = await _recorder.getCombinedLogs();
    if (!mounted) return;
    setState(() => _logs = logs);
  }

  Future<void> _alterarEngine(String novoModo) async {
    final cfg = await _recorder.setConfig(engineMode: novoModo);
    await _atualizarLogs();
    if (!mounted) return;
    setState(() {
      _engineMode = (cfg['engineMode'] as String?) ?? novoModo;
      _lastStepSummary = 'Motor de áudio alterado para: $_engineMode';
    });
  }

  Future<void> _alterarCameraDireta(bool ativo) async {
    final cfg = await _recorder.setConfig(useDirectCamera: ativo);
    await _atualizarLogs();
    if (!mounted) return;
    setState(() {
      _useDirectCamera = (cfg['useDirectCamera'] as bool?) ?? ativo;
      _lastStepSummary = _useDirectCamera
          ? 'Câmera Nativa Direta ATIVADA para o botão "Tirar foto" do chat.'
          : 'Usando UIImagePickerController padrão para "Tirar foto".';
    });
  }

  Future<void> _passo1InspecionarAudio() async {
    if (_isRunningStep) return;
    setState(() {
      _isRunningStep = true;
      _lastStepSummary = 'Inspecionando AVAudioSession e microfones...';
    });
    try {
      final res = await _recorder.inspectAudioSession();
      await _atualizarLogs();
      if (mounted) {
        setState(() => _lastStepSummary = 'Passo 1 concluído:\n$res');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _lastStepSummary = 'Erro no Passo 1: $e');
      }
    } finally {
      if (mounted) setState(() => _isRunningStep = false);
    }
  }

  Future<void> _passo2Gravar3Segundos() async {
    if (_isRunningStep || kIsWeb) return;
    setState(() {
      _isRunningStep = true;
      _lastStepSummary = 'Gravando 3 segundos com motor [$_engineMode]... Fale no microfone!';
    });
    try {
      final hasPerm = await _recorder.hasPermission();
      if (!hasPerm) {
        await _atualizarLogs();
        if (mounted) {
          setState(() => _lastStepSummary = 'FALHA: Permissão de microfone negada no iOS.');
        }
        return;
      }

      final dir = await getTemporaryDirectory();
      final testPath = '${dir.path}/diag_test_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder.start(
        path: testPath,
        engineMode: _engineMode,
        saveDiagnosticCopy: true,
      );
      await _atualizarLogs();

      for (int i = 1; i <= 3; i++) {
        await Future.delayed(const Duration(seconds: 1));
        await _atualizarLogs();
        if (mounted) {
          setState(() {
            _lastStepSummary = 'Gravando ($i/3s) com [$_engineMode]... Fale no microfone!';
          });
        }
      }

      final savedPath = await _recorder.stop();
      int byteLen = 0;
      if (savedPath != null) {
        final f = File(savedPath);
        if (await f.exists()) {
          byteLen = await f.length();
          await f.delete();
        }
      }
      await _atualizarLogs();
      if (mounted) {
        setState(() {
          _lastStepSummary =
              'Passo 2 OK! Arquivo gerado com $byteLen bytes. Toque no Passo 3 para ouvir.';
        });
      }
    } catch (e) {
      await _atualizarLogs();
      if (mounted) {
        setState(() => _lastStepSummary = 'Erro no Passo 2: $e');
      }
    } finally {
      if (mounted) setState(() => _isRunningStep = false);
    }
  }

  Future<void> _passo3TocarAudioLocal() async {
    if (_isRunningStep) return;
    setState(() {
      _isRunningStep = true;
      _lastStepSummary = 'Reproduzindo último áudio gravado localmente...';
    });
    try {
      final res = await _recorder.playLastLocalRecording();
      await _atualizarLogs();
      if (mounted) {
        setState(() => _lastStepSummary = 'Passo 3:\n$res');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _lastStepSummary = 'Erro no Passo 3: $e');
      }
    } finally {
      if (mounted) setState(() => _isRunningStep = false);
    }
  }

  Future<void> _passo4TestarUrlRemota() async {
    if (_isRunningStep) return;
    final url = IosNativeAudioRecorder.lastUploadedAudioUrl;
    if (url == null || url.isEmpty) {
      setState(() {
        _lastStepSummary =
            'Nenhuma URL de áudio do chat registrada ainda. Envie ou toque em um áudio no chat primeiro.';
      });
      return;
    }
    setState(() {
      _isRunningStep = true;
      _lastStepSummary = 'Testando URL remota do chat no AVPlayer nativo...';
    });
    try {
      final res = await _recorder.testRemoteAudioUrl(url);
      await _atualizarLogs();
      if (mounted) {
        setState(() => _lastStepSummary = 'Passo 4:\n$res');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _lastStepSummary = 'Erro no Passo 4: $e');
      }
    } finally {
      if (mounted) setState(() => _isRunningStep = false);
    }
  }

  Future<void> _passo5InspecionarCamera() async {
    if (_isRunningStep) return;
    setState(() {
      _isRunningStep = true;
      _lastStepSummary = 'Inspecionando hardware de câmera e janelas UIWindowScene...';
    });
    try {
      final res = await _recorder.inspectCameraSystem();
      await _atualizarLogs();
      if (mounted) {
        setState(() => _lastStepSummary = 'Passo 5:\n$res');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _lastStepSummary = 'Erro no Passo 5: $e');
      }
    } finally {
      if (mounted) setState(() => _isRunningStep = false);
    }
  }

  Future<void> _passo6AbrirCameraDireta() async {
    if (_isRunningStep || kIsWeb) return;
    setState(() {
      _isRunningStep = true;
      _lastStepSummary = 'Abrindo Câmera Nativa Direta (AVCaptureSession)...';
    });
    try {
      final path = await _recorder.openDirectNativeCamera();
      await _atualizarLogs();
      if (path != null && path.isNotEmpty) {
        final file = File(path);
        final len = await file.exists() ? await file.length() : 0;
        if (mounted) {
          setState(() {
            _lastStepSummary = 'Passo 6 OK! Foto capturada ($len bytes) em:\n$path';
          });
        }
        if (widget.onSendCapturedPhoto != null && await file.exists()) {
          await widget.onSendCapturedPhoto!(file);
        }
      } else {
        if (mounted) {
          setState(() => _lastStepSummary = 'Passo 6: Câmera direta fechada sem captura.');
        }
      }
    } catch (e) {
      await _atualizarLogs();
      if (mounted) {
        setState(() => _lastStepSummary = 'Erro no Passo 6: $e');
      }
    } finally {
      if (mounted) setState(() => _isRunningStep = false);
    }
  }

  Future<void> _copiarRelatorio() async {
    await _atualizarLogs();
    final texto = [
      '=== AUTEX DIAGNÓSTICO iOS ===',
      'EngineMode: $_engineMode | UseDirectCamera: $_useDirectCamera',
      'LastRecordedBytes: ${IosNativeAudioRecorder.lastRecordedByteSize}',
      'LastAudioUrl: ${IosNativeAudioRecorder.lastUploadedAudioUrl}',
      'Resumo: $_lastStepSummary',
      '--- LOGS (${_logs.length}) ---',
      ..._logs,
    ].join('\n');

    await Clipboard.setData(ClipboardData(text: texto));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Relatório de diagnóstico copiado! Cole no chat para analisarmos.'),
        backgroundColor: Color(0xFF2E7D32),
      ),
    );
  }

  Color _corDaLinha(String line) {
    if (line.contains('ERR') ||
        line.contains('FAIL') ||
        line.contains('ERROR') ||
        line.contains('NEGADA') ||
        line.contains('NENHUMA')) {
      return const Color(0xFFFF6B6B);
    }
    if (line.contains('OK') ||
        line.contains('METER') ||
        line.contains('FILE') ||
        line.contains('DidStartRunning') ||
        line.contains('ativa')) {
      return const Color(0xFF69DB7C);
    }
    if (line.contains('DART-')) {
      return const Color(0xFF74C0FC);
    }
    return const Color(0xFFE9ECEF);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.bug_report, color: AppColors.primaryRed, size: 22),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Diagnóstico iOS — Ponto a Ponto',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: _copiarRelatorio,
                  icon: const Icon(Icons.copy, size: 16, color: Colors.white),
                  label: const Text(
                    'Copiar Logs',
                    style: TextStyle(color: Colors.white, fontSize: 12),
                  ),
                  style: TextButton.styleFrom(
                    backgroundColor: AppColors.primaryRed,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white70),
                  onPressed: () => Navigator.pop(context),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Seletores de modo de Áudio e Câmera
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF1E2227),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Motor de Gravação de Áudio (iOS):',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _chipModo('aacRecorder', '1. AVAudioRecorder (AAC)'),
                      _chipModo('audioEngine', '2. AVAudioEngine (Tap)'),
                      _chipModo('wavRecorder', '3. LinearPCM (Sem AAC)'),
                    ],
                  ),
                  const Divider(color: Colors.white12, height: 14),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Usar Câmera Nativa Direta (AVCaptureSession) no botão "Tirar foto"',
                          style: TextStyle(color: Colors.white, fontSize: 12),
                        ),
                      ),
                      Switch(
                        value: _useDirectCamera,
                        activeThumbColor: AppColors.primaryRed,
                        onChanged: _alterarCameraDireta,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),

            // Botões de teste ponto a ponto
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _botaoPasso('1. Inspecionar Áudio', Icons.tune, _passo1InspecionarAudio),
                  const SizedBox(width: 6),
                  _botaoPasso('2. Gravar 3s (Teste)', Icons.mic, _passo2Gravar3Segundos),
                  const SizedBox(width: 6),
                  _botaoPasso('3. ▶ Ouvir Local', Icons.volume_up, _passo3TocarAudioLocal),
                  const SizedBox(width: 6),
                  _botaoPasso('4. ▶ Testar URL Chat', Icons.cloud_queue, _passo4TestarUrlRemota),
                  const SizedBox(width: 6),
                  _botaoPasso('5. Inspecionar Câmera', Icons.info_outline, _passo5InspecionarCamera),
                  const SizedBox(width: 6),
                  _botaoPasso('6. Abrir Câmera Direta', Icons.camera_alt, _passo6AbrirCameraDireta),
                ],
              ),
            ),
            const SizedBox(height: 8),

            // Resumo do último passo executado
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF1A2634),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF339AF0).withValues(alpha: 0.4)),
              ),
              child: Text(
                _lastStepSummary,
                style: const TextStyle(
                  color: Color(0xFF74C0FC),
                  fontSize: 11.5,
                  fontFamily: 'Courier',
                ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(height: 8),

            // Cabeçalho do console
            Row(
              children: [
                Text(
                  'Console Ponto a Ponto (${_logs.length} eventos)',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: _atualizarLogs,
                  child: const Text('Atualizar', style: TextStyle(fontSize: 12)),
                ),
                TextButton(
                  onPressed: () async {
                    await _recorder.clearAllLogs();
                    await _atualizarLogs();
                  },
                  child: const Text(
                    'Limpar',
                    style: TextStyle(fontSize: 12, color: Colors.orangeAccent),
                  ),
                ),
              ],
            ),

            // Lista de logs
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF0B0D0F),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white12),
                ),
                child: _logs.isEmpty
                    ? const Center(
                        child: Text(
                          'Nenhum log registrado ainda.',
                          style: TextStyle(color: Colors.white38, fontSize: 12),
                        ),
                      )
                    : ListView.builder(
                        itemCount: _logs.length,
                        itemBuilder: (ctx, index) {
                          // Mostra o mais recente no topo para facilitar leitura no iPhone
                          final line = _logs[_logs.length - 1 - index];
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: SelectableText(
                              line,
                              style: TextStyle(
                                color: _corDaLinha(line),
                                fontSize: 11,
                                fontFamily: 'Courier',
                                height: 1.25,
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chipModo(String modo, String label) {
    final selecionado = _engineMode == modo;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          color: selecionado ? Colors.white : Colors.white70,
          fontSize: 11,
          fontWeight: selecionado ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      selected: selecionado,
      selectedColor: AppColors.primaryRed,
      backgroundColor: const Color(0xFF2B3036),
      onSelected: (_) => _alterarEngine(modo),
    );
  }

  Widget _botaoPasso(String label, IconData icon, VoidCallback onTap) {
    return ElevatedButton.icon(
      onPressed: _isRunningStep ? null : onTap,
      icon: Icon(icon, size: 15, color: Colors.white),
      label: Text(
        label,
        style: const TextStyle(color: Colors.white, fontSize: 11.5),
      ),
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF2B3036),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: Colors.white24),
        ),
      ),
    );
  }
}
