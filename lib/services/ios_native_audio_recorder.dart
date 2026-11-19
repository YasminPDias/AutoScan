import 'package:flutter/services.dart';

/// Gravador de áudio nativo para iOS + Ponte de Diagnóstico Ponto a Ponto.
class IosNativeAudioRecorder {
  static const MethodChannel _channel = MethodChannel(
    'com.autex/native_audio_recorder',
  );

  static final List<String> _flutterLogs = <String>[];
  static String? lastUploadedAudioUrl;
  static int? lastRecordedByteSize;
  static String? lastRecordedPath;

  static String sanitizeUrlForLog(String url) {
    final idx = url.indexOf('?');
    return idx == -1 ? url : '${url.substring(0, idx)}?[redacted]';
  }

  static void addFlutterLog(String step, String message) {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    final ms = now.millisecond.toString().padLeft(3, '0');
    final line = '[$hh:$mm:$ss.$ms] [$step] $message';
    _flutterLogs.add(line);
    if (_flutterLogs.length > 300) {
      _flutterLogs.removeRange(0, _flutterLogs.length - 300);
    }
  }

  static List<String> get flutterLogs => List<String>.unmodifiable(_flutterLogs);

  Future<bool> hasPermission() async {
    final granted = await _channel.invokeMethod<bool>('hasPermission');
    return granted ?? false;
  }

  Future<bool> isRecording() async {
    final recording = await _channel.invokeMethod<bool>('isRecording');
    return recording ?? false;
  }

  Future<void> start({
    required String path,
    String? engineMode,
    bool saveDiagnosticCopy = false,
  }) async {
    addFlutterLog('DART-REC-START', 'Chamando start(path: $path, mode: ${engineMode ?? "padrão"})');
    await _channel.invokeMethod<void>('start', <String, dynamic>{
      'path': path,
      if (engineMode != null) 'engineMode': engineMode,
      if (saveDiagnosticCopy) 'saveDiagnosticCopy': true,
    });
  }

  Future<String?> stop() async {
    addFlutterLog('DART-REC-STOP', 'Chamando stop() nativo');
    final path = await _channel.invokeMethod<String>('stop');
    lastRecordedPath = path;
    addFlutterLog('DART-REC-STOP-OK', 'stop() retornou path=$path');
    return path;
  }

  Future<void> cancel() async {
    addFlutterLog('DART-REC-CANCEL', 'Chamando cancel() nativo');
    await _channel.invokeMethod<void>('cancel');
  }

  Future<void> activatePlaybackSession() async {
    try {
      await _channel.invokeMethod<bool>('activatePlaybackSession');
    } catch (e) {
      addFlutterLog('DART-PLAY-SESSION-ERR', 'Erro activatePlaybackSession: $e');
    }
  }

  Future<List<String>> getCombinedLogs() async {
    List<String> nativeLogs = const [];
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('getLogs');
      if (raw != null) {
        nativeLogs = raw.map((e) => e.toString()).toList();
      }
    } catch (e) {
      nativeLogs = ['[ERRO-CANAL] Falha ao ler getLogs nativo: $e'];
    }
    final all = <String>[
      ...nativeLogs,
      ..._flutterLogs,
    ];
    all.sort();
    return all;
  }

  Future<void> clearAllLogs() async {
    _flutterLogs.clear();
    try {
      await _channel.invokeMethod<bool>('clearLogs');
    } catch (_) {}
  }

  Future<Map<String, dynamic>> getConfig() async {
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>('getConfig');
      if (raw != null) {
        return raw.map((k, v) => MapEntry(k.toString(), v));
      }
    } catch (_) {}
    return <String, dynamic>{
      'engineMode': 'aacRecorder',
      'useDirectCamera': false,
    };
  }

  Future<Map<String, dynamic>> setConfig({
    String? engineMode,
    bool? useDirectCamera,
  }) async {
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'setConfig',
        <String, dynamic>{
          if (engineMode != null) 'engineMode': engineMode,
          if (useDirectCamera != null) 'useDirectCamera': useDirectCamera,
        },
      );
      if (raw != null) {
        return raw.map((k, v) => MapEntry(k.toString(), v));
      }
    } catch (e) {
      addFlutterLog('DART-CFG-ERR', 'Erro ao atualizar config: $e');
    }
    return getConfig();
  }

  Future<String> inspectAudioSession() async {
    final res = await _channel.invokeMethod<String>('inspectAudioSession');
    return res ?? 'Sem resposta';
  }

  Future<String> inspectCameraSystem() async {
    final res = await _channel.invokeMethod<String>('inspectCameraSystem');
    return res ?? 'Sem resposta';
  }

  Future<String> playLastLocalRecording() async {
    final res = await _channel.invokeMethod<String>('playLastLocalRecording');
    return res ?? 'Sem resposta';
  }

  Future<String> testRemoteAudioUrl(String url) async {
    final res = await _channel.invokeMethod<String>(
      'testRemoteAudioUrl',
      <String, dynamic>{'url': url},
    );
    return res ?? 'Sem resposta';
  }

  Future<String?> openDirectNativeCamera() async {
    addFlutterLog('DART-DIRECT-CAM', 'Abrindo câmera nativa direta (AVCaptureSession)...');
    final path = await _channel.invokeMethod<String>('openDirectNativeCamera');
    addFlutterLog('DART-DIRECT-CAM-RES', 'Resultado câmera direta: path=$path');
    return path;
  }
}
