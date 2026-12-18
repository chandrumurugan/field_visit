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
          scaffoldBackgroundColor: const Color(0xffF5F7F5),
          useMaterial3: true,
          inputDecorationTheme:
              const InputDecorationTheme(border: OutlineInputBorder()),
        ),
        home: const VisitsPage(),
      );
}

class VisitsPage extends StatelessWidget {
  const VisitsPage({super.key});
  @override
  Widget build(BuildContext context) => BlocBuilder<VisitCubit, VisitState>(
        builder: (context, state) {
          final cubit = context.read<VisitCubit>();
          final today = state.today;
          final date =
              MaterialLocalizations.of(context).formatFullDate(DateTime.now());
          return Scaffold(
            appBar: AppBar(title: const Text('Field Visit'), actions: [
              IconButton(
                  tooltip: 'Sync pending visits',
                  onPressed: state.online && !state.syncing
                      ? () => cubit.refresh(force: true)
                      : null,
                  icon: const Icon(Icons.sync)),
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
                                            : 'Offline · saved on device',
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
                                        value:
                                            today.where((v) => v.synced).length,
                                        label: 'Synced today')),
                                Expanded(
                                    child: _Metric(
                                        value: state.pending,
                                        label: 'Pending total')),
                              ]),
                            ])),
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
                    else if (today.isEmpty)
                      Padding(
                          padding: const EdgeInsets.symmetric(vertical: 40),
                          child: Column(children: [
                            Icon(Icons.storefront_outlined,
                                size: 54,
                                color: Theme.of(context).colorScheme.primary),
                            const SizedBox(height: 16),
                            Text('No visits yet',
                                style: Theme.of(context).textTheme.titleLarge),
                            const SizedBox(height: 6),
                            const Text(
                                'Log your first shop visit, even without signal.',
                                textAlign: TextAlign.center),
                          ]))
                    else
                      ...today.map((visit) => _VisitCard(visit: visit)),
                    if (state.visits
                        .any((v) => !v.synced && !today.contains(v))) ...[
                      const SizedBox(height: 16),
                      const Text('Pending from earlier days'),
                      ...state.visits
                          .where((v) => !v.synced && !today.contains(v))
                          .map((v) => _VisitCard(visit: v)),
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
    final label = visit.synced
        ? 'Synced'
        : visit.attempts > 0
            ? 'Retry pending'
            : 'Pending sync';
    final color =
        visit.synced ? const Color(0xff176940) : const Color(0xff805A14);
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      color: Colors.white,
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
              Text(visit.note)
            ],
            const SizedBox(height: 12),
            Row(children: [
              Icon(visit.synced ? Icons.check_circle_outline : Icons.schedule,
                  color: color, size: 16),
              const SizedBox(width: 5),
              Expanded(
                  child: Text(label,
                      style:
                          TextStyle(color: color, fontWeight: FontWeight.w600)))
            ]),
          ])),
    );
  }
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
  bool _saving = false, _picking = false;

  @override
  void initState() {
    super.initState();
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
        canPop: !_saving,
        child: Scaffold(
          appBar: AppBar(
              title: const Text('Log a visit'),
              leading: _saving ? const SizedBox.shrink() : null),
          body: SafeArea(
              child: Form(
                  key: _form,
                  child: ListView(padding: const EdgeInsets.all(20), children: [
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
                        validator: (v) => v == null || v.trim().isEmpty
                            ? 'Enter the shop name'
                            : null),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<Outcome>(
                        value: _outcome,
                        decoration: const InputDecoration(labelText: 'Outcome'),
                        items: Outcome.values
                            .map((o) => DropdownMenuItem(
                                value: o, child: Text(o.label)))
                            .toList(),
                        onChanged: _saving
                            ? null
                            : (o) => setState(() => _outcome = o),
                        validator: (v) =>
                            v == null ? 'Select an outcome' : null),
                    const SizedBox(height: 20),
                    TextFormField(
                        controller: _note,
                        enabled: !_saving,
                        minLines: 3,
                        maxLines: 5,
                        maxLength: 1000,
                        decoration: const InputDecoration(
                            labelText: 'Note',
                            hintText: 'What happened during the visit?'),
                        textCapitalization: TextCapitalization.sentences),
                    const SizedBox(height: 12),
                    Text('Shop photo (optional)',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    if (_photo != null) ...[
                      ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.file(File(_photo!.path),
                              height: 180,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) =>
                                  const Text('Photo preview unavailable.'))),
                      TextButton(
                          onPressed: _saving || _picking
                              ? null
                              : () => setState(() => _photo = null),
                          child: const Text('Remove photo')),
                    ],
                    Wrap(spacing: 10, runSpacing: 8, children: [
                      OutlinedButton.icon(
                          onPressed: _saving || _picking
                              ? null
                              : () => _pick(ImageSource.camera),
                          icon: const Icon(Icons.camera_alt_outlined),
                          label: const Text('Camera')),
                      OutlinedButton.icon(
                          onPressed: _saving || _picking
                              ? null
                              : () => _pick(ImageSource.gallery),
                          icon: const Icon(Icons.photo_library_outlined),
                          label: const Text('Gallery')),
                    ]),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                        onPressed: _saving || _picking ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.check),
                        label: Text(_saving ? 'Saving…' : 'Save visit')),
                  ]))),
        ),
      );
}
