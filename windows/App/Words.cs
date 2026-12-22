// SPDX-License-Identifier: GPL-3.0-or-later

namespace Minutes.App;

internal enum Tone { Quiet, Good, Careful, Red }

internal static class Words
{
    public static string Time(int ms)
    {
        int s = ms / 1000;
        return s >= 3600 ? $"{s / 3600}:{s / 60 % 60:00}:{s % 60:00}" : $"{s / 60}:{s % 60:00}";
    }

    public static (string, Tone) Status(State s, bool mic) => s.Recording switch
    {
        Recording.Opening => ("Getting your Kode ready...", Tone.Quiet),
        Recording.Pc => (mic ? "Meeting audio and your mic" : "Meeting audio", Tone.Red),
        Recording.Closing => ("Saving on your Kode...", Tone.Quiet),
        Recording.KodeMic => ("Your Kode is recording with its own mic", Tone.Red),
        _ => s.Kode switch
        {
            KodeIs.Missing => ("Connect your Kode with a USB cable", Tone.Quiet),
            KodeIs.Choose => ("Choose which Kode to use", Tone.Careful),
            KodeIs.Busy => ("Another program is using your Kode", Tone.Careful),
            KodeIs.Released => ("Your Kode is free for other programs", Tone.Quiet),
            KodeIs.Looking => ("Looking at your Kode...", Tone.Quiet),
            KodeIs.Silent => ("Your Kode isn't answering. Unplug it and plug it back in", Tone.Careful),
            KodeIs.OtherApp => ("Kode connected. Record opens Minutes on it", Tone.Good),
            KodeIs.Old => ("Update Minutes on your Kode", Tone.Careful),
            _ => ("Ready", Tone.Good),
        },
    };

    public static (string Title, string Detail, bool Good) Of(Notice n, int ms)
    {
        var t = Time(ms);
        return n switch
        {
            Notice.Saved => ("Saved on your Kode", $"{t} recorded.", true),
            Notice.StoppedOnKode => ("Saved on your Kode", $"{t} recorded. It was stopped on the Kode.", true),
            Notice.CardFull => ("Your Kode's card is full", $"Recording stopped at {t}. Everything up to there is saved.", false),
            Notice.CardError => ("Your Kode couldn't write to its card", $"Recording stopped at {t}. Check that the card is in place.", false),
            Notice.KodeTookOver => ("Your Kode switched to its own mic", "The audio from this PC stopped arriving. It's still the same recording, with nothing lost.", false),
            Notice.Unplugged => ("Kode unplugged", "It keeps recording with its own mic, in the same recording.", false),
            Notice.Asleep => ("This PC went to sleep", "Your Kode kept recording with its own mic.", false),
            Notice.NoMinutes => ("Minutes isn't on your Kode", "Install it from apps.kode.diy, then try again.", false),
            Notice.Unavailable => ("Your Kode can't record right now", "Open Minutes on its home screen and check that it has a card with free space.", false),
            Notice.NoAudio => ("No audio from this PC", "Check that Windows has a sound output and that desktop apps can use the microphone.", false),
            Notice.NotSetUp => ("Your Kode is recording with its own mic", "Finish setting up Minutes for Windows to use this PC's audio.", false),
            Notice.PortBusy => ("Your Kode is busy", "Another program on this PC is using it. Close it and try again.", false),
            _ => ("Your Kode didn't answer", "Unplug it, plug it back in and try again.", false),
        };
    }
}
