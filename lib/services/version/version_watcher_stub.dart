// Usado fora da web (Android/iOS). Não tem página pra recarregar, então
// esta função nunca é chamada de verdade nesses casos (VersionWatcher.start
// já retorna cedo quando !kIsWeb) — existe só pra satisfazer o import
// condicional e permitir que o app mobile compile normalmente.
void recarregarPagina() {}