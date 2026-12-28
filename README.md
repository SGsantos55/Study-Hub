# Study Hub

An offline-first Android app that keeps your **todos**, **class routine** and **study material** in one place. Everything is stored on your phone. There is no account, no server and no sync.

## Features

- **Todo lists** – create as many named lists as you like (College, Portfolio, Home…). Todos are grouped by date, can have a note and an optional deadline, and can be marked done or reopened.
- **Per-day report** – pick a day and see what is open and what is done, for one list or all of them.
- **Deadline alerts** – an open todo with a deadline raises a notification that stays pending until you mark it read, even if the deadline passed while the app was closed.
- **Optional list password** – when creating a list, switch on *Protect with password*. The list's todos are encrypted on the device (AES-GCM, key derived with PBKDF2) and stay hidden everywhere – the list, the report and alerts – until you unlock it. Wrong passwords trigger an escalating delay (from 30 seconds after 4 tries).
- **Routine** – keep one PDF or image of your timetable. View it with pinch-to-zoom, replace it or delete it. It works offline.
- **Study Hub** – create a subject, then add web links, attach PDFs (syllabus, notes), write notes in an autosaving notepad, keep photos (save any to the phone gallery), optionally lock a subject with your fingerprint, and dictate notes with on-device speech recognition.
- **Automatic local backup** – set a backup password and choose a folder outside app storage once. Encrypted copies include todos, routine, Study Hub notes, PDFs, and photos, and survive uninstall.

## Install on your phone

You need an Android phone (Android 7.0 / API 24 or newer) and a USB cable.

### Option A: flash over USB with Flutter

1. Install [Flutter](https://docs.flutter.dev/get-started/install) and the Android SDK, then run `flutter doctor` until Android shows no problems.
2. On the phone enable developer mode: **Settings → About phone → tap *Build number* 7 times**.
3. Enable **Settings → Developer options → USB debugging**.
4. Connect the phone with USB, set the USB mode to *File transfer*, and accept the *Allow USB debugging?* prompt.
5. Check that the phone is listed as `device` (not `unauthorized`):

   ```
   adb devices
   ```

6. From the project folder run:

   ```
   flutter pub get
   dart run build_runner build --delete-conflicting-outputs
   flutter run --release
   ```

   Use `--release`. Debug builds are noticeably slower, especially when unlocking a protected list.

### Option B: build an APK and install it

```
flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

You can also copy `app-release.apk` to the phone and open it. Allow *Install unknown apps* for your file manager when asked.

## Build from source

```
git clone https://github.com/SGsantos55/Study-Hub.git
cd Study-Hub
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter build apk --release
```

The APK is written to `build/app/outputs/flutter-apk/app-release.apk`.

Run the checks with:

```
flutter analyze
flutter test
```

## How to use

- **Todos tab** – open *Lists*, tap **+** to create a list (optionally protect it with a password), then open it and add todos. The calendar icon opens the daily report.
- **Routine tab** – tap *Import image or PDF* and pick your timetable.
- **Study Hub tab** – tap **New subject** (switch on *Lock with fingerprint* if you want), open it, then use *Resources* for links and PDFs and *Notes* for your notepad. Tap **Dictate** to insert speech at the cursor; allow microphone access and install an offline speech language pack on Android.
- **Notifications** – allow notifications the first time you save a todo with a deadline. Open an alert from the notification and mark it read to clear it.
- **Backup** – from Lists, tap **Data & Backup**, choose a local folder (for example inside Documents), and set a backup password. Automatic copies start after saved changes settle, with Android background retries. **Back up now** creates an immediate copy; turning automatic backup off does not delete existing copies.
- **Restore after reinstall** – open **Data & Backup → Restore backup**, select a completed `.studyhub-backup` file, enter its backup password, and confirm replacing current data. Then enable automatic backup again. Protected lists still require their original list passwords.

## Privacy

Live data lives in a local SQLite database and the app's private storage. Optional automatic backups are encrypted and saved to your selected external folder; Android cloud backup is disabled. Dictation requests on-device recognition and does not store audio; availability depends on the Android speech service and its offline language pack. Nothing is uploaded by the app.

Uninstalling removes private app data, but completed external backups remain. Android can delay background work, so changes since the last completed backup may be lost. Losing the backup password prevents restore; losing or resetting the phone needs an off-phone copy. Keep 5 recent backups plus one from each of the latest 7 backup days; older copies may contain deleted todos and previous list passwords.

Forgetting a list's password means its todos cannot be recovered; the app warns about this when you set one. A backup does not recover forgotten list passwords. You can erase a list after phone screen-lock verification and set a new password, but its old todos are gone.

## Tech

Flutter, Riverpod, go_router, Drift (SQLite), `cryptography` / `cryptography_flutter`, `flutter_local_notifications`, `pdfx`, `file_picker`, `url_launcher`, `speech_to_text`, `local_auth`, `workmanager`, `flutter_secure_storage`, and an Android document-tree storage plugin.

## Coming soon

New features are on the way. Planned ideas include:

- Reminders tied to your routine
- More Study Hub tools for each subject

Have an idea? Open an issue.
