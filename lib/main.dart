// App flow: open SQLite, start the visit coordinator, and render its state.
// The list shows saved visits; the form validates input and saves optional
// photos locally before asking the coordinator to queue the visit.
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'src/database.dart';
import 'src/visit.dart';
import 'src/visit_cubit.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final store = await SqliteVisitStore.open();
    runApp(BlocProvider(
        create: (_) => VisitCubit(store)..start(),
        child: const FieldVisitApp()));
  } catch (_) {
    runApp(const MaterialApp(
        home: Scaffold(
            body: Center(
                child: Text(
                    'Unable to open local storage. Restart the app to try again.')))));
  }
}

class FieldVisitApp extends StatelessWidget {
  const FieldVisitApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Field Visit',
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff146B60)),
          scaffoldBackgroundColor: const Color(0xffF4F7F5),
          appBarTheme: const AppBarTheme(centerTitle: false),
          useMaterial3: true,
          inputDecorationTheme:
              const InputDecorationTheme(border: OutlineInputBorder()),
        ),
        home: const VisitsPage(),
      );
}

enum _VisitFilter { all, waiting, synced }

class VisitsPage extends StatefulWidget {
  const VisitsPage({super.key});

  @override
  State<VisitsPage> createState() => _VisitsPageState();
}

class _VisitsPageState extends State<VisitsPage> {
  _VisitFilter _filter = _VisitFilter.all;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(context.read<VisitCubit>().resume()),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => BlocBuilder<VisitCubit, VisitState>(
        builder: (context, state) {
          final cubit = context.read<VisitCubit>();
          final today = state.today;
          final syncedToday = today.where((visit) => visit.synced).length;
          final shown = today.where((visit) => switch (_filter) {
                _VisitFilter.all => true,
                _VisitFilter.waiting => !visit.synced,
                _VisitFilter.synced => visit.synced,
              });
          final earlier = state.visits.where(
            (visit) => !visit.synced && !today.contains(visit),
          );
          final date =
              MaterialLocalizations.of(context).formatFullDate(DateTime.now());
          return Scaffold(
            appBar: AppBar(title: const Text('Field Visit'), actions: [
              PopupMenuButton<String>(
                  tooltip: 'Demo controls',
                  onSelected: (value) {
                    if (value == 'offline') {
                      cubit.toggleOffline(!state.demoOffline);
                    }
                    if (value == 'failure') {
                      cubit.toggleFailure(!state.failNext);
                    }
                  },
                  itemBuilder: (_) => [
                        CheckedPopupMenuItem(
                            value: 'offline',
                            checked: state.demoOffline,
                            child: const Text('Simulate offline')),
                        CheckedPopupMenuItem(
                            value: 'failure',
                            checked: state.failNext,
                            child: const Text('Fail next sync')),
                      ]),
            ]),
            floatingActionButton: FloatingActionButton.extended(
              onPressed: state.loading
                  ? null
                  : () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => BlocProvider.value(
                          value: cubit, child: const LogVisitPage()))),
              icon: const Icon(Icons.add),
              label: const Text('Log visit'),
            ),
            body: SafeArea(
                child: RefreshIndicator(
              onRefresh: () => cubit.refresh(force: true),
              child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 100),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    Text(date, style: Theme.of(context).textTheme.labelLarge),
                    const SizedBox(height: 6),
                    Text("Today's visits",
                        style: Theme.of(context)
                            .textTheme
                            .headlineMedium
                            ?.copyWith(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 18),
                    Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                            color: const Color(0xff123E38),
                            borderRadius: BorderRadius.circular(20)),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                Icon(state.online ? Icons.wifi : Icons.wifi_off,
                                    color: Colors.white, size: 19),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: Text(
                                        state.online
                                            ? (state.syncing
                                                ? 'Syncing visits…'
                                                : 'Connected')
                                            : 'Offline — visits are saved on this device',
                                        style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w600))),
                              ]),
                              const SizedBox(height: 20),
                              Row(children: [
                                Expanded(
                                    child: _Metric(
                                        value: today.length, label: 'Today')),
                                Expanded(
                                    child: _Metric(
                                        value: syncedToday, label: 'Synced')),
                                Expanded(
                                    child: _Metric(
                                        value: today.length - syncedToday,
                                        label: 'Waiting')),
                              ]),
                            ])),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.tonalIcon(
                        onPressed:
                            state.online && !state.syncing && state.pending > 0
                                ? () => cubit.refresh(force: true)
                                : null,
                        icon: state.syncing
                            ? const SizedBox.square(
                                dimension: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.sync),
                        label: Text(state.syncing ? 'Syncing…' : 'Sync now'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final (filter, label) in const [
                          (_VisitFilter.all, 'All'),
                          (_VisitFilter.waiting, 'Waiting'),
                          (_VisitFilter.synced, 'Synced'),
                        ])
                          ChoiceChip(
                            label: Text(label),
                            selected: _filter == filter,
                            onSelected: (_) => setState(() => _filter = filter),
                          ),
                      ],
                    ),
                    if (state.demoOffline || state.failNext)
                      Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(state.demoOffline
                              ? 'Demo: offline mode enabled'
                              : 'Demo: next sync will fail')),
                    if (state.error != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(state.error!,
                              style: TextStyle(
                                  color: Theme.of(context).colorScheme.error))),
                    const SizedBox(height: 24),
                    if (state.loading)
                      const Center(child: CircularProgressIndicator())
                    else if (shown.isEmpty)
                      Padding(
                          padding: const EdgeInsets.symmetric(vertical: 40),
                          child: Column(children: [
                            Icon(Icons.storefront_outlined,
                                size: 54,
                                color: Theme.of(context).colorScheme.primary),
                            const SizedBox(height: 16),
                            Text(
                                today.isEmpty
                                    ? 'No visits yet'
                                    : 'No matching visits',
                                style: Theme.of(context).textTheme.titleLarge),
                            const SizedBox(height: 6),
                            Text(
                                today.isEmpty
                                    ? 'Log your first shop visit, even without signal.'
                                    : 'Choose another filter to see more visits.',
                                textAlign: TextAlign.center),
                          ]))
                    else
                      ...shown.map((visit) => _VisitCard(visit: visit)),
                    if (_filter != _VisitFilter.synced &&
                        earlier.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const Text('Waiting from earlier days'),
                      ...earlier.map((visit) => _VisitCard(visit: visit)),
                    ],
                  ]),
            )),
          );
        },
      );
}

class _Metric extends StatelessWidget {
  const _Metric({required this.value, required this.label});
  final int value;
  final String label;
  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$value',
            style: const TextStyle(
                color: Colors.white,
                fontSize: 30,
                fontWeight: FontWeight.bold)),
        Text(label,
            style: const TextStyle(color: Color(0xffCCE5DD), fontSize: 12)),
      ]);
}

class _VisitCard extends StatelessWidget {
  const _VisitCard({required this.visit});
  final Visit visit;
  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          final cubit = context.read<VisitCubit>();
          Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => BlocProvider.value(
              value: cubit,
              child: _VisitDetails(id: visit.id),
            ),
          ));
        },
        child: Padding(
            padding: const EdgeInsets.all(16),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (visit.photoPath != null) ...[
                  ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(File(visit.photoPath!),
                          width: 50,
                          height: 50,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const SizedBox(
                              width: 50,
                              height: 50,
                              child: Icon(Icons.broken_image_outlined)))),
                  const SizedBox(width: 12),
                ],
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(visit.shop,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.bold)),
                      Text(visit.outcome.label),
                    ])),
                Text(MaterialLocalizations.of(context)
                    .formatTimeOfDay(TimeOfDay.fromDateTime(visit.createdAt))),
              ]),
              if (visit.note.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(visit.note, maxLines: 2, overflow: TextOverflow.ellipsis)
              ],
              const SizedBox(height: 12),
              _SyncBadge(visit: visit),
              if (!visit.synced && visit.attempts > 0) ...[
                const SizedBox(height: 6),
                const Text('The last sync failed. The app will retry.'),
              ],
            ])),
      ),
    );
  }
}

class _SyncBadge extends StatelessWidget {
  const _SyncBadge({required this.visit});

  final Visit visit;

  @override
  Widget build(BuildContext context) {
    final color =
        visit.synced ? const Color(0xff176940) : const Color(0xff805A14);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(visit.syncLabel,
            style: TextStyle(color: color, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

class _VisitDetails extends StatelessWidget {
  const _VisitDetails({required this.id});

  final String id;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Visit details')),
        body: SafeArea(
          child: BlocBuilder<VisitCubit, VisitState>(
            builder: (context, state) {
              final matches = state.visits.where((visit) => visit.id == id);
              if (matches.isEmpty) {
                return const Center(child: Text('Visit unavailable.'));
              }
              final visit = matches.first;
              final local = MaterialLocalizations.of(context);
              String dateAndTime(DateTime date) =>
                  '${local.formatShortDate(date)} · ${local.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
              return ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Text(visit.shop,
                      style: Theme.of(context).textTheme.headlineMedium),
                  const SizedBox(height: 8),
                  Text(
                      '${visit.outcome.label} · ${dateAndTime(visit.createdAt)}'),
                  const SizedBox(height: 12),
                  Align(
                      alignment: Alignment.centerLeft,
                      child: _SyncBadge(visit: visit)),
                  const SizedBox(height: 20),
                  Text('Note', style: Theme.of(context).textTheme.titleMedium),
                  Text(visit.note.isEmpty ? 'No note added' : visit.note),
                  if (visit.photoPath case final path?) ...[
                    const SizedBox(height: 20),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Image.file(File(path),
                          height: 240,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) =>
                              const Text('Photo unavailable.')),
                    ),
                  ],
                  const SizedBox(height: 24),
                  Text('Sync history',
                      style: Theme.of(context).textTheme.titleMedium),
                  Text(visit.lastAttemptAt == null
                      ? 'Last attempt time unavailable'
                      : 'Last attempt · ${dateAndTime(visit.lastAttemptAt!)}'),
                  Text('Failed attempts · ${visit.attempts}'),
                  if (visit.nextRetryAt case final retry?)
                    Text('Eligible to retry from ${dateAndTime(retry)}'),
                  if (!visit.synced)
                    Text(state.online
                        ? 'This visit is queued for synchronization.'
                        : 'Waiting for a network connection.'),
                ],
              );
            },
          ),
        ),
      );
}

class LogVisitPage extends StatefulWidget {
  const LogVisitPage({super.key});
  @override
  State<LogVisitPage> createState() => _LogVisitPageState();
}

class _LogVisitPageState extends State<LogVisitPage> {
  final _form = GlobalKey<FormState>();
  final _shop = TextEditingController();
  final _note = TextEditingController();
  Outcome? _outcome;
  XFile? _photo;
  bool _saving = false, _picking = false, _confirmingDiscard = false;

  bool get _hasDraft =>
      _shop.text.isNotEmpty ||
      _note.text.isNotEmpty ||
      _outcome != null ||
      _photo != null;

  void _onDraftChanged() => setState(() {});

  Future<void> _confirmDiscard() async {
    if (_saving || _picking || _confirmingDiscard || !_hasDraft) return;
    _confirmingDiscard = true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard this visit?'),
        content: const Text('Your unsaved changes will be lost.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Discard')),
        ],
      ),
    );
    _confirmingDiscard = false;
    if (mounted && discard == true) Navigator.of(context).pop();
  }

  Future<void> _replacePhoto() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(children: [
          ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Camera'),
              onTap: () => Navigator.pop(context, ImageSource.camera)),
          ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Gallery'),
              onTap: () => Navigator.pop(context, ImageSource.gallery)),
        ]),
      ),
    );
    if (mounted && source != null) await _pick(source);
  }

  @override
  void initState() {
    super.initState();
    _shop.addListener(_onDraftChanged);
    _note.addListener(_onDraftChanged);
    unawaited(_recoverImage());
  }

  Future<void> _recoverImage() async {
    if (!Platform.isAndroid) return;
    _picking = true;
    try {
      final response = await ImagePicker().retrieveLostData();
      if (mounted && response.files?.isNotEmpty == true) {
        setState(() => _photo = response.files!.first);
      }
    } catch (_) {
      // The form is still usable if the optional attachment cannot be recovered.
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _pick(ImageSource source) async {
    setState(() => _picking = true);
    try {
      final image = await ImagePicker()
          .pickImage(source: source, maxWidth: 1600, imageQuality: 82);
      if (image != null && mounted) setState(() => _photo = image);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Photo unavailable. You can save without it.')));
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    if (_saving ||
        _picking ||
        !_form.currentState!.validate() ||
        _outcome == null) {
      return;
    }
    final cubit = context.read<VisitCubit>();
    setState(() => _saving = true);
    String? permanentPath;
    try {
      if (_photo != null) {
        final dir = Directory(p.join(
            (await getApplicationDocumentsDirectory()).path, 'visit_photos'));
        await dir.create(recursive: true);
        final ext = p.extension(_photo!.path);
        permanentPath = p.join(
            dir.path, '${const Uuid().v4()}${ext.isEmpty ? '.jpg' : ext}');
        await File(_photo!.path).copy(permanentPath);
      }
      await cubit.add(_shop.text, _outcome!, _note.text, permanentPath);
      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Visit saved on this device.')));
      }
    } catch (_) {
      // Do not delete a copied photo here: a committed visit could already reference it.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Could not save visit. Please check storage and try again.')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _shop.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving && !_picking && !_hasDraft,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) unawaited(_confirmDiscard());
        },
        child: Scaffold(
          appBar: AppBar(
              title: const Text('Log a visit'),
              leading: _saving ? const SizedBox.shrink() : null),
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                Expanded(
                    child: Form(
                        key: _form,
                        child: ListView(
                            padding: const EdgeInsets.all(20),
                            children: [
                              Text('Visit details',
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall
                                      ?.copyWith(fontWeight: FontWeight.bold)),
                              const SizedBox(height: 8),
                              const Text(
                                  'Saved on your phone first, synced when connected.'),
                              const SizedBox(height: 24),
                              TextFormField(
                                  controller: _shop,
                                  enabled: !_saving,
                                  maxLength: 120,
                                  textCapitalization: TextCapitalization.words,
                                  decoration: const InputDecoration(
                                      labelText: 'Shop name',
                                      hintText: 'e.g. Lakshmi Stores'),
                                  validator: (v) =>
                                      v == null || v.trim().isEmpty
                                          ? 'Enter the shop name'
                                          : null),
                              const SizedBox(height: 12),
                              FormField<Outcome>(
                                validator: (value) =>
                                    value == null ? 'Select an outcome' : null,
                                builder: (field) => Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Outcome',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      children: [
                                        for (final outcome in Outcome.values)
                                          ChoiceChip(
                                            label: Text(outcome.label),
                                            selected: field.value == outcome,
                                            onSelected: _saving
                                                ? null
                                                : (_) {
                                                    field.didChange(outcome);
                                                    setState(() =>
                                                        _outcome = outcome);
                                                  },
                                          ),
                                      ],
                                    ),
                                    if (field.errorText case final error?)
                                      Text(error,
                                          style: TextStyle(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .error)),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 20),
                              TextFormField(
                                  controller: _note,
                                  enabled: !_saving,
                                  minLines: 3,
                                  maxLines: 5,
                                  maxLength: 1000,
                                  decoration: const InputDecoration(
                                      labelText: 'Note',
                                      hintText:
                                          'What happened during the visit?'),
                                  textCapitalization:
                                      TextCapitalization.sentences),
                              const SizedBox(height: 12),
                              Text('Shop photo (optional)',
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              const SizedBox(height: 8),
                              if (_photo != null) ...[
                                ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: Image.file(File(_photo!.path),
                                        height: 96,
                                        width: 96,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) =>
                                            const Text(
                                                'Photo preview unavailable.'))),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    TextButton(
                                      onPressed: _saving || _picking
                                          ? null
                                          : _replacePhoto,
                                      child: const Text('Replace'),
                                    ),
                                    TextButton(
                                      onPressed: _saving || _picking
                                          ? null
                                          : () => setState(() => _photo = null),
                                      child: const Text('Remove'),
                                    ),
                                  ],
                                ),
                              ],
                              if (_photo == null)
                                Wrap(spacing: 10, runSpacing: 8, children: [
                                  OutlinedButton.icon(
                                      onPressed: _saving || _picking
                                          ? null
                                          : () => _pick(ImageSource.camera),
                                      icon:
                                          const Icon(Icons.camera_alt_outlined),
                                      label: const Text('Camera')),
                                  OutlinedButton.icon(
                                      onPressed: _saving || _picking
                                          ? null
                                          : () => _pick(ImageSource.gallery),
                                      icon: const Icon(
                                          Icons.photo_library_outlined),
                                      label: const Text('Gallery')),
                                ]),
                            ]))),
                SafeArea(
                  minimum: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                          onPressed: _saving || _picking ? null : _save,
                          icon: _saving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.check),
                          label: Text(_saving ? 'Saving…' : 'Save visit'))),
                ),
              ],
            ),
          ),
        ),
      );
}
