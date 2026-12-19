# ID8NXT Field Visit — Works Without Signal

An offline-first Flutter app for field agents to log shop visits and see today’s visits. Each visit is saved to SQLite before the app tries to sync, so agents can keep working when signal drops.

## Screen recording

[Watch the updated Field Visit demo](artifacts/Field_Visit_Updated_Demo.mov)

## Features

- See today’s visit, synced, and waiting totals. Filter visits using **All**, **Waiting**, and **Synced**.
- Open a visit to see its full note, photo, sync status, last attempt, and retry timing.
- Log a shop name, choose an outcome, and optionally add a note or take a photo. Replace or remove a photo before saving.
- Keep the save action visible while scrolling. The form confirms local saves and asks before discarding unsaved changes.
- Use **Sync now** when connected, or let the app retry automatically. The demo menu can simulate an outage or fail the next foreground sync.

## Run on Android

Use Flutter stable and an Android emulator or device. The project was checked with Flutter 3.32.5. With the emulator running, open the project root and run:

```sh
flutter run
```

Run `flutter devices` and pass `-d <device-id>` if more than one device is connected. Run `flutter doctor -v` to diagnose SDK setup issues. For iOS on macOS, `bash scripts/bootstrap.sh` generates the missing runner and sets up the camera and photo-library usage descriptions.

## How offline sync works

The app writes each visit to SQLite with a stable UUID. Unsynced rows serve as the retry queue. When connectivity changes or the foreground poll runs, the sync engine checks for eligible visits. A temporary failure saves the next retry time with exponential backoff. The local mock endpoint stores one receipt per UUID, so retrying a visit does not create a duplicate receipt.

Photos are copied into private app storage and remain on the device. The mock endpoint stores receipts in that same database.

On Android, the app also schedules a network-constrained WorkManager job after a local save. The worker reads the same SQLite queue and commits the mock receipt and visit status in one transaction. Android decides when to run the job. To demo background sync, disconnect the device, save a visit, press Home, and restore connectivity. Give the job time to run before reopening the app. Use Home for this scenario, since Android can suspend scheduled work after a force-stop. Simulated offline mode persists until turned off and pauses both sync paths. iOS uses foreground sync.

## Tests

```sh
flutter analyze
flutter test
```

Tests cover offline retention, retry timing, duplicate prevention, form validation and save errors, draft discard, and the Waiting filter and visit details.

## What I would do next

I would replace the local stub with an authenticated backend that accepts the visit UUID as its idempotency key. That would let us verify retries against real network failures and sync visits across devices.
