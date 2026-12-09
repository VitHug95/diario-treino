// E2E da PBI-100 e da PBI-107: salvar os alvos de um exercício mostra o valor
// novo na ficha logo que a tela de alvos fecha, e o "Nova ficha" do plano
// responde a um toque no centro, contra a stack real (Postgres + API + Auth
// Emulator) num navegador de verdade. Monta o plano, a ficha e o exercício
// pela API (pelos comandos do próprio app) e exerce a parte que importa pela
// interface: ficha → alvos → +3 séries → SALVAR → ficha → plano → Nova ficha.
//
// Mesmo comando do job `e2e`, trocando o --target:
//   flutter drive --driver=test_driver/integration_test.dart \
//     --target=integration_test/alvos_ficha_pbi100_test.dart -d web-server ...
import 'package:diario_treino/app.dart';
import 'package:diario_treino/core/rotas/app_router.dart';
import 'package:diario_treino/features/catalogo/catalogo_repository.dart';
import 'package:diario_treino/features/fichas/editar_alvos_screen.dart';
import 'package:diario_treino/features/fichas/fichas_comandos.dart';
import 'package:diario_treino/features/fichas/fichas_screen.dart';
import 'package:diario_treino/main.dart' as app;
import 'package:diario_treino/shared/botao_tracejado.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Diário do teste: sai em build/integration_response_data.json (também em
  // release, onde a mensagem de falha vem vazia).
  final passos = <String>[];
  void passo(String s) {
    passos.add(s);
    binding.reportData = {'passos': passos};
  }

  List<String> textos(WidgetTester tester) => tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => t.data)
      .whereType<String>()
      .where((s) => s.trim().isNotEmpty)
      .toList();

  Future<void> esperarPor(
    WidgetTester tester,
    Finder condicao, {
    int tentativas = 60,
    String? descricao,
  }) async {
    for (var i = 0; i < tentativas; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      if (condicao.evaluate().isNotEmpty) return;
    }
    final vistos = textos(tester);
    passo('TIMEOUT ${descricao ?? condicao}: $vistos');
    fail(
      'Tempo esgotado esperando por: ${descricao ?? condicao}.\nTextos: $vistos',
    );
  }

  /// A tela de alvos começou a fechar (deixou de ser a rota do topo)? A partir
  /// daí a ficha já aparece por baixo, na animação de saída.
  bool alvosFechando() {
    final tela = find.byType(EditarAlvosScreen).evaluate();
    if (tela.isEmpty) return true;
    return !(ModalRoute.of(tela.first)?.isCurrent ?? false);
  }

  /// Toca em SALVAR e, assim que a tela de alvos começa a fechar, confere a
  /// ficha SEM esperar a rede (PBI-107): o valor novo já tem de estar lá.
  Future<void> salvarEConferir(WidgetTester tester, String esperado, String rotulo) async {
    // A lista é preguiçosa: rola até o SALVAR ser construído.
    await tester.scrollUntilVisible(
      find.text('SALVAR'),
      300,
      scrollable: find
          .ancestor(of: find.text('Séries'), matching: find.byType(Scrollable))
          .first,
    );
    await tester.pump(const Duration(milliseconds: 300));
    passo('tocando SALVAR ($rotulo)');
    await tester.tap(find.text('SALVAR'));
    for (var i = 0; i < 300 && !alvosFechando(); i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(alvosFechando(), isTrue, reason: 'a tela de alvos não fechou ($rotulo)');
    await tester.pump(); // primeiro frame com a ficha por baixo

    // Só os textos da ficha: o resumo da tela de alvos também diz "N séries".
    final naFicha = tester
        .widgetList<Text>(find.descendant(
            of: find.byType(FichasScreen), matching: find.byType(Text)))
        .map((t) => t.data ?? '')
        .where((s) => s.contains('série'))
        .toList();
    passo('$rotulo, ao fechar: $naFicha');
    expect(
      naFicha.any((s) => s.contains(esperado)),
      isTrue,
      reason: 'ao fechar a tela de alvos, a ficha estava com o valor antigo: $naFicha',
    );
    await tester.pump(const Duration(milliseconds: 600)); // fim da animação
  }

  testWidgets('PBI-100/107: alvos novos na ficha ao fechar e "Nova ficha" pelo centro', (
    tester,
  ) async {
    await app.main();
    await tester.pump(const Duration(seconds: 1));
    // Boot + auto-login no emulador + primeira carga.
    await esperarPor(tester, find.byType(DiarioTreinoApp), tentativas: 120);
    await tester.pump(const Duration(seconds: 3));

    final c = ProviderScope.containerOf(
      tester.element(find.byType(DiarioTreinoApp)),
    );
    final comandos = c.read(fichasComandosProvider);

    // Plano, ficha e um exercício do catálogo, pela API real.
    final sufixo = DateTime.now().millisecondsSinceEpoch;
    final planoId = await comandos.criarPlano('PBI100 $sufixo');
    final fichaId = await comandos.adicionarFicha(planoId: planoId, nome: 'A');
    final catalogo = await c
        .read(catalogoRepositoryProvider)
        .buscar(busca: 'Supino reto com barra');
    final exercicio = catalogo.first;
    await comandos.adicionarExercicios(
      treinoId: fichaId,
      exercicioIds: [exercicio.id],
    );

    // Planos → detalhe do plano → ficha, como o atleta faz.
    final router = c.read(routerProvider);
    router.go(Rotas.fichas);
    await tester.pump(const Duration(seconds: 1));
    router.push('${Rotas.planoDetalhe}?id=$planoId');
    await tester.pump(const Duration(seconds: 1));
    router.push('${Rotas.fichaDoPlano}?plano=$planoId&ficha=$fichaId');
    await esperarPor(
      tester,
      find.text(exercicio.nome),
      descricao: 'o exercício na ficha',
    );
    // Exercício recém-adicionado: ainda sem alvos (1 rodada no banco).
    await esperarPor(
      tester,
      find.text('Definir séries e alvos'),
      descricao: 'convite a definir alvos',
    );

    // 1ª rodada: +3 séries e SALVAR.
    await tester.tap(find.text(exercicio.nome));
    await esperarPor(
      tester,
      find.text('Alvos do exercício'),
      descricao: 'tela de alvos',
    );
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.bySemanticsLabel('Mais uma série'));
      await tester.pump(const Duration(milliseconds: 200));
    }
    await salvarEConferir(tester, '4 séries', '1a volta');

    // 2ª rodada, com alvos já existentes (o caso do PO: "4" -> "5"):
    // reabre, sobe para 5 e salva de novo.
    await tester.tap(find.text(exercicio.nome));
    await esperarPor(
      tester,
      find.text('Alvos do exercício'),
      descricao: 'tela de alvos (2ª vez)',
    );
    await tester.tap(find.bySemanticsLabel('Mais uma série'));
    await tester.pump(const Duration(milliseconds: 200));
    await salvarEConferir(tester, '5 séries', '2a volta');

    // PBI-107: de volta ao plano, toca no CENTRO do "Nova ficha" por
    // coordenada (foi esse toque que falhou para o PO), cria a ficha "B" e
    // vê o aviso.
    router.pop();
    final botao = find.widgetWithText(BotaoTracejado, 'Nova ficha');
    await esperarPor(tester, botao, descricao: '"Nova ficha" no plano');
    await tester.ensureVisible(botao);
    await tester.pump(const Duration(milliseconds: 500));
    final centro = tester.getCenter(botao);
    passo('tocando o centro do "Nova ficha" em $centro');
    await tester.tapAt(centro);
    await esperarPor(
      tester,
      find.byType(AlertDialog),
      tentativas: 10,
      descricao: 'diálogo da nova ficha',
    );
    await tester.enterText(
      find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)).first,
      'B',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Salvar')));
    await esperarPor(
      tester,
      find.textContaining('criada'),
      descricao: 'aviso "Ficha criada"',
    );
    passo('aviso: ${textos(tester).where((s) => s.contains('criada')).toList()}');
  });
}
