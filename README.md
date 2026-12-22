# Minutes for Mac

The Mac companion for **Minutes**, the meeting recorder for the [Kode Dot](https://kode.diy). It records your online meetings on your Kode: what your Mac plays, plus your microphone. It lives in the menu bar and works with any meeting app. Nothing goes to the internet.

<img src="imagenes/recording.png" width="340" alt="The menu bar panel while a meeting is recording">

> **Untested beta.** So far it has only been tried on one Mac with Apple silicon, never on an Intel Mac. Make a short test recording before you rely on it for a real meeting, and [open an issue](../../issues) if something fails.

## What you need

- A Mac with macOS 14.2 or later, Apple silicon or Intel.
- A Kode Dot with **Minutes 0.0.5 or later**, from the Kode marketplace ([app.kode.diy](https://app.kode.diy)).
- A USB cable that carries data.

## Install

Download the DMG from [Releases](../../releases). This version isn't notarized by Apple yet, so your Mac blocks it once:

1. Open the DMG and drag Minutes for Mac onto Applications. Open it from there and close the warning.
2. Go to System Settings > Privacy & Security, scroll down to Security and click **Open Anyway**. The button is there for about an hour after you try to open the app.
3. Click Open Anyway again and enter your Mac password.

Apple explains it [here](https://support.apple.com/guide/mac-help/mh40616/mac). If you'd rather not, build it yourself (below).

The app then asks for two permissions: your microphone, and recording the audio your Mac plays.

## Use it

- Connect the Kode, open Minutes on it and press its blue button, or click **Record meeting** on your Mac. Tell everyone first.
- If you unplug the Kode, or your Mac goes to sleep, it keeps recording with its own mic, in the same recording.
- If you connect the Kode in the first 10 seconds of a recording, the Mac joins in. Later than that nothing changes: click **Switch to Mac audio** if you want it.
- Your headphones keep their sound and volume. Bluetooth headphones aren't switched to call mode unless your meeting is already using their mic.

Minutes for Mac shares the USB port. When another tool opens it, the app lets go and comes back later. During a recording it keeps the port to itself.

## Build it

You need Apple's command line tools (`xcode-select --install`).

- `./build.sh` makes the app and the DMG in `build/`. It signs with a Developer ID certificate if there is one, and notarizes if `NOTARY_PROFILE` is set.
- `python3 pruebas/probar.py` tests the app against a fake Kode in under a minute, with no sound and no permissions. It needs `numpy` and `scipy`.

`Sources/` is the app. `kode/` is a copy of the parts of Minutes that talk to the Mac, for the tests. Comments in the code are in Spanish.

## License

[GPL-3.0-or-later](LICENSE).
