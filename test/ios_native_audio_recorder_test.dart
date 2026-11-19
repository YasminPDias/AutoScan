import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:autex/services/ios_native_audio_recorder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.autex/native_audio_recorder');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'hasPermission':
          return true;
        case 'isRecording':
          return true;
        case 'start':
          return null;
        case 'stop':
          return '/tmp/audio_test.m4a';
        case 'cancel':
          return null;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('IosNativeAudioRecorder delega chamadas para o canal nativo iOS', () async {
    final recorder = IosNativeAudioRecorder();

    expect(await recorder.hasPermission(), isTrue);
    expect(await recorder.isRecording(), isTrue);

    await recorder.start(path: '/tmp/audio_test.m4a');
    final path = await recorder.stop();
    expect(path, '/tmp/audio_test.m4a');

    await recorder.cancel();

    expect(
      calls.map((c) => c.method).toList(),
      ['hasPermission', 'isRecording', 'start', 'stop', 'cancel'],
    );
    expect(
      calls[2].arguments,
      {'path': '/tmp/audio_test.m4a'},
    );
  });

  test('IosNativeAudioRecorder envia saveDiagnosticCopy apenas quando habilitado e sanitiza URL SAS', () async {
    final recorder = IosNativeAudioRecorder();

    await recorder.start(
      path: '/tmp/diag_test.m4a',
      engineMode: 'audioEngine',
      saveDiagnosticCopy: true,
    );

    expect(calls.single.arguments, {
      'path': '/tmp/diag_test.m4a',
      'engineMode': 'audioEngine',
      'saveDiagnosticCopy': true,
    });

    expect(
      IosNativeAudioRecorder.sanitizeUrlForLog(
        'https://autex.blob.core.windows.net/midias/chat/audio.m4a?sv=2024&sig=secret',
      ),
      'https://autex.blob.core.windows.net/midias/chat/audio.m4a?[redacted]',
    );
    expect(
      IosNativeAudioRecorder.sanitizeUrlForLog(
        'https://autex.blob.core.windows.net/midias/chat/audio.m4a',
      ),
      'https://autex.blob.core.windows.net/midias/chat/audio.m4a',
    );
  });
}
