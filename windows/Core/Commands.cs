// SPDX-License-Identifier: GPL-3.0-or-later
//
// The command line, for the tests:
//   devices | mix --meeting m.wav --mic y.wav --copy c.wav [--flat]
//   run --port P [--meeting m.wav] [--mic y.wav] [--flat] [--wait-call | --switch] [--seconds N] [--sleep N] [--copy c.wav] [-v]

using System.Globalization;

namespace Minutes;

/// <summary>Two WAV files in real time, 512 samples at a time like a sound card.</summary>
public sealed class WavSource : ISource
{
    private volatile bool stop;
    private int left;
    public Mixer Mixer { get; }
    public bool Finished => Volatile.Read(ref left) == 0;

    public WavSource((float[] X, double Hz)? meeting, (float[] X, double Hz)? mic, bool flat)
    {
        Track? r = meeting != null ? new() : null, m = mic != null ? new() : null;
        Mixer = new Mixer(r != null ? [r] : [], m, flat);
        double t0 = Clock.Us;
        left = (r != null ? 1 : 0) + (m != null ? 1 : 0);
        if (meeting is { } a) Feed(a.X, a.Hz, t0, r!);
        if (mic is { } b) Feed(b.X, b.Hz, t0, m!);
    }

    private void Feed(float[] x, double hz, double t0, Track t) => new Thread(() =>
    {
        for (int i = 0; i < x.Length && !stop; i += 512)
        {
            int n = Math.Min(512, x.Length - i);
            double wait = t0 + (i + n) / hz * 1e6 - Clock.Us;
            if (wait > 0) Thread.Sleep(TimeSpan.FromMicroseconds(wait));
            t.Put(x.AsSpan(i, n), hz, t0 + i / hz * 1e6);
        }
        Thread.Sleep(150);
        Interlocked.Decrement(ref left);
    }) { IsBackground = true }.Start();

    public void Dispose() => stop = true;
}

public static class Commands
{
    private sealed class One(IPorts real, string port) : IPorts
    {
        public IReadOnlyList<KodeUsb> Find() => [new(port, "TEST")];
        public (Opening, ICable?) Open(string p) => real.Open(p);
    }

    public static int Run(string[] a, IPorts ports, Func<Options, ISource?>? live)
    {
        string? Value(string k) { int i = Array.IndexOf(a, k); return i >= 0 && i + 1 < a.Length ? a[i + 1] : null; }
        double Number(string k) => double.TryParse(Value(k), NumberStyles.Float, CultureInfo.InvariantCulture, out var v) ? v : 1e9;
        bool flat = a.Contains("--flat");
        (float[], double)? meeting = Value("--meeting") is { } f1 ? WavFile.Read(f1) : null, mic = Value("--mic") is { } f2 ? WavFile.Read(f2) : null;
        WavCopy? Copy() { if (Value("--copy") is not { } c) return null; File.Delete(c); return new WavCopy(c); }

        switch (a.FirstOrDefault())
        {
            case "devices":
                var k = ports.Find();
                if (k.Count == 0) Console.WriteLine("no Kode connected");
                foreach (var d in k) Console.WriteLine($"{d.Port}  {d.Serial}");
                return 0;
            case "mix":
            {
                using var src = new WavSource(meeting, mic, flat);
                using var c = Copy();
                if (c == null) return 64;
                while (!src.Finished) { c.Write(src.Mixer.Take()); Thread.Sleep(5); }
                Console.WriteLine($"echo path {src.Mixer.Coupling:F1} dB, suppressor {(src.Mixer.RemovingEcho ? "on" : "off")}");
                return 0;
            }
            case "run":
            {
                if (Value("--port") is not { } port) return 64;
                bool wav = meeting != null || mic != null;
                if (!wav && live == null) { Console.WriteLine("this build has no sound card support: give it --meeting or --mic"); return 64; }
                var e = new Engine(new One(ports, port), wav ? _ => new WavSource(meeting, mic, flat) : live!) { FixedPort = true, Copy = Copy, Verbose = a.Contains("-v"), Log = Console.WriteLine };
                State last = new(); bool began = false, over = false; var l = new Lock();
                e.Changed = x =>
                {
                    lock (l)
                    {
                        if (x.Kode != last.Kode) Console.WriteLine($"kode: {x.Kode}");
                        if (x.Recording != last.Recording) Console.WriteLine($"recording: {x.Recording} at {x.Ms} ms");
                        if (x.Notice != last.Notice && x.Notice != Notice.None) Console.WriteLine($"notice: {x.Notice}");
                        if (x.Recording == Recording.Pc) began = true;
                        if (began && x.Recording is Recording.No or Recording.KodeMic && began) over = true;
                        if (x.Notice != Notice.None && !began && x.Recording == Recording.No) over = true;
                        last = x;
                    }
                };
                bool halt = false;
                Console.CancelKeyPress += (_, x) => { x.Cancel = true; halt = true; };
                e.Start();
                long t0 = Environment.TickCount64, tEnd = 0; double Sec() => (Environment.TickCount64 - t0) / 1000.0;
                if (!a.Contains("--wait-call")) { if (a.Contains("--switch")) e.SwitchToPc(); else e.Record(); }
                bool stopped = false, slept = false;
                while (true)
                {
                    Thread.Sleep(20);
                    bool o; lock (l) o = over;
                    if (o && tEnd == 0) tEnd = Environment.TickCount64;
                    if (tEnd != 0 && Environment.TickCount64 - tEnd > 600) break;
                    if (!slept && Sec() > Number("--sleep")) { slept = true; e.Sleep(2000); }
                    if (!stopped && (halt || Sec() > Number("--seconds"))) { stopped = true; e.Stop(); if (!began) break; }
                }
                e.Quit(3000);
                var m = e.Stats;
                Console.WriteLine(FormattableString.Invariant($"pcm16: {m.Frames} units, {m.Bytes / 1024.0 / Math.Max(m.Seconds, 0.001):F1} KB/s on the cable, longest queue {m.LongestQueue} ms, most in flight {m.MostInFlight} bytes, echo path {m.Coupling:F1} dB"));
                return began ? 0 : 3;
            }
            default:
                Console.WriteLine("usage: devices | mix --meeting W --mic W --copy W | run --port P [--meeting W] [--mic W] [--flat] [--wait-call | --switch] [--seconds N] [--sleep N] [--copy W] [-v]");
                return 64;
        }
    }
}
