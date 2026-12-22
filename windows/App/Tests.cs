// SPDX-License-Identifier: GPL-3.0-or-later
//
// What can be checked on a Windows PC without a Kode: the port code against a pipe, the USB matching against made-up registry keys,
// the sound card with a tone, and a picture of every screen.

using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;

namespace Minutes.App;

internal static class Tests
{
    private static int bad;
    private static void Say(bool ok, string t) { Console.WriteLine((ok ? "  ok   " : "  BAD  ") + t); if (!ok) bad++; }

    // ---- a tiny Kode behind a named pipe

    private sealed class FakeKode : IDisposable
    {
        private readonly NamedPipeServerStream p = new("minutes-test", PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous, 65536, 65536);
        public int Frames, BadCrc, OutOfOrder, Stops;
        public volatile bool Raw;
        public FakeKode() => new Thread(Run) { IsBackground = true }.Start();
        private void Say(string s) => p.Write(Encoding.ASCII.GetBytes(s));
        public void Blue() => Say("#mx call\r\n");
        private void Run()
        {
            try
            {
                p.WaitForConnection();
                var line = new StringBuilder(); var raw = new List<byte>(); var b = new byte[4096];
                while (true)
                {
                    int n = p.Read(b, 0, b.Length);
                    if (n == 0) return;
                    for (int i = 0; i < n; i++)
                    {
                        if (Raw) { raw.Add(b[i]); continue; }
                        if (b[i] != 10) { line.Append((char)b[i]); continue; }
                        var l = line.ToString(); line.Clear();
                        if (l.Contains("mx_here")) Say("\u001b[0mkode> " + l + "\r\n>ok\r\n");
                        else if (l.Contains("mx_pcm")) { Say(l + "\r\n>ok\r\n#mx ready win=4128\r\n"); Raw = true; }
                        else Say(l + "\r\n>err code=2 msg=name\r\n");
                    }
                    while (raw.Count >= 8)
                    {
                        int len = raw[4] | raw[5] << 8;
                        if (raw[0] != 0xA5 || raw[1] != 0x5A) { BadCrc++; raw.RemoveAt(0); continue; }
                        if (raw.Count < len + 8) break;
                        var f = raw.GetRange(0, len + 8).ToArray(); raw.RemoveRange(0, len + 8);
                        if (Frame.Crc(f.AsSpan(2, len + 4)) != (f[^2] | f[^1] << 8)) BadCrc++;
                        if (f[2] == 1) { if (f[3] != (byte)Frames) OutOfOrder++; Frames++; Say($"#mx ack {Frames}\r\n"); }
                        else { Stops++; Say("#mx end done\r\n"); Raw = false; }
                    }
                }
            }
            catch (Exception x) when (x is IOException or ObjectDisposedException) { }
        }
        public void Dispose() => p.Dispose();
    }

    private sealed class Pipes : IPorts
    {
        public volatile bool There = true;
        public IReadOnlyList<KodeUsb> Find() => There ? [new("pipe", "TEST")] : [];
        public (Opening, ICable?) Open(string _) => new SerialPorts().Open(@"\\.\pipe\minutes-test");
    }

    private static bool Until(Func<bool> f, int ms) { long t = Environment.TickCount64; while (!f()) { if (Environment.TickCount64 - t > ms) return false; Thread.Sleep(10); } return true; }

    public static int Port()
    {
        var tone = new float[48000 * 20]; for (int i = 0; i < tone.Length; i++) tone[i] = 0.2f * MathF.Sin(i * 0.13f);
        State s = new();
        Engine Go(IPorts p) { var e = new Engine(p, _ => new WavSource((tone, 48000), null, true)) { FixedPort = true, Changed = x => s = x, Log = Console.WriteLine }; e.Start(); return e; }
        using (var k = new FakeKode())
        {
            var e = Go(new Pipes());
            Say(Until(() => s.Kode == KodeIs.Ready, 5000), "finds Minutes on the Kode");
            k.Blue();
            Say(Until(() => s.Recording == Recording.Pc, 5000), "the blue button starts the PC's audio");
            Thread.Sleep(4000); e.Stop();
            Say(Until(() => s.Notice == Notice.Saved, 5000), "Stop saves");
            Say(k.BadCrc == 0 && k.OutOfOrder == 0 && k.Stops == 1 && k.Frames is > 115 and < 140, $"{k.Frames} frames in 4 s, {k.BadCrc} damaged, {k.OutOfOrder} out of order");
            e.Quit(3000);
        }
        s = new();
        using (var k = new FakeKode())
        {
            var p = new Pipes(); var e = Go(p);
            Until(() => s.Kode == KodeIs.Ready, 5000); e.Record();
            Say(Until(() => s.Recording == Recording.Pc && k.Frames > 20, 5000), "Record starts");
            p.There = false; k.Dispose();
            Say(Until(() => s.Notice == Notice.Unplugged && s.Recording == Recording.No, 3000), "unplugged while recording: says so");
            e.Quit(3000);
        }
        Say(new SerialPorts().Open("COM250") is (Opening.Failed, null), "a port that isn't there fails quietly");
        return bad;
    }

    public static int Registry_()
    {
        const string root = @"Software\MinutesForWindowsTest";
        Registry.CurrentUser.DeleteSubKeyTree(root, false);
        try
        {
            using var r = Registry.CurrentUser.CreateSubKey(root);
            void Put(string dev, string inst, string? port, string? prefix)
            {
                using var k = r.CreateSubKey($@"{dev}\{inst}");
                if (prefix != null) k.SetValue("ParentIdPrefix", prefix);
                if (port != null) { using var p = k.CreateSubKey("Device Parameters"); p.SetValue("PortName", port); }
            }
            Put("VID_303A&PID_1001", "aa:bb:cc:00:00:01", null, "6&1a2b3c&0");
            Put("VID_303A&PID_1001", "aa:bb:cc:00:00:02", null, "6&9f9f9f&0");
            Put("VID_303A&PID_1001&MI_00", "6&1a2b3c&0&0000", "COM5", null);
            Put("VID_303A&PID_1001&MI_00", "6&9f9f9f&0&0000", "COM6", null);          // seen once, not here now
            Put("VID_303A&PID_4001", "KODE0TEST", "COM7", null);                     // a single-interface device
            Put("VID_1A86&PID_7523", "5&111&0&2", "COM8", null);                     // someone else's adapter
            var k = SerialPorts.Match(r, new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "COM5", "COM7", "COM8" });
            Say(k.Count == 2 && k.Contains(new("COM5", "AA:BB:CC:00:00:01")) && k.Contains(new("COM7", "KODE0TEST")), "finds the Kodes, with their serial numbers: " + string.Join(", ", k));
        }
        finally { Registry.CurrentUser.DeleteSubKeyTree(root, false); }
        Console.WriteLine("  here: " + string.Join(", ", new SerialPorts().Find()));
        return bad;
    }

    // ---- the real sound card. It plays a tone, so only when asked for

    public static int PlayTone() { Tone(3); return 0; }

    private static unsafe void Tone(int seconds)
    {
        _ = Devices.Enumerator().GetDefaultAudioEndpoint(Devices.Render, Devices.Console, out var d);
        var c = Devices.Activate<IAudioClient>(d!, out _)!;
        Marshal.ThrowExceptionForHR(c.GetMixFormat(out var f));
        int ch = Marshal.ReadInt16(f, 2), hz = Marshal.ReadInt32(f, 4);
        Marshal.ThrowExceptionForHR(c.Initialize(0, 0, 2_000_000, 0, f, 0));
        Marshal.ThrowExceptionForHR(c.GetBufferSize(out var size));
        Marshal.ThrowExceptionForHR(c.GetService(typeof(IAudioRenderClient).GUID, out var p));
        var r = Devices.Wrap<IAudioRenderClient>(p);
        int at = 0, all = hz * seconds; bool on = false;
        while (at < all)
        {
            Marshal.ThrowExceptionForHR(c.GetCurrentPadding(out var full));
            int n = (int)Math.Min(size - full, (uint)(all - at));
            if (n > 0)
            {
                Marshal.ThrowExceptionForHR(r.GetBuffer((uint)n, out var b));
                for (int i = 0; i < n; i++, at++) for (int k = 0; k < ch; k++) ((float*)b)[i * ch + k] = 0.25f * MathF.Sin((float)(2 * Math.PI * 1000 * (at % hz) / hz));
                Marshal.ThrowExceptionForHR(r.ReleaseBuffer((uint)n, 0));
            }
            if (!on) { on = true; Marshal.ThrowExceptionForHR(c.Start()); }
            Thread.Sleep(10);
        }
        Thread.Sleep(300); _ = c.Stop();
    }

    /// <summary>A 3 s tone through the default output, heard back twice: what the PC plays, and the microphone (on a virtual cable, the same tone).</summary>
    public static int Sound(string copy)
    {
        var e = Devices.Enumerator();
        Console.WriteLine("  inputs: " + string.Join(", ", Devices.List().Select(i => i.Name)));
        if (e.GetDefaultAudioEndpoint(Devices.Render, Devices.Console, out var o) >= 0 && o != null && Devices.Activate<IAudioEndpointVolume>(o, out _) is { } v)
        { _ = v.GetMasterVolumeLevelScalar(out var level); _ = v.GetMute(out var mute); Console.WriteLine($"  output: {Devices.NameOf(o)}, volume {level:F2}, mute {mute}"); }
        if (Environment.GetEnvironmentVariable("MINUTES_NO_LOOPBACK") == "1") Console.WriteLine("  NOT TESTED: what the PC plays. This sound card gives silence to other recorders too");
        else Hear("the PC", "pc-" + copy, LiveSource.Only(new Options(WithMic: false)));
        Hear("the microphone", "mic-" + copy, LiveSource.Only(new Options(WithMic: true), meeting: false));
        return bad;
    }

    private static void Hear(string what, string copy, LiveSource src)
    {
        using var _ = src;
        Say(src.AnyAudio, $"{what}: opens");
        var all = new List<short>();
        src.Mixer.Take();
        void Take(int ms) { long t = Environment.TickCount64; while (Environment.TickCount64 - t < ms) { all.AddRange(src.Mixer.Take()); Thread.Sleep(5); } }
        Take(2000);
        new Thread(() => { try { Tone(3); } catch (Exception x) { Console.WriteLine("  the tone failed: " + x.Message); } }) { IsBackground = true }.Start();
        Take(5000);
        Console.WriteLine("  " + src.Describe());
        File.Delete(copy); using (var c = new WavCopy(copy)) c.Write([.. all]);
        // Goertzel at 1 kHz, every 50 ms
        const int W = 800; var on = new List<int>(); double pure = 0;
        for (int i = 0; i + W <= all.Count; i += W)
        {
            double re = 0, im = 0, en = 0;
            for (int j = 0; j < W; j++) { double v = all[i + j] / 32768.0; re += v * Math.Cos(2 * Math.PI * j / 16); im += v * Math.Sin(2 * Math.PI * j / 16); en += v * v; }
            double p = 2 * (re * re + im * im) / W;
            if (p > 0.05) { on.Add(i / W); pure += p / en; }
        }
        double len = on.Count * 0.05;
        Say(Math.Abs(all.Count / 16000.0 - 7) < 0.3, $"{what}: {all.Count / 16000.0:F2} s recorded in 7 s");
        Say(len is > 2.7 and < 3.3, $"{what}: {len:F2} s of a 3 s tone");
        Say(on.Count > 0 && on[^1] - on[0] + 1 - on.Count <= 1, $"{what}: without gaps");
        Say(on.Count > 0 && pure / on.Count > 0.9, $"{what}: {(on.Count > 0 ? pure / on.Count : 0):P0} of the energy is the tone");
    }

    // ---- every screen, light and dark

    public static int Render(string dir)
    {
        Directory.CreateDirectory(dir);
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        KodeUsb a = new("COM5", "AA:BB:CC:00:12:34"), b = new("COM6", "AA:BB:CC:00:56:78");
        State ready = new() { Kodes = [a], Kode = KodeIs.Ready };
        State rec = ready with { Recording = Recording.Pc, Ms = 754_000, Meeting = 0.72f, You = 0.4f };
        Settings on = new() { Started = true, ToldEveryone = true };
        List<(string, State, Settings, Page)> all =
        [
            ("01-first", new(), new(), Page.Main), ("02-no-kode", new(), on, Page.Main), ("03-ready", ready, on, Page.Main), ("04-tell-everyone", ready, on, Page.TellEveryone),
            ("05-recording", rec, on, Page.Main), ("06-long-silent-mic", rec with { Ms = 36_754_000, You = 0, MicSilent = true }, on, Page.Main), ("07-saving", rec with { Recording = Recording.Closing }, on, Page.Main),
            ("08-kode-mic", ready with { Recording = Recording.KodeMic, Ms = 95_000 }, on, Page.Main), ("09-saved", ready with { Notice = Notice.Saved, Ms = 754_000 }, on, Page.Main),
            ("10-unplugged", new() { Notice = Notice.Unplugged, Ms = 754_000 }, on, Page.Main), ("11-two-kodes", new() { Kodes = [a, b], Kode = KodeIs.Choose }, on, Page.Main),
            ("12-released", ready with { Kode = KodeIs.Released }, on, Page.Main), ("13-silent", ready with { Kode = KodeIs.Silent, Notice = Notice.NoAnswer }, on, Page.Main),
            ("14-settings", ready, new() { Started = true, KeepCopy = true, Folder = @"C:\Users\someone\Documents\Meetings" }, Page.Settings),
        ];
        foreach (var dark in new[] { false, true })
        {
            app.ThemeMode = dark ? ThemeMode.Dark : ThemeMode.Light;
            foreach (var (name, s, set, page) in all)
            {
                var p = new Panel(set, dark) { Inputs = [new("x", "Headset Microphone (A rather long device name)")] };
                p.Show(s); p.Go(page);
                // in a window, off screen, so the theme applies
                var w = new Window { Content = p, SizeToContent = SizeToContent.WidthAndHeight, WindowStyle = WindowStyle.None, ShowInTaskbar = false, ShowActivated = false, Left = -5000, Top = -5000, AllowsTransparency = true, Background = Brushes.Transparent };
                w.Show(); w.UpdateLayout();
                app.Dispatcher.Invoke(() => { }, System.Windows.Threading.DispatcherPriority.ApplicationIdle);
                var r = new RenderTargetBitmap((int)Math.Ceiling(p.ActualWidth * 2), (int)Math.Ceiling(p.ActualHeight * 2), 192, 192, PixelFormats.Pbgra32);
                r.Render(p);
                var enc = new PngBitmapEncoder(); enc.Frames.Add(BitmapFrame.Create(r));
                using (var f = File.Create(Path.Combine(dir, $"{name}-{(dark ? "dark" : "light")}.png"))) enc.Save(f);
                w.Close();
            }
        }
        foreach (var (n, c, al, flat) in new[] { ("tray-ready", System.Drawing.Color.White, 255, false), ("tray-recording", System.Drawing.Color.FromArgb(0xE8, 0x3B, 0x4A), 255, false), ("tray-none", System.Drawing.Color.White, 110, true) })
            using (var i = Tray.Pulse(32, c, al, flat)) using (var m = i.ToBitmap()) m.Save(Path.Combine(dir, n + ".png"));
        Console.WriteLine($"{all.Count * 2} screens in {dir}");
        return 0;
    }
}
