// Widget flow: verify form validation, guarded saving, and visible recovery
// after storage fails, using a delayed in-memory store instead of SQLite.
import 'dart:async';

import 'package:field_visit/main.dart';
import 'package:field_visit/src/database.dart';
import 'package:field_visit/src/visit.dart';
import 'package:field_visit/src/visit_cubit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

class _UnusedDatabase implements Database {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ControlledStore extends SqliteVisitStore {
  _ControlledStore() : super(_UnusedDatabase());

  final visits = <Visit>[];
  final insertResult = Completer<void>();
  int insertCalls = 0;

  @override
  Future<List<Visit>> all() async => [...visits];

  @override
  Future<void> insert(Visit visit) async {
    insertCalls++;
    // Keep the write pending so the test can inspect the saving state first.
    await insertResult.future;
    visits.add(visit);
  }
}

class _VisitListCubit extends VisitCubit {
  _VisitListCubit(super.store, List<Visit> visits) {
    emit(VisitState(visits: visits, loading: false));
  }
}

void main() {
  testWidgets(
      'validates required fields and preserves input after a save error',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _ControlledStore();
    final cubit = VisitCubit(store);
    addTearDown(cubit.close);
    // Mount the real form with a store whose writes are controlled by this test.
    await tester.pumpWidget(BlocProvider.value(
      value: cubit,
      child: const MaterialApp(home: LogVisitPage()),
    ));

    // Scroll the save action into view before exercising form submission.
    Future<void> tapSave() async {
      final save = find.text('Save visit');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pump();
    }

    // Missing required fields should show validation errors without writing.
    await tapSave();
    expect(
        find.text('Enter the shop name', skipOffstage: false), findsOneWidget);
    expect(find.text('Select an outcome', skipOffstage: false), findsOneWidget);
    expect(store.insertCalls, 0);

    // Complete the form, then submit and verify the in-progress safeguards.
    final shop = find.widgetWithText(TextFormField, 'Shop name');
    await tester.ensureVisible(shop);
    await tester.enterText(shop, 'Demo Market');
    final outcome = find.widgetWithText(ChoiceChip, 'Completed');
    await tester.ensureVisible(outcome);
    await tester.tap(outcome);
    await tester.pumpAndSettle();

    await tapSave();
    expect(find.text('Saving…'), findsOneWidget);
    expect(
        tester
            .widget<PopScope>(
                find.byWidgetPredicate((widget) => widget is PopScope))
            .canPop,
        isFalse);
    expect(
        tester.widget<TextFormField>(find.byType(TextFormField).first).enabled,
        isFalse);
    expect(store.insertCalls, 1);

    // Fail the delayed write and confirm the error is visible while the draft remains.
    store.insertResult.completeError(StateError('Disk unavailable'));
    await tester.pumpAndSettle();
    expect(
        find.text('Could not save visit. Please check storage and try again.'),
        findsOneWidget);
    final shopField = find.byType(TextFormField, skipOffstage: false).first;
    expect(tester.widget<TextFormField>(shopField).controller!.text,
        'Demo Market');
  });

  testWidgets('asks before discarding a draft', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => const LogVisitPage(),
            )),
            child: const Text('Open form'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open form'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Draft Shop');
    await tester.pump();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Discard this visit?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('Draft Shop'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Open form'), findsOneWidget);
  });

  testWidgets('waiting filter includes failures and details show retry history',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final now = DateTime.now();
    final cubit = _VisitListCubit(_ControlledStore(), [
      Visit(
          id: 'pending',
          shop: 'Pending Shop',
          outcome: Outcome.completed,
          note: '',
          createdAt: now),
      Visit(
          id: 'retry',
          shop: 'Retry Shop',
          outcome: Outcome.followUp,
          note: 'Full visit note',
          createdAt: now,
          attempts: 1,
          lastAttemptAt: now,
          nextRetryAt: now.add(const Duration(seconds: 2))),
      Visit(
          id: 'synced',
          shop: 'Synced Shop',
          outcome: Outcome.completed,
          note: '',
          createdAt: now,
          synced: true),
    ]);
    addTearDown(cubit.close);
    await tester.pumpWidget(BlocProvider<VisitCubit>.value(
        value: cubit, child: const FieldVisitApp()));

    await tester.tap(find.widgetWithText(ChoiceChip, 'Waiting'));
    await tester.pumpAndSettle();
    expect(find.text('Pending Shop'), findsOneWidget);
    expect(find.text('Retry Shop'), findsOneWidget);
    expect(find.text('Synced Shop'), findsNothing);

    await tester.tap(find.text('Retry Shop'));
    await tester.pumpAndSettle();
    expect(find.text('Full visit note'), findsOneWidget);
    expect(find.text('Failed attempts · 1'), findsOneWidget);
    expect(find.textContaining('Last attempt ·'), findsOneWidget);
  });
}
