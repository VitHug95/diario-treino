import 'package:diario_treino/features/fichas/fichas_repository.dart';
import 'package:diario_treino/features/fichas/plano_models.dart';
import 'package:diario_treino/features/sessao/registrar_sessao_screen.dart';
import 'package:diario_treino/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Treino livre começa vazio com adicionar e salvar como ficha (PBI-19)',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.claro,
          home: const TreinoLivreScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Treino livre'), findsOneWidget);
    // Começa sem exercícios, com o convite para adicionar.
    expect(find.textContaining('Nenhum exercício ainda'), findsOneWidget);
    expect(find.text('Adicionar exercício'), findsOneWidget);
    // Opção de também salvar como ficha.
    expect(find.text('Salvar também como ficha'), findsOneWidget);
    // Botão de finalizar o treino.
    expect(find.text('FINALIZAR TREINO'), findsOneWidget);
  });

  PlanoDaLista plano({required bool emUso, required bool doProfessor}) => PlanoDaLista(
        id: 'p${emUso ? 1 : 2}${doProfessor ? 1 : 0}',
        nome: 'Plano',
        inicio: DateTime(2026, 11, 1),
        emUso: emUso,
        autor: doProfessor ? 'Prof. Ana' : 'Atleta',
        somenteLeitura: doProfessor,
        quantidadeFichas: 1,
        quantidadeExercicios: 3,
      );

  Future<void> abrir(WidgetTester tester, List<PlanoDaLista> planos) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [planosProvider.overrideWith((ref) async => planos)],
      child: MaterialApp(theme: AppTheme.claro, home: const TreinoLivreScreen()),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('Plano em uso do professor: sem "Salvar também como ficha", com o motivo', (tester) async {
    await abrir(tester, [plano(emUso: true, doProfessor: true), plano(emUso: false, doProfessor: false)]);

    expect(find.text('Salvar também como ficha'), findsNothing);
    expect(find.textContaining('O plano em uso é do seu professor'), findsOneWidget);
  });

  testWidgets('Plano em uso do próprio atleta: a opção continua (mesmo com um do professor fora de uso)',
      (tester) async {
    await abrir(tester, [plano(emUso: true, doProfessor: false), plano(emUso: false, doProfessor: true)]);

    expect(find.text('Salvar também como ficha'), findsOneWidget);
    expect(find.textContaining('O plano em uso é do seu professor'), findsNothing);
  });
}