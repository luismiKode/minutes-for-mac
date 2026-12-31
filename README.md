# Minutes for Mac and Windows

The computer companion for **Minutes**, the meeting recorder for the [Kode Dot](https://kode.diy). It records your online meetings on your Kode: what your computer plays, plus your microphone. It lives in the menu bar (Mac) or next to the clock (Windows) and works with any meeting app. On a Mac, it also copies the recordings from your Kode, and can turn them into text and notes that you and your AI agents can use. Your audio never goes to the internet.

<img src="imagenes/recording.png" width="300" alt="The Mac panel while a meeting is recording"> <img src="imagenes/recording-windows.png" width="300" alt="The Windows panel while a meeting is recording">

| | Download | State |
|---|---|---|
| **Mac** | [DMG](../../releases/tag/v1.4-beta.1) | Beta. Tried on one Mac with Apple silicon, never on an Intel Mac |
| **Windows** | [EXE](../../releases/tag/windows-v0.1-beta.1) | **Untested beta.** Never tried with a real Kode or in a real meeting |

Make a short test recording before you rely on either. If something fails, or if it works, [tell us](../../issues). Everything here is open source: read it, fix it and send a pull request.

# Windows

You need a 64-bit PC with Windows 11 (Windows 10 22H2 should work too, but nobody has tried it), a Kode Dot with **Minutes 0.0.5 or later** from the Kode marketplace ([app.kode.diy](https://app.kode.diy)), and a USB cable that carries data.

1. Download `Minutes-for-Windows.exe` and put it somewhere it can stay. There is nothing to install.
2. Open it. It isn't signed, so Windows may say it protected your PC: click **More info**, then **Run anyway**. If you'd rather not, build it yourself.
3. Look for the pulse next to the clock. It may be behind the arrow.
4. Connect the Kode, open Minutes on it and press its blue button, or click **Record meeting** on your PC. Tell everyone first.

If you unplug the Kode, or the PC goes to sleep, the Kode keeps recording with its own mic, in the same recording. Your headphones keep their sound and volume. A Bluetooth headset's mic is left alone until your meeting uses it, unless it's the only mic there is.

Windows lets only one program at a time use the Kode's USB port. To install apps on your Kode or use another tool, click **Release Kode** first.

## What has been tested on Windows, and what hasn't

| | |
|---|---|
| Recording engine, against a simulated Kode running Minutes' own code | Passed, on a Mac |
| Builds, opens, draws every screen; port code against a simulated port | Passed, on Windows Server 2022 and 2025 |
| Recording the microphone | Passed, with a virtual sound card |
| Recording what the PC plays | **Never heard working.** The virtual card we have gives silence to every recorder, not only to this one |
| A real Kode on a real USB port | **Never** |
| A real meeting, Bluetooth headphones, sleep and wake | **Never** |

The first things to check are that the meeting's audio is in the recording, and that a real Kode doesn't restart when the app connects. `windows/App/SerialPorts.cs` explains why it could.

## Build it on Windows

You need the [.NET 10 SDK](https://dotnet.microsoft.com/download). There are no other dependencies.

```
dotnet publish windows/App -c Release -o out
```

- `windows/Core` is the engine and the mixer, `windows/App` the Windows app, `windows/Cli` the engine alone, for the tests.
- `"out\Minutes for Windows.exe" --cli test-port` checks the port code, and `--cli test-sound` the sound card. It plays a tone for 3 seconds, twice. On a real PC, this is the most useful test you can run for us.
- On a Mac, `MINUTES_APP=out/minutes-cli python3 pruebas/probar.py` runs the engine against the simulated Kode. GitHub also tries on every push, when it has a Mac free.

# Mac

## What you need

- A Mac with macOS 14.2 or later, Apple silicon or Intel.
- A Kode Dot with **Minutes 0.0.5 or later**, from the Kode marketplace ([app.kode.diy](https://app.kode.diy)).
- A USB cable that carries data.

## Install

Download the [DMG](../../releases/tag/v1.4-beta.1). This version isn't notarized by Apple yet, so your Mac blocks it once:

1. Open the DMG and drag Minutes for Mac onto Applications. Open it from there and close the warning.
2. Go to System Settings > Privacy & Security, scroll down to Security and click **Open Anyway**. The button is there for about an hour after you try to open the app.
3. Click Open Anyway again and enter your Mac password.

Apple explains it [here](https://support.apple.com/guide/mac-help/mh40616/mac). If you'd rather not, build it yourself (below).

The app then asks for two permissions: your microphone, and recording the audio your Mac plays.

## Use it

- Connect the Kode, open Minutes on it and press its blue button, or click **Record meeting** on your Mac. Tell everyone first.
- If you unplug the Kode, or your Mac goes to sleep, it keeps recording with its own mic, in the same recording.
- If you connect the Kode in the first 10 seconds of a recording, the Mac joins in. Later than that nothing changes: click **Record this Mac** if you want it.
- Your headphones keep their sound and volume. Bluetooth headphones aren't switched to call mode unless your meeting is already using their mic.
- **With headphones on, your voice comes from the Kode's mic.** This Mac opens no microphone, so your call keeps it to itself. Keep your Kode close to you. It changes by itself if you take them off or put them on halfway. It needs **Minutes 0.0.10 or later** on your Kode; with an older one, or if you pick a microphone in Settings, this Mac uses its own mic. New in 1.4, and not tried yet with real headphones in a real call.
- Your mic is an extra. Without permission for it, this Mac's sound is recorded all the same, the panel says "Your mic is off" and **Turn on my mic** asks for it. A mic you allow during a recording joins from the next one.

### This Mac, or the Kode's mic

The menu bar always says which one it is, with a different icon and word, not just a different colour:

- **Mac 12:34** (red, a laptop): this Mac's sound, and your microphone if you chose it.
- **Mic 12:34** (amber, a Kode): the Kode is recording with its own microphone. What your Mac plays is not in it.
- **No sound from this Mac**: something has been playing for 8 seconds and none of it arrives.

When you press the blue button and this Mac is late or its audio fails, the app tries again by itself during the first 10 seconds of the recording. If your Kode is plugged in and ends up recording with its own mic without you asking for it (setup not finished, the capture fails or stops, the cable comes out), the panel says "Not recording this Mac", why, and what to press, and macOS shows a notification. Without permission for notifications, the panel opens once. If you turned off "Use this Mac's audio when I record on my Kode", that is your choice and there is no warning.

macOS doesn't say whether an app may hear the Mac, so Minutes tests it: "Allow and test" in the panel, in Settings or in the welcome window plays a short sound and listens for it. An update can lose the permission; then the panel asks you to test again.

Minutes for Mac shares the USB port. When another tool opens it, the app lets go and comes back later. During a recording it keeps the port to itself.

## Your recordings, on your Mac

Connect the Kode and the recordings your Mac doesn't have yet are copied to `Documents/Minutes`, one folder each. You can change the folder or turn this off in Settings.

- It works from the Kode's menu or with Minutes open. It waits while you record.
- Unplug whenever you like. The next time, it carries on from where it stopped.
- They are the untouched originals. Since **Minutes 0.0.8**, the Kode also turns down the rubbing and knocks of handling it, but only when you listen on the Kode. The text is made from the original too: in our test, Whisper understood it better than the cleaned-up version.
- Nothing is deleted on either side. A recording you delete from your Mac isn't copied again.

### Names and tags with Claude

Off until you turn on **Name and tag them with Claude** in Settings. Each recording gets a title, a summary, tags and, when they were really said, the decisions, tasks and open questions. `Minutes.html` in the same folder lets you search and play them all. If a recording has no name on the Kode, the title goes there too, the next time you open Minutes on it with the cable connected. That last part needs **Minutes 0.0.6 or later**. Names you wrote yourself are never changed.

It needs three things on your Mac:

1. [Claude Code](https://claude.com/claude-code), signed in. It uses your own account and its limits.
2. whisper.cpp: `brew install whisper-cpp`.
3. A Whisper model in `~/Library/Application Support/Minutes for Mac/`. We recommend [`ggml-large-v3-turbo-q5_0.bin`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin) (574 MB). This puts it in place:

```
mkdir -p ~/Library/"Application Support/Minutes for Mac"
curl -L -o ~/Library/"Application Support/Minutes for Mac"/ggml-large-v3-turbo-q5_0.bin https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin
```

**Coming from `ggml-small-q5_1.bin`?** Just add the large one. Since 1.2, with several models there, the app uses the best: large, then medium, then small.

In a small test (one person, one sentence in Spanish, eight ways of holding the Kode), the large model got 19% of the words wrong and the small one 42%. The small model (190 MB) is still an option if your Mac is short of memory.

The recording is turned into text on your Mac. **The text is sent to Claude, the audio isn't.** Ask the people in the meeting before you turn it on.

### Ready for your AI agents

New in 1.2. An agent that wasn't in the meeting (Claude Code or any other that can read files on your Mac) can find it, read it and know what was decided. The app keeps these files in the recordings folder:

- `INDEX.md`: every recording, newest first, with all the pending tasks on top.
- `meeting.md`, in each recording: summary, decisions, tasks, open questions, the moments you flagged on the Kode and everything that was said, with its time. If you edit it by hand, the app leaves it alone. Tick a task and it leaves the pending list.
- `AGENTS.md` and `CLAUDE.md`: how an agent should read the folder, quote a meeting, correct a mistake or transcribe a recording again. They are written once: change them as you like.
- `Vocabulary.txt`: your names and words, one per line, so they are spelled right. It helps Whisper at the start of each audio file, and Claude in the notes. Leave out words that sound almost the same as each other.

To use it, tell your agent where the folder is. For Claude Code, add a line like this to `~/.claude/CLAUDE.md`:

```
- My meetings and voice notes are in ~/Documents/Minutes. When a task depends on something that was said or decided, look there first: start with INDEX.md and follow AGENTS.md.
```

To transcribe an old recording again with a better model, delete its `.txt` and its `.notes.json`, and leave the app running. It takes a minute or two for a short one.

**Know its limits.** It only tells speakers apart with the [speakers model](#speakers), and it can mix them up. The text has mistakes: check names, numbers and dates before you act on them. An agent that reads a meeting sends that text to its own provider. With names and tags off, nothing is transcribed.

## Speakers

With the speakers model, each line of a transcript says who is talking: `[12:34] Ana: …`. Voices start as `Person 1`, `Person 2`… and Claude gives one a name only when the conversation shows it (they introduce themselves, or answer when called). Without the model, or on an Intel Mac, transcripts come from whisper.cpp and don't say who speaks.

1. Get the file `Q8_0` (987 MB) from [Hugging Face](https://huggingface.co/handy-computer/MOSS-Transcribe-Diarize-gguf) (MOSS-Transcribe-Diarize, Apache-2.0).
2. Put it, with its name starting with `MOSS-Transcribe-Diarize` and ending in `.gguf`, in `~/Library/Application Support/Minutes for Mac/`.
3. Settings shows "Tells speakers apart". It applies to new transcripts. The app never downloads anything by itself.

It runs on this Mac with [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp) (MIT), which is inside the app. Long recordings are heard in pieces of 17 minutes (10 with less than 16 GB of memory) that overlap by 2, and the voices of each piece are matched with the ones before. A voice that stays quiet during the overlap can come back as a new person. Count on it mixing up voices with noise or people talking at once. If it fails, the recording is transcribed with whisper.cpp, when that is installed. Starting a recording pauses all this: the pieces already heard are kept in `<id>.windows`, and it carries on from there.

**A wrong name?** In the recording's `<id>.notes.json`, change `name` under `speakers` (leave `label` and `written`). Within a minute the transcript, `meeting.md`, `INDEX.md` and `Minutes.html` use it, without calling Claude or transcribing again. If you had edited `meeting.md` by hand, delete it to get a new one.

## Build it

You need Apple's command line tools (`xcode-select --install`).

- `./build.sh` makes the app and the DMG in `build/`. It signs with a Developer ID certificate if there is one, and notarizes if `NOTARY_PROFILE` is set. It first runs `./moss.sh`, which needs git, cmake and a network connection the first time.
- `FIRMA_LOCAL=1 ./build.sh` also leaves a copy in `build/local/` signed with your "Apple Development" certificate, so your own Mac keeps the permissions between builds. Never share that copy: the certificate has your name.
- `python3 pruebas/probar.py` tests the app against a fake Kode in about a minute, unplugging it halfway through copies too, with no sound and no permissions. It needs `numpy` and `scipy`.
- `python3 pruebas/catalogo.py` tests the text, the speakers and the notes with a fake Whisper, a fake speakers model and a fake Claude.
- `"build/Minutes for Mac.app/Contents/MacOS/Minutes for Mac" --cli catalogue <folder>` goes through a folder once, with no windows.

`Sources/` is the app. `kode/` is a copy of the parts of Minutes that talk to the Mac, for the tests. Comments in the code are in Spanish.

## License

[GPL-3.0-or-later](LICENSE).
