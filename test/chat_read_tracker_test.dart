import 'package:flutter_test/flutter_test.dart';
import 'package:autex/services/chat_read_tracker.dart';

void main() {
  setUp(() {
    ChatReadTracker.limpar();
  });

  test('limparConversaAbertaSeIgual só limpa se a conversa ativa ainda for a mesma', () {
    ChatReadTracker.setConversaAberta('conv-A');
    expect(ChatReadTracker.conversaAbertaId, 'conv-A');

    // Simula pushReplacement: conv-B assume como ativa antes do dispose() da conv-A
    ChatReadTracker.setConversaAberta('conv-B');
    expect(ChatReadTracker.conversaAbertaId, 'conv-B');

    // dispose() da conv-A não deve apagar conv-B
    ChatReadTracker.limparConversaAbertaSeIgual('conv-A');
    expect(ChatReadTracker.conversaAbertaId, 'conv-B');

    // dispose() da conv-B limpa normalmente
    ChatReadTracker.limparConversaAbertaSeIgual('conv-B');
    expect(ChatReadTracker.conversaAbertaId, isNull);
  });
}
