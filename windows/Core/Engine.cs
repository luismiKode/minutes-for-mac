// SPDX-License-Identifier: GPL-3.0-or-later
//
// The thread that talks to the Kode. At rest it only listens; it sends audio when the person records (here, or with the Kode's blue
// button). A port of Sources/Motor.swift, without support for Minutes 0.0.1.

using System.Diagnostics;

namespace Minutes;

public enum KodeIs { Missing, Choose, Busy, Released, Looking, Silent, OtherApp, Old, Ready }
public enum Recording { No, Opening, KodeMic, Pc, Closing }
public enum Notice
{
    None, Saved, StoppedOnKode, CardFull, CardError, KodeTookOver, Unplugged, Asleep,
    NoMinutes, Unavailable, NoAudio, NoAnswer, PortBusy, NotSetUp,
}

public sealed record Options(bool WithMic = true, string? MicId = null, bool Listen = true, string? Kode = null, bool Allowed = true, bool Release = false);

public sealed record State
{
    public IReadOnlyList<KodeUsb> Kodes { get; init; } = [];
    public KodeIs Kode { get; init; } = KodeIs.Missing;
    public Recording Recording { get; init; } = Recording.No;
    public int Ms { get; init; }
    public float Meeting { get; init; }
    public float You { get; init; }
    public bool MicSilent { get; init; }
    public Notice Notice { get; init; } = Notice.None;
}

public sealed class Stats { public int Frames; public long Bytes; public int LongestQueue, MostInFlight; public double Seconds; public float Coupling; }

/// <summary>Where the audio comes from while recording.</summary>
public interface ISource : IDisposable
{
    Mixer Mixer { get; }
    bool Finished { get; }
}

public sealed class Engine(IPorts ports, Func<Options, ISource?> open)
{
    private enum Want { Record, Switch, Stop, Sleep, Quit }
    private sealed record Request(Want What, ManualResetEventSlim? Done = null);

    public Action<State>? Changed;
    public Action<string>? Log;
    public Func<WavCopy?>? Copy;
    /// <summary>Called on the engine's thread when a recording starts and ends: keeps the PC awake.</summary>
    public Action<bool>? KeepAwake;
    public Stats Stats { get; private set; } = new();
    public bool Verbose;
    public bool FixedPort;                    // tests: the port is there from the start

    private readonly Lock l = new();
    private readonly Queue<Request> requests = [];
    private Options options = new();
    private State s = new(), published = new();
    private Link? link;
    private KodeUsb? usb;
    private long tFind = long.MinValue / 2, tOpen, tProbe = long.MinValue / 2, tPub;
    private string phase = "idle";
    private int phaseMs; private long phaseT;
    private bool called;
    private volatile bool asleep, dead;

    private static long Now => Environment.TickCount64;
    public void Set(Options o) { lock (l) options = o; }
    private Options Opt { get { lock (l) return options; } }
    private void Ask(Request r) { lock (l) requests.Enqueue(r); }
    private Request? Take() { lock (l) return requests.TryDequeue(out var r) ? r : null; }

    public void Record() => Ask(new(Want.Record));
    public void SwitchToPc() => Ask(new(Want.Switch));
    public void Stop() => Ask(new(Want.Stop));
    public void Wake() => asleep = false;
    /// <summary>The PC is about to sleep: tells the Kode, so it goes on with its own mic at once.</summary>
    public void Sleep(int ms) { using var d = new ManualResetEventSlim(); Ask(new(Want.Sleep, d)); d.Wait(ms); }
    public void Quit(int ms) { using var d = new ManualResetEventSlim(); Ask(new(Want.Quit, d)); d.Wait(ms); }
    private static void Tell(ManualResetEventSlim? d) { try { d?.Set(); } catch (ObjectDisposedException) { } }

    public void Start()
    {
        var t = new Thread(() =>
        {
            while (!dead)
            {
                try { Turn(); }
                catch (Exception x) { Log?.Invoke("error: " + x); Release(KodeIs.Looking); s = s with { Recording = Recording.No }; Thread.Sleep(500); }
            }
        }) { IsBackground = true, Name = "minutes.kode", Priority = ThreadPriority.AboveNormal };
        t.Start();
    }

    private void Publish(bool now = false)
    {
        if (s == published) return;
        bool matters = s.Recording != published.Recording || s.Kode != published.Kode || s.Notice != published.Notice || !s.Kodes.SequenceEqual(published.Kodes);
        if (!matters && !now && Now - tPub < 50) return;
        tPub = Now; published = s; Changed?.Invoke(s);
    }

    // ---- at rest

    private void Turn()
    {
        if (asleep)
        {
            Thread.Sleep(200);
            while (Take() is { } q) { if (q.What == Want.Quit) dead = true; Tell(q.Done); }
            return;
        }
        Find();
        if (link is { } p)
        {
            p.Read(60);
            Listen();
            if (!p.Alive) Release(KodeIs.Looking);
            else if (Now - tProbe > (s.Kode == KodeIs.Ready ? 20_000 : 12_000)) Probe();       // and so the Kode knows we're still here
        }
        else Thread.Sleep(100);
        if (s.Recording == Recording.KodeMic) s = s with { Ms = phaseMs + (int)((Now - phaseT) / 1000 * 1000) };
        while (Take() is { } r)
        {
            switch (r.What)
            {
                case Want.Record: Run("start"); break;
                case Want.Switch: Run("switch"); break;
                case Want.Stop: if (s.Recording == Recording.KodeMic) link?.Order("function name=\"mx_stop\""); break;
                case Want.Sleep: asleep = true; Release(KodeIs.Looking); Tell(r.Done); break;
                case Want.Quit: dead = true; Release(KodeIs.Looking); Tell(r.Done); break;
            }
            if (dead) return;
        }
        if (called)
        {
            called = false;
            var o = Opt;
            if (o.Listen && o.Allowed) { Log?.Invoke("the Kode calls"); Run("call"); }
            else if (o.Listen) s = s with { Notice = Notice.NotSetUp };
        }
        Publish();
    }

    private void Release(KodeIs k)
    {
        link?.Close(); link = null;
        tOpen = Now + 500;
        s = s with { Kode = k, Recording = s.Recording == Recording.KodeMic ? Recording.No : s.Recording };
    }

    private void Find()
    {
        if (Now - tFind < 700) return;
        tFind = Now;
        var found = ports.Find();
        if (!found.SequenceEqual(s.Kodes)) s = s with { Kodes = found };
        var o = Opt;
        var pick = found.FirstOrDefault(k => k.Id == o.Kode) ?? (found.Count == 1 ? found[0] : null);
        if (pick != usb)
        {
            if (link != null) Release(KodeIs.Looking);
            usb = pick;
            tOpen = Now + (FixedPort ? 0 : 1200);                    // let it finish showing up
            phase = "idle";
            if (pick != null) s = s with { Kode = KodeIs.Looking, Notice = s.Notice == Notice.Unplugged ? s.Notice : Notice.None };
        }
        if (usb == null) { s = s with { Kode = found.Count == 0 ? KodeIs.Missing : KodeIs.Choose, Recording = Recording.No }; return; }
        // On Windows only one program can have a COM port: while released, others can use the Kode
        if (o.Release) { if (link != null || s.Kode != KodeIs.Released) Release(KodeIs.Released); return; }
        if (s.Kode == KodeIs.Released) s = s with { Kode = KodeIs.Looking };
        if (link == null && Now >= tOpen) Open(usb);
    }

    private void Open(KodeUsb u)
    {
        var (how, cable) = ports.Open(u.Port);
        if (how == Opening.Open) { link = new Link(cable!) { Echo = Verbose ? x => Log?.Invoke("   " + x) : null }; Probe(); }
        else if (how == Opening.Busy) { s = s with { Kode = KodeIs.Busy }; tOpen = Now + 3000; }
        else tOpen = Now + 2000;
    }

    /// <summary>Is Minutes there? Asked again every so often.</summary>
    private void Probe()
    {
        tProbe = Now;
        if (link is not { } p) return;
        switch (p.Order("function name=\"mx_here\" arg=\"2\"").Is)
        {
            case Reply.Ok: s = s with { Kode = KodeIs.Ready }; break;
            case Reply.Error:
                var (r, f) = p.Order("function_list", 3000);
                s = s with { Kode = r == Reply.Ok && f.Any(x => x.Contains("\"mx_start\"")) ? KodeIs.Old : KodeIs.OtherApp };
                break;
            default: if (p.Alive) s = s with { Kode = KodeIs.Silent }; break;
        }
        Listen();
    }

    private bool Phase(string a)
    {
        var t = a.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (t.Length < 3 || t[0] != "rec") return false;
        phase = t[1]; phaseMs = int.TryParse(t[2], out var v) ? v : 0; phaseT = Now;
        return true;
    }

    private void Listen()
    {
        if (link is not { } p) return;
        foreach (var a in p.Notices)
        {
            if (a.StartsWith("hello", StringComparison.Ordinal)) { tProbe = long.MinValue / 2; s = s with { Kode = KodeIs.Looking }; }
            else if (a.StartsWith("call", StringComparison.Ordinal)) called = true;
            else if (Phase(a))
            {
                bool going = s.Notice is Notice.KodeTookOver or Notice.Asleep or Notice.NotSetUp;
                if (phase == "idle") s = s with { Recording = Recording.No, Notice = going || s.Notice == Notice.Unplugged ? Notice.None : s.Notice };
                else s = s with { Recording = Recording.KodeMic, Ms = phaseMs, Notice = going ? s.Notice : Notice.None };
            }
        }
        p.Notices.Clear();
    }

    // ---- recording

    private void Fail(Notice n) { s = s with { Notice = n, Recording = phase == "idle" ? Recording.No : Recording.KodeMic }; Publish(); }

    private void Run(string mode)
    {
        if (usb == null || Opt.Release) return;
        s = s with { Notice = Notice.None };
        if (mode != "call") { s = s with { Recording = Recording.Opening, Ms = 0 }; Publish(); }
        if (link == null) Open(usb);
        if (link == null) { Fail(s.Kode == KodeIs.Busy ? Notice.PortBusy : Notice.NoAnswer); return; }
        if (s.Kode != KodeIs.Ready) Probe();
        if (mode == "start" && s.Kode == KodeIs.OtherApp && !OpenMinutes()) return;
        if (s.Kode != KodeIs.Ready) { Fail(s.Kode == KodeIs.Old ? Notice.Unavailable : Notice.NoAnswer); return; }

        // sound first, it takes a few tenths; the Kode waits
        using var source = open(Opt);
        if (source == null) { Fail(Notice.NoAudio); return; }
        KeepAwake?.Invoke(true);
        try
        {
            WavCopy? copy = null;
            try { copy = Copy?.Invoke(); } catch (Exception x) when (x is IOException or UnauthorizedAccessException) { Log?.Invoke("no copy: " + x.Message); }
            using (copy) Send(mode, source, copy);
            Stats.Coupling = source.Mixer.Coupling;
        }
        finally { KeepAwake?.Invoke(false); }
        tProbe = long.MinValue / 2;
        s = s with { Meeting = 0, You = 0, MicSilent = false };
        Publish(true);
    }

    /// <summary>Only when the person clicked Record and the Kode is in its menu.</summary>
    private bool OpenMinutes()
    {
        var (r, apps) = link!.Order("app_list", 6000);
        if (r != Reply.Ok) { Fail(Notice.Unavailable); return false; }
        if (!apps.Any(a => a.Contains("name=\"acta\""))) { Fail(Notice.NoMinutes); return false; }
        Log?.Invoke("opening Minutes on the Kode");
        if (link.Order("app_run name=\"acta\"", 5000).Is != Reply.Ok) { Fail(Notice.Unavailable); return false; }
        long until = Now + 25_000;
        while (Now < until)
        {
            if (link is { Alive: true } p) p.Read(100);
            else                                                     // the port can go away for a moment between apps
            {
                link?.Close(); link = null;
                Thread.Sleep(300);
                if (ports.Find().FirstOrDefault(k => k.Id == usb!.Id) is { } k)
                {
                    usb = k;
                    var (how, c) = ports.Open(k.Port);
                    if (how == Opening.Open) link = new Link(c!) { Echo = Verbose ? x => Log?.Invoke("   " + x) : null };
                }
                continue;
            }
            if (Now - tProbe > 1000) Probe();
            if (s.Kode == KodeIs.Ready) { Thread.Sleep(700); return true; }      // let it draw its home screen
        }
        Fail(Notice.NoAnswer);
        return false;
    }

    private void Send(string mode, ISource source, WavCopy? copy)
    {
        var p = link!; var mix = source.Mixer;
        if (p.Order($"function name=\"mx_pcm\" arg=\"{mode}\"", 2000).Is != Reply.Ok)
        {
            if (mode != "call") Fail(Notice.Unavailable);            // on a call: it no longer waited, and goes on with its mic
            return;
        }
        int window = 0; long until = Now + 2000;
        while (p.Alive && window == 0 && Now < until)
        {
            p.Read(10);
            foreach (var a in p.Notices)
                if (a.StartsWith("ready", StringComparison.Ordinal)) { int i = a.IndexOf("win=", StringComparison.Ordinal); window = i >= 0 && int.TryParse(a[(i + 4)..].Split(' ')[0], out var w) ? w : 4096; }
                else Phase(a);
            p.Notices.Clear();
        }
        if (window <= 0) { Fail(Notice.NoAnswer); return; }
        Log?.Invoke($"16-bit PCM, window {window}");

        const int Whole = Frame.Samples * 2 + Frame.Overhead;
        Stats = new();
        int start = mode == "start" ? 0 : phaseMs; long t0 = Now;
        var pend = new List<short>(); var queue = new Queue<byte[]>(); byte[] part = []; int at = 0;
        int seq = 0, sent = 0, seen = 0; long tSeen = Now, tAsked = 0;
        string? end = null; Frame.Kind? asked = null; Request? leaving = null;
        s = s with { Recording = Recording.Pc };
        while (p.Alive && end == null)
        {
            var fresh = mix.Take();
            if (asked == null)
            {
                copy?.Write(fresh);
                pend.AddRange(fresh);
                while (pend.Count >= Frame.Samples)
                {
                    queue.Enqueue(Frame.Make(Frame.Kind.Audio, seq++, pend.GetRange(0, Frame.Samples).ToArray()));
                    pend.RemoveRange(0, Frame.Samples);
                }
                Frame.Kind? order = null;
                while (Take() is { } r)
                {
                    if (r.What == Want.Stop) order = Frame.Kind.Stop;
                    else if (r.What is Want.Sleep or Want.Quit) { order = Frame.Kind.Leaving; Tell(leaving?.Done); leaving = r; if (r.What == Want.Sleep) asleep = true; }
                }
                if (source.Finished) order ??= Frame.Kind.Stop;
                if (order is { } o)
                {
                    if (pend.Count > 0) { queue.Enqueue(Frame.Make(Frame.Kind.Audio, seq++, pend.ToArray())); pend.Clear(); }
                    queue.Enqueue(Frame.Make(o, seq, []));
                    asked = o; tAsked = Now;
                    s = s with { Recording = Recording.Closing };
                }
            }
            Stats.LongestQueue = Math.Max(Stats.LongestQueue, queue.Count * 32);
            while (true)
            {
                if (at == part.Length)
                {
                    if (queue.Count == 0 || ((sent - seen + 1) * Whole > window && queue.Peek().Length != Frame.Overhead)) break;
                    part = queue.Dequeue(); at = 0;
                    if (part.Length > Frame.Overhead) { sent++; Stats.Frames++; }
                }
                int n = p.Write(part.AsSpan(at));
                at += n; Stats.Bytes += n;
                if (at < part.Length) break;
            }
            Stats.MostInFlight = Math.Max(Stats.MostInFlight, (sent - seen) * Whole);
            p.Read(5);
            foreach (var a in p.Notices)
            {
                if (a.StartsWith("ack ", StringComparison.Ordinal)) { if (int.TryParse(a[4..].Trim(), out var v)) seen = v; tSeen = Now; }
                else if (a.StartsWith("end ", StringComparison.Ordinal)) end = a[4..].Trim();
                else Phase(a);
            }
            p.Notices.Clear();
            if (seen == sent) tSeen = Now; else if (Now - tSeen > 10_000) end = "";      // stuck: a slow card never takes this long
            if (asked != null && Now - tAsked > 6000) end = "";
            if (leaving != null && Now - tAsked > 1000) end = "cut";
            double sec = (Now - t0) / 1000.0;
            Stats.Seconds = sec;
            s = s with { Ms = start + (int)(Now - t0), Meeting = mix.MeetingLevel, You = mix.MicLevel, MicSilent = sec > 8 && mix.MicSilent };
            Publish();
        }
        Log?.Invoke("end: " + (end ?? "no cable"));
        s = s with { Recording = Recording.No };
        switch (end)
        {
            case "stop": s = s with { Notice = Notice.StoppedOnKode }; phase = "idle"; break;
            case "done": s = s with { Notice = Notice.Saved }; phase = "idle"; break;
            case "full": s = s with { Notice = Notice.CardFull }; phase = "idle"; break;
            case "card": s = s with { Notice = Notice.CardError }; phase = "idle"; break;
            case "busy" or "timeout": s = s with { Notice = Notice.Unavailable }; break;
            case "cut": s = s with { Notice = leaving != null ? Notice.Asleep : Notice.KodeTookOver, Recording = Recording.KodeMic }; phaseMs = s.Ms; phaseT = Now; break;
            case null: s = s with { Notice = Notice.Unplugged }; phase = "idle"; Release(KodeIs.Looking); break;
            default: s = s with { Notice = Notice.NoAnswer }; break;
        }
        if (end != null) Thread.Sleep(400);                          // the Kode goes back to its line console after 300 ms of silence
        if (leaving != null) { if (leaving.What == Want.Quit) dead = true; Release(KodeIs.Looking); Publish(); Tell(leaving.Done); }
    }
}
