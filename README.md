# ID8NXT Field Visit — Works Without Signal

An offline-first Flutter app for field agents to log shop visits and see today’s visits. Each visit is saved to SQLite before the app tries to sync, so agents can keep working when signal drops.

## Screen recording

[Watch the Field Visit screen recording](artifacts/Field_Visit_Screen_Recording.mov)

## Features

- Log a shop name, outcome, and optional note.
- Attach an optional photo from the camera or photo library.
- View today’s visits and see **Pending sync**, **Retry pending**, or **Synced** on each visit.
- Keep saved visits and retry information across ordinary app restarts.
- Simulate offline mode or a transient sync failure from the app menu.

## Run on Android

Use Flutter stable and an Android emulator or device. The project was checked with Flutter 3.32.5. With the emulator running, open the project root and run:

```sh
flutter run
```

Run `flutter devices` and pass `-d <device-id>` if more than one device is connected. Run `flutter doctor -v` to diagnose SDK setup issues. For iOS on macOS, `bash scripts/bootstrap.sh` generates the missing runner and sets up the camera and photo-library usage descriptions.

## How offline sync works

The app writes each visit to SQLite with a stable UUID. Unsynced rows serve as the retry queue. When connectivity changes or the foreground poll runs, the sync engine checks for eligible visits. A temporary failure saves the next retry time with exponential backoff. The local mock endpoint stores one receipt per UUID, so retrying a visit does not create a duplicate receipt.

Photos are copied into private app storage. The mock endpoint uses the same device database, and photos stay on the device. Automatic retries run while the app is active.

## Tests

```sh
flutter analyze
flutter test
```

Static analysis reported zero issues. The VS Code test runner reported eight passing tests covering sync, retry behavior, and visit form validation and save-error handling.

## What I would do next

I would add Android background sync using a network-constrained WorkManager job so pending visits can retry after connectivity returns even when the app is closed. The job would read pending visits from SQLite and reuse each visit’s UUID to prevent duplicate receipts.
