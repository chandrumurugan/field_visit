# Emulator demo recording

Use fictional shop names and a clean Android emulator. Aim for 60–90 seconds.

1. Start the recording with the app connected. Log a visit and show its **Synced** status.
2. Turn off Wi-Fi and mobile data or enable airplane mode, with Wi-Fi also off. Return to the app and confirm its offline status.
3. Log a second visit. Show **Pending sync**.
4. Force-stop the app while still offline and launch it again. Show the second visit still pending.
5. Restore connectivity. Wait for **Synced** without using the sync button.

With the app running, start the recording in another terminal.

```sh
adb shell screenrecord --time-limit 90 /sdcard/field-visit-demo.mp4
```

After at least 60 seconds, stop the recording with Ctrl+C or let it finish. Pull it into the project.

```sh
mkdir -p artifacts
adb pull /sdcard/field-visit-demo.mp4 artifacts/Field_Visit_Demo.mp4
```

For separate QA evidence, arm **Fail next sync** while offline before restoring network. Capture **Retry pending** and its transition to **Synced**. Capture screenshots with `adb exec-out screencap -p > artifacts/<checkpoint>.png`.
