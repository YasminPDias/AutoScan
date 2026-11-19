import 'package:flutter/material.dart';

/// Botão de navegação esquerda para AppBars de telas aninhadas dentro do
/// `DesktopLayout`.
///
/// No modo padrão (`AppMenuButton()`), exibe voltar quando existe rota anterior
/// na pilha (`Navigator.canPop`), ou o ícone do menu lateral quando a tela foi
/// aberta diretamente pelo Drawer.
///
/// No modo `AppMenuButton.backOrHome()`, exibe sempre a seta de voltar (fazendo
/// `pop` quando possível ou indo para `/home`).
class AppMenuButton extends StatelessWidget {
  final bool alwaysShowBack;

  const AppMenuButton({super.key, this.alwaysShowBack = false});

  const AppMenuButton.backOrHome({super.key}) : alwaysShowBack = true;

  static ScaffoldState? _scaffoldComDrawer(BuildContext context) {
    ScaffoldState? encontrado;
    context.visitAncestorElements((element) {
      if (element is StatefulElement && element.state is ScaffoldState) {
        final state = element.state as ScaffoldState;
        if (state.hasDrawer) {
          encontrado = state;
          return false;
        }
      }
      return true;
    });
    return encontrado;
  }

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.canPop(context);
    if (alwaysShowBack || canPop) {
      return IconButton(
        icon: const Icon(Icons.arrow_back),
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        onPressed: () {
          if (canPop) {
            Navigator.pop(context);
          } else {
            Navigator.pushReplacementNamed(context, '/home');
          }
        },
      );
    }

    return IconButton(
      icon: const Icon(Icons.menu),
      tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
      onPressed: () => _scaffoldComDrawer(context)?.openDrawer(),
    );
  }
}
