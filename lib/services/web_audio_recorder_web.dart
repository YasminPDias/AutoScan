import 'dart:async';
import 'dart:typed_data';
import 'dart:html' as html;

class WebAudioRecorder {
  html.MediaStream? _stream;
  html.MediaRecorder? _recorder;
  final List<html.Blob> _chunks = [];
  bool isRecording = false;
  String mimeType = 'audio/mp4';
  String fileExtension = 'm4a';

  static String _detectSupportedMimeType() {
    const candidates = [
      'audio/mp4',
      'audio/aac',
      'audio/webm;codecs=opus',
      'audio/webm',
    ];
    for (final candidate in candidates) {
      try {
        if (html.MediaRecorder.isTypeSupported(candidate)) {
          return candidate;
        }
      } catch (_) {}
    }
    return 'audio/webm';
  }

  Future<void> init() async {
    // nothing for now
  }

  Future<void> start() async {
    if (isRecording) return;
    try {
      _stream = await html.window.navigator.mediaDevices!.getUserMedia({
        'audio': true,
      });
      final detected = _detectSupportedMimeType();
      try {
        _recorder = html.MediaRecorder(_stream!, {'mimeType': detected});
        mimeType = detected.split(';').first;
      } catch (_) {
        _recorder = html.MediaRecorder(_stream!);
        mimeType = 'audio/webm';
      }
      fileExtension = mimeType.contains('mp4')
          ? 'm4a'
          : (mimeType.contains('aac') ? 'aac' : 'webm');

      _chunks.clear();
      _recorder!.addEventListener('dataavailable', (event) {
        try {
          final be = event as html.BlobEvent;
          if (be.data != null) _chunks.add(be.data!);
        } catch (_) {}
      });
      _recorder!.start();
      isRecording = true;
    } catch (e) {
      rethrow;
    }
  }

  Future<Uint8List?> stop() async {
    if (!isRecording) return null;
    final completer = Completer<Uint8List?>();
    try {
      _recorder!.addEventListener('stop', (_) async {
        try {
          final blob = html.Blob(_chunks, mimeType);
          final reader = html.FileReader();
          reader.readAsArrayBuffer(blob);
          reader.onLoad.listen((_) {
            final result = reader.result;
            if (result is ByteBuffer) {
              final bytes = Uint8List.view(result);
              completer.complete(bytes);
            } else if (result is List<int>) {
              completer.complete(Uint8List.fromList(result));
            } else {
              completer.complete(null);
            }
          });
          reader.onError.listen((e) {
            completer.completeError(e);
          });
        } catch (e) {
          completer.completeError(e);
        }
      });
      _recorder!.stop();
      _stream?.getTracks().forEach((t) => t.stop());
      isRecording = false;
    } catch (e) {
      completer.completeError(e);
    }
    return completer.future;
  }

  Future<void> cancel() async {
    if (!isRecording) return;
    try {
      _recorder?.stop();
    } catch (_) {}
    try {
      _stream?.getTracks().forEach((t) => t.stop());
    } catch (_) {}
    _chunks.clear();
    isRecording = false;
  }
}
