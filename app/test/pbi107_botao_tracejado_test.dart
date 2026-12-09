import 'package:diario_treino/core/localizacao/material_pt.dart';
import 'package:diario_treino/features/fichas/fichas_repository.dart';
import 'package:diario_treino/features/fichas/plano_models.dart';
import 'package:diario_treino/features/planos/plano_detalhe_screen.dart';
import 'package:diario_treino/features/sessao/sessao_repository.dart';
import 'package:diario_treino/features/sessao/treino_em_andamento.dart';
import 'package:diario_treino/shared/botao_tracejado.dart';
import 'package:diario_treino/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// PBI-107: "Nova ficha" (BotaoTracejado) responde em qualquer ponto do botão
/// e pela ação de toque do nó de semântica (leitor de tela e web com a árvore
/// de semântica ligada, ADR-07). O 	estWidgets já liga a árvore de semântica\n/// (semanticsEnabled: true, o padrão), como o ensureSemantics() do app.

Widget _isolado(VoidCallback aoTocar, {ThemeData? tema}) => MaterialApp(
      theme: tema ?? AppTheme.claro,
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            BotaoTracejado(rotulo: 'Nova ficha', aoTocar: aoTocar),
          ]),
        ),
      ),
    );

/// O centro, as quatro bordas (2 px para dentro) e um canto.
List<(String, Offset)> _pontos(Rect r) => [
      ('centro', r.center),
      ('borda esquerda', Offset(r.left + 2, r.center.dy)),
      ('borda direita', Offset(r.right - 2, r.center.dy)),
      ('borda de cima', Offset(r.center.dx, r.top + 2)),
      ('borda de baixo', Offset(r.center.dx, r.bottom - 2)),
      ('canto', Offset(r.right - 4, r.bottom - 4)),
    ];

void main() {
  for (final nomeTema in ['claro', 'escuro']) {
    testWidgets('tema $nomeTema: responde no centro, nas quatro bordas e no canto',
        (tester) async {
      var toques = 0;
      await tester.pumpWidget(_isolado(() => toques++,
          tema: nomeTema == 'claro' ? AppTheme.claro : AppTheme.escuro));

      final area = tester.getRect(find.byType(BotaoTracejado));
      for (final (nome, ponto) in _pontos(area)) {
        final antes = toques;
        await tester.tapAt(ponto);
        await tester.pump(const Duration(milliseconds: 500));
        expect(toques, antes + 1, reason: 'o toque na $nome não chegou ao botão');
      }
    });
  }

  testWidgets('o nó de semântica é um botão com rótulo e ação de toque', (tester) async {
    var toques = 0;
    await tester.pumpWidget(_isolado(() => toques++));

    final no = find.bySemanticsLabel('Nova ficha');
    expect(tester.getSemantics(no),
        containsSemantics(label: 'Nova ficha', isButton: true, hasTapAction: true));
    // O nó cobre o botão inteiro, não só um filho.
    expect(tester.getSemantics(no).rect.size, tester.getSize(find.byType(BotaoTracejado)));

    tester.semantics.tap(find.semantics.byLabel('Nova ficha'));
    await tester.pump();
    expect(toques, 1);
  });

  group('tela do plano', () {
    final plano = PlanoDetalhe(
      id: 'p1',
      nome: 'Hipertrofia',
      inicio: DateTime(2026, 9, 12),
      emUso: true,
      autor: 'Vitor',
      somenteLeitura: false,
      treinos: [
        for (var i = 0; i < 6; i++)
          TreinoResumo(
              id: 'f$i', nome: String.fromCharCode(65 + i), descricao: null, ordem: i + 1),
      ],
    );

    Future<void> abrir(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          treinoEmAndamentoProvider.overrideWithValue(null),
          planoDetalheProvider.overrideWith((ref, id) async => plano),
          fichaDetalheProvider.overrideWith((ref, id) async => TreinoDetalhe(
              id: id, nome: id, descricao: null, ordem: 1, exercicios: const [])),
          sessoesRecentesProvider.overrideWith((ref) async => const []),
        ],
        child: MaterialApp(
          theme: AppTheme.claro,
          localizationsDelegates: LocalizacoesPt.delegates,
          home: const PlanoDetalheScreen(planoId: 'p1'),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(BotaoTracejado));
      await tester.pumpAndSettle();
    }

    testWidgets('tocar no centro do "Nova ficha" por coordenada abre o diálogo',
        (tester) async {
      await abrir(tester);

      await tester.tapAt(tester.getCenter(find.byType(BotaoTracejado)));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    testWidgets('a ação de toque do nó de semântica abre o diálogo', (tester) async {
      await abrir(tester);

      tester.semantics.tap(find.semantics.byLabel('Nova ficha'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
    });
  });
}
