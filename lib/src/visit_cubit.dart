// UI coordination flow: load SQLite first, track connectivity, and refresh the
// durable queue on network changes or foreground polling. New visits are stored
// before any sync attempt; this class publishes queue and retry state to widgets.
import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';
import 'background_sync.dart';
import 'database.dart';
import 'sync_engine.dart';
import 'visit.dart';

class VisitState {
  const VisitState(
      {this.visits = const [],
      this.loading = true,
      this.online = true,
      this.demoOffline = false,
      this.syncing = false,
      this.failNext = false,
      this.error});
  final List<Visit> visits;
  final bool loading, online, demoOffline, syncing, failNext;
  final String? error;
  List<Visit> get today {
    final now = DateTime.now();
    return visits
        .where((v) =>
            v.createdAt.year == now.year &&
            v.createdAt.month == now.month &&
            v.createdAt.day == now.day)
        .toList();
  }

  int get pending => visits.where((v) => !v.synced).length;
}

class VisitCubit extends Cubit<VisitState> {
  VisitCubit(this.store) : super(const VisitState()) {
    gateway =
        LocalStubGateway(store.db, canSend: () => _connected && !_demoOffline);
    engine =
        SyncEngine(store, gateway, online: () => _connected && !_demoOffline);
  }
  final SqliteVisitStore store;
  late final LocalStubGateway gateway;
  late final SyncEngine engine;
  bool _connected = false, _demoOffline = false, _working = false;
  bool _syncing = false;
  bool _refreshRequested = false, _forceRequested = false;
  List<Visit> _records = const [];
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  Timer? _timer;

  void _publish({bool loading = false, String? error}) {
    if (!isClosed) {
      emit(VisitState(
          visits: List.unmodifiable(_records),
          loading: loading,
          online: _connected && !_demoOffline,
          demoOffline: _demoOffline,
          syncing: _syncing,
          failNext: gateway.failNext,
          error: error));
    }
  }

  bool _hasNetwork(List<ConnectivityResult> results) =>
      results.any((r) => r != ConnectivityResult.none);

  // Restore visits before subscribing so the first screen reflects saved data.
  Future<void> start() async {
    try {
      _records = await store.all();
      _demoOffline = await store.isDemoOffline();
      _connected = _hasNetwork(await Connectivity().checkConnectivity());
      if (isClosed) return;
      _subscription = Connectivity().onConnectivityChanged.listen((results) {
        _connected = _hasNetwork(results);
        _publish();
        unawaited(refresh());
      });
      _timer = Timer.periodic(
          const Duration(seconds: 3), (_) => unawaited(refresh()));
      _publish();
      unawaited(BackgroundSync.schedule());
      await refresh();
    } catch (_) {
      _publish(
          error: 'Could not initialize local storage or network monitoring.');
    }
  }

  Future<void> add(
      String shop, Outcome outcome, String note, String? photo) async {
    final visit = Visit(
        id: const Uuid().v4(),
        shop: shop.trim(),
        outcome: outcome,
        note: note.trim(),
        createdAt: DateTime.now(),
        photoPath: photo);
    await store.insert(visit);
    _records = [visit, ..._records.where((v) => v.id != visit.id)];
    _publish(); // Local save is complete before any network attempt.
    unawaited(BackgroundSync.schedule());
    unawaited(refresh());
  }

  bool _changingOffline = false;

  Future<void> toggleOffline(bool value) async {
    if (_changingOffline) return;
    _changingOffline = true;
    try {
      await store.setDemoOffline(value);
      _demoOffline = value;
      _publish();
      if (!value) {
        unawaited(BackgroundSync.schedule());
        unawaited(refresh(force: true));
      }
    } catch (_) {
      _publish(error: 'Could not change the offline simulation.');
    } finally {
      _changingOffline = false;
    }
  }

  Future<void> resume() async {
    try {
      _connected = _hasNetwork(await Connectivity().checkConnectivity());
      await refresh();
    } catch (_) {
      _publish(error: 'Could not check the network connection.');
    }
  }

  void toggleFailure(bool value) {
    gateway.failNext = value;
    _publish();
  }

  Future<void> refresh({bool force = false}) async {
    if (isClosed) return;
    // Coalesce refresh requests received during a sync; preserve manual retry intent.
    if (_working) {
      _refreshRequested = true;
      _forceRequested = _forceRequested || force;
      return;
    }
    _working = true;
    try {
      do {
        final runForce = force || _forceRequested;
        force = false;
        _refreshRequested = false;
        _forceRequested = false;
        _records = await store.all();
        if (isClosed) return;
        final now = DateTime.now();
        if (_connected &&
            !_demoOffline &&
            _records.any((visit) =>
                !visit.synced &&
                (runForce || !(visit.nextRetryAt?.isAfter(now) ?? false)))) {
          _syncing = true;
          _publish();
          await engine.sync(force: runForce);
        }
        _records = await store.all();
      } while (_refreshRequested && !isClosed);
      _working = false;
      _syncing = false;
      _publish();
    } catch (_) {
      _working = false;
      _syncing = false;
      _publish(error: 'Could not refresh visits. Your saved data is retained.');
    } finally {
      _working = false;
      _syncing = false;
    }
  }

  @override
  Future<void> close() async {
    _timer?.cancel();
    await _subscription?.cancel();
    return super.close();
  }
}
