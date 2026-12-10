import 'package:flutter/material.dart';

/// Modo de teste: só existe quando o app é compilado com `--dart-define=DEMO=true`
/// (preview local). Nunca é ligado pelo workflow de deploy, então em produção é `false`.
///
/// No modo de teste:
/// - aparece uma barra no topo para abrir a tela do funcionário sem login;
/// - nada é gravado no Firebase (o app só lê);
/// - as telas visuais de protótipo (escala, previsão de saída) ficam visíveis.
const kDemo = bool.fromEnvironment('DEMO');

/// Qual tela de teste está aberta: 'func' ou null (fluxo normal de login).
final ValueNotifier<String?> demoModo = ValueNotifier<String?>(null);

class DemoBar extends StatelessWidget {
  const DemoBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Material(
          color: const Color(0xFF3B3835),
          child: SafeArea(
            bottom: false,
            child: SizedBox(
              height: 34,
              child: ValueListenableBuilder<String?>(
                valueListenable: demoModo,
                builder: (context, modo, _) {
                  TextButton botao(String texto, String? destino) => TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 30),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          foregroundColor:
                              modo == destino ? Colors.amberAccent : Colors.white70,
                        ),
                        onPressed: () => demoModo.value = destino,
                        child: Text(texto, style: const TextStyle(fontSize: 12)),
                      );
                  return Row(
                    children: [
                      const SizedBox(width: 10),
                      const Text(
                        'TESTE · nada é gravado',
                        style: TextStyle(fontSize: 11, color: Colors.white),
                      ),
                      const Spacer(),
                                      botao('Funcionário', 'func'),
                      botao('Login', null),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: child,
          ),
        ),
      ],
    );
  }
}
