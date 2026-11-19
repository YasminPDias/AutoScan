import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'ios_native_audio_recorder.dart';
import 'logger_service.dart';

/// Um unico AudioPlayer para a tela inteira.
///
/// A versao anterior instanciava um AudioPlayer por bolha dentro de uma
/// ListView.builder. Cada instancia aloca um player nativo; uma conversa com
/// 30 audios abria 30 players simultaneos, acima do limite de MediaPlayer no
/// Android. Alem disso, sem `key` nas bolhas o State era reaproveitado por
/// posicao — mensagem nova entrava em index 0, deslocava todas as outras, e a
/// bolha passava a tocar o audio de outra mensagem.
class AudioPlayerController extends ChangeNotifier {
  final AudioPlayer _player = AudioPlayer();

  String? _mensagemId;
  bool _tocando = false;
  Duration _posicao = Duration.zero;
  Duration _duracao = Duration.zero;
  bool _disposed = false;

  String? get mensagemId => _mensagemId;
  bool get tocando => _tocando;
  Duration get posicao => _posicao;
  Duration get duracao => _duracao;

  bool estaTocando(String id) => _mensagemId == id && _tocando;
  bool estaAtiva(String id) => _mensagemId == id;

  AudioPlayerController() {
    _player.onPlayerStateChanged.listen((s) {
      _tocando = s == PlayerState.playing;
      IosNativeAudioRecorder.addFlutterLog(
        'DART-PLAYER-STATE',
        'state=${s.name} msgId=$_mensagemId duracao=${_duracao.inMilliseconds}ms',
      );
      if (_tocando && _duracao == Duration.zero) {
        _atualizarDuracaoSeNecessario();
      }
      _notificar();
    });
    _player.onDurationChanged.listen((d) {
      IosNativeAudioRecorder.addFlutterLog(
        'DART-PLAYER-DUR',
        'onDurationChanged=${d.inMilliseconds}ms msgId=$_mensagemId',
      );
      if (d > Duration.zero) {
        _duracao = d;
        _notificar();
      }
    });
    _player.onPositionChanged.listen((p) {
      _posicao = p;
      if (_duracao == Duration.zero && p > Duration.zero) {
        _atualizarDuracaoSeNecessario();
      }
      _notificar();
    });
    _player.onPlayerComplete.listen((_) {
      IosNativeAudioRecorder.addFlutterLog(
        'DART-PLAYER-DONE',
        'onPlayerComplete msgId=$_mensagemId',
      );
      _tocando = false;
      _posicao = Duration.zero;
      _notificar();
    });
    _player.onLog.listen(
      (msg) {
        IosNativeAudioRecorder.addFlutterLog('DART-PLAYER-LOG', msg);
      },
      onError: (Object err) {
        IosNativeAudioRecorder.addFlutterLog('DART-PLAYER-ERR', '$err');
      },
    );
  }

  Future<void> _atualizarDuracaoSeNecessario() async {
    try {
      final d = await _player.getDuration();
      if (d != null && d > Duration.zero && _duracao == Duration.zero) {
        _duracao = d;
        IosNativeAudioRecorder.addFlutterLog(
          'DART-PLAYER-GETDUR',
          'getDuration()=${d.inMilliseconds}ms',
        );
        _notificar();
      }
    } catch (_) {}
  }

  Future<void> _configurarSessaoPlayback() async {
    if (kIsWeb) return;
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await IosNativeAudioRecorder().activatePlaybackSession();
      } else {
        await _player.setAudioContext(
          AudioContext(
            iOS: AudioContextIOS(
              category: AVAudioSessionCategory.playback,
              options: const {},
            ),
          ),
        );
      }
    } catch (_) {}
  }

  /// [obterUrl] e chamado de forma preguicosa: se o SAS tiver expirado, o
  /// chamador pode recarregar a mensagem e devolver uma URL nova.
  Future<void> alternar(
    String mensagemId,
    String url, {
    Future<String?> Function()? aoExpirar,
  }) async {
    if (_mensagemId == mensagemId && _tocando) {
      await _player.pause();
      return;
    }

    if (_mensagemId == mensagemId && !_tocando && _posicao > Duration.zero) {
      await _configurarSessaoPlayback();
      await _player.resume();
      return;
    }

    _mensagemId = mensagemId;
    _posicao = Duration.zero;
    _duracao = Duration.zero;
    if (kDebugMode) {
      IosNativeAudioRecorder.lastUploadedAudioUrl = url;
    }
    IosNativeAudioRecorder.addFlutterLog(
      'DART-PLAY-START',
      'alternar play msgId=$mensagemId url=${IosNativeAudioRecorder.sanitizeUrlForLog(url)}',
    );
    _notificar();

    try {
      await _configurarSessaoPlayback();
      await _player.play(UrlSource(url));
      await _atualizarDuracaoSeNecessario();
    } catch (e) {
      loggerService.w('audio falhou, tentando renovar URL: $e');
      IosNativeAudioRecorder.addFlutterLog(
        'DART-PLAY-FAIL-1',
        'Erro play URL inicial: $e',
      );

      // TTL do SAS para audio e de 30 min. Com a tela aberta por mais tempo,
      // a URL congelada em memoria expira.
      final nova = await aoExpirar?.call();
      if (nova == null) {
        _mensagemId = null;
        _tocando = false;
        _notificar();
        return;
      }

      try {
        if (kDebugMode) {
          IosNativeAudioRecorder.lastUploadedAudioUrl = nova;
        }
        await _configurarSessaoPlayback();
        await _player.play(UrlSource(nova));
        await _atualizarDuracaoSeNecessario();
      } catch (e2) {
        loggerService.e('audio indisponivel: $e2');
        IosNativeAudioRecorder.addFlutterLog(
          'DART-PLAY-FAIL-2',
          'Erro play URL renovada: $e2',
        );
        _mensagemId = null;
        _tocando = false;
        _notificar();
      }
    }
  }

  Future<void> buscar(Duration posicao) async {
    if (_mensagemId == null) return;
    await _player.seek(posicao);
  }

  Future<void> parar() async {
    await _player.stop();
    _mensagemId = null;
    _tocando = false;
    _posicao = Duration.zero;
    _notificar();
  }

  void _notificar() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _player.dispose();
    super.dispose();
  }
}