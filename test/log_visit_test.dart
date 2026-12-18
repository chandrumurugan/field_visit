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
    final outcome = find.byType(DropdownButtonFormField<Outcome>);
    await tester.ensureVisible(outcome);
    await tester.tap(outcome);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Completed').last);
    await tester.pumpAndSettle();

    await tapSave();
    expect(find.text('Saving…'), findsOneWidget);
    expect(tester.widget<PopScope>(find.byType(PopScope)).canPop, isFalse);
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
}
