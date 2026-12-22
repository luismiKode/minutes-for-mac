// SPDX-License-Identifier: GPL-3.0-or-later
//
// What the PC plays (WASAPI loopback: it doesn't touch the output or the volume) and a microphone.

using System.Runtime.InteropServices;
using System.Runtime.InteropServices.Marshalling;

namespace Minutes.App;

// ---- the few pieces of Core Audio used here; methods that aren't called keep their place in the table

[StructLayout(LayoutKind.Sequential)] internal struct PropKey(Guid g, uint id) { public Guid Fmt = g; public uint Id = id; }
[StructLayout(LayoutKind.Sequential)] internal struct PropVar { public ushort Vt, R1, R2, R3; public nint P; public nint Q; }

[GeneratedComInterface, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6")]
internal partial interface IMMDeviceEnumerator
{
    [PreserveSig] int EnumAudioEndpoints(int flow, uint mask, out IMMDeviceCollection? o);
    [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IMMDevice? o);
    [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IMMDevice? o);
}
[GeneratedComInterface, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E")]
internal partial interface IMMDeviceCollection { [PreserveSig] int GetCount(out uint n); [PreserveSig] int Item(uint i, out IMMDevice? o); }
[GeneratedComInterface, Guid("D666063F-1587-4E43-81F1-B948E807363F")]
internal partial interface IMMDevice
{
    [PreserveSig] int Activate(in Guid iid, uint ctx, nint p, out nint o);
    [PreserveSig] int OpenPropertyStore(uint access, out IPropertyStore? o);
    [PreserveSig] int GetId(out nint id);
    [PreserveSig] int GetState(out uint s);
}
[GeneratedComInterface, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99")]
internal partial interface IPropertyStore { [PreserveSig] int GetCount(out uint n); [PreserveSig] int GetAt(uint i, out PropKey k); [PreserveSig] int GetValue(in PropKey k, out PropVar v); }
[GeneratedComInterface, Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2")]
internal partial interface IAudioClient
{
    [PreserveSig] int Initialize(int share, uint flags, long dur, long period, nint fmt, nint session);
    [PreserveSig] int GetBufferSize(out uint n);
    [PreserveSig] int GetStreamLatency(out long l);
    [PreserveSig] int GetCurrentPadding(out uint n);
    [PreserveSig] int IsFormatSupported(int share, nint fmt, out nint close);
    [PreserveSig] int GetMixFormat(out nint fmt);
    [PreserveSig] int GetDevicePeriod(out long def, out long min);
    [PreserveSig] int Start();
    [PreserveSig] int Stop();
    [PreserveSig] int Reset();
    [PreserveSig] int SetEventHandle(nint h);
    [PreserveSig] int GetService(in Guid iid, out nint o);
}
[GeneratedComInterface, Guid("C8ADBD64-E71E-48A0-A4DE-185C395CD317")]
internal partial interface IAudioCaptureClient
{
    [PreserveSig] int GetBuffer(out nint data, out uint frames, out uint flags, out ulong pos, out ulong qpc);
    [PreserveSig] int ReleaseBuffer(uint frames);
    [PreserveSig] int GetNextPacketSize(out uint n);
}
[GeneratedComInterface, Guid("F294ACFC-3146-4483-A7BF-ADDCA7C260E2")]
internal partial interface IAudioRenderClient { [PreserveSig] int GetBuffer(uint frames, out nint data); [PreserveSig] int ReleaseBuffer(uint frames, uint flags); }
[GeneratedComInterface, Guid("5CDF2C82-841E-4546-9722-0CF74078229A")]
internal partial interface IAudioEndpointVolume
{
    [PreserveSig] int A(nint n); [PreserveSig] int B(nint n); [PreserveSig] int C(out uint n); [PreserveSig] int D(float v, nint c); [PreserveSig] int E(float v, nint c);
    [PreserveSig] int F(out float v); [PreserveSig] int GetMasterVolumeLevelScalar(out float v);
    [PreserveSig] int G(uint n, float v, nint c); [PreserveSig] int H(uint n, float v, nint c); [PreserveSig] int I(uint n, out float v); [PreserveSig] int J(uint n, out float v);
    [PreserveSig] int K(int m, nint c); [PreserveSig] int GetMute(out int m);
}
[GeneratedComInterface, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F")]
internal partial interface IAudioSessionManager2
{
    [PreserveSig] int GetAudioSessionControl(nint a, uint b, out nint c);
    [PreserveSig] int GetSimpleAudioVolume(nint a, uint b, out nint c);
    [PreserveSig] int GetSessionEnumerator(out IAudioSessionEnumerator? o);
}
[GeneratedComInterface, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8")]
internal partial interface IAudioSessionEnumerator { [PreserveSig] int GetCount(out int n); [PreserveSig] int GetSession(int i, out IAudioSessionControl2? o); }
/// <summary>Declared with the methods of IAudioSessionControl first. Asked for with its own id.</summary>
[GeneratedComInterface, Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D")]
internal partial interface IAudioSessionControl2
{
    [PreserveSig] int GetState(out int s);
    [PreserveSig] int GetDisplayName(out nint s);
    [PreserveSig] int SetDisplayName(nint s, nint c);
    [PreserveSig] int GetIconPath(out nint s);
    [PreserveSig] int SetIconPath(nint s, nint c);
    [PreserveSig] int GetGroupingParam(out Guid g);
    [PreserveSig] int SetGroupingParam(nint g, nint c);
    [PreserveSig] int RegisterAudioSessionNotification(nint n);
    [PreserveSig] int UnregisterAudioSessionNotification(nint n);
    [PreserveSig] int GetSessionIdentifier(out nint s);
    [PreserveSig] int GetSessionInstanceIdentifier(out nint s);
    [PreserveSig] int GetProcessId(out uint pid);
}

internal sealed record Input(string Id, string Name);

internal static unsafe partial class Devices
{
    internal const int Render = 0, Capture = 1, Console = 0, Communications = 2;
    private static readonly StrategyBasedComWrappers cw = new();
    private static readonly PropKey Name = new(new("A45C254E-DF1C-4EFD-8020-67D146A850E0"), 14), Bus = new(new("A45C254E-DF1C-4EFD-8020-67D146A850E0"), 24);
    private static readonly PropKey Form = new(new("1DA5D803-D492-4EDD-8C23-E0C0FFEE7F0E"), 0);

    [LibraryImport("ole32")] private static partial int CoCreateInstance(in Guid c, nint outer, uint ctx, in Guid iid, out nint o);
    [LibraryImport("ole32")] private static partial int PropVariantClear(PropVar* v);

    internal static T Wrap<T>(nint p) { try { return (T)cw.GetOrCreateObjectForComInstance(p, CreateObjectFlags.UniqueInstance); } finally { Marshal.Release(p); } }
    internal static void Free(object? o) { if (o is ComObject c) c.FinalRelease(); }

    internal static IMMDeviceEnumerator Enumerator()
    {
        Marshal.ThrowExceptionForHR(CoCreateInstance(new("BCDE0395-E52F-467C-8E3D-C4579291692E"), 0, 23, typeof(IMMDeviceEnumerator).GUID, out var p));
        return Wrap<IMMDeviceEnumerator>(p);
    }
    internal static T? Activate<T>(IMMDevice d, out int hr) where T : class { hr = d.Activate(typeof(T).GUID, 23, 0, out var p); return hr < 0 ? null : Wrap<T>(p); }

    internal static string? Id(IMMDevice? d)
    {
        if (d == null || d.GetId(out var p) < 0) return null;
        try { return Marshal.PtrToStringUni(p); } finally { Marshal.FreeCoTaskMem(p); }
    }
    private static object? Prop(IMMDevice d, PropKey k)
    {
        if (d.OpenPropertyStore(0, out var s) < 0 || s == null) return null;
        if (s.GetValue(k, out var v) < 0) return null;
        object? o = v.Vt switch { 31 => Marshal.PtrToStringUni(v.P), 19 => (uint)v.P, _ => null };
        _ = PropVariantClear(&v);
        return o;
    }
    internal static string NameOf(IMMDevice d) => Prop(d, Name) as string ?? "Microphone";
    internal static bool Bluetooth(IMMDevice d) => (Prop(d, Bus) as string ?? "").StartsWith("BTH", StringComparison.OrdinalIgnoreCase);
    private static bool BuiltIn(IMMDevice d) => Prop(d, Form) is uint f && f == 4 && (Prop(d, Bus) as string ?? "").ToUpperInvariant() is "HDAUDIO" or "INTELAUDIO" or "SOUNDWIRE" or "PCI" or "ACPI";

    internal static string? Default(IMMDeviceEnumerator e, int flow, int role) => e.GetDefaultAudioEndpoint(flow, role, out var d) < 0 ? null : Id(d);

    internal static List<IMMDevice> Inputs(IMMDeviceEnumerator e)
    {
        var o = new List<IMMDevice>();
        if (e.EnumAudioEndpoints(Capture, 1, out var c) < 0 || c == null) return o;
        _ = c.GetCount(out var n);
        for (uint i = 0; i < n; i++) if (c.Item(i, out var d) >= 0 && d != null) o.Add(d);
        return o;
    }
    internal static List<Input> List() { try { return [.. Inputs(Enumerator()).Select(d => new Input(Id(d) ?? "", NameOf(d)))]; } catch (COMException) { return []; } }

    /// <summary>Is another program using this device right now?</summary>
    private static bool InUse(IMMDevice d)
    {
        var m = Activate<IAudioSessionManager2>(d, out _);
        if (m == null || m.GetSessionEnumerator(out var s) < 0 || s == null) return false;
        _ = s.GetCount(out var n);
        for (int i = 0; i < n; i++)
            if (s.GetSession(i, out var c) >= 0 && c != null && c.GetState(out var st) >= 0 && st == 1 && c.GetProcessId(out var pid) >= 0 && pid != Environment.ProcessId) return true;
        return false;
    }

    /// <summary>The chosen one if it's there; if not, the one Windows uses for calls. Except Bluetooth headphones whose mic nobody is
    /// using: opening it would put them in call mode and they'd sound worse. Until the meeting uses it, the PC's own mic will do.</summary>
    internal static IMMDevice? Mic(IMMDeviceEnumerator e, string? wanted)
    {
        if (wanted != null && e.GetDevice(wanted, out var w) >= 0 && w != null && w.GetState(out var st) >= 0 && st == 1) return w;
        if (e.GetDefaultAudioEndpoint(Capture, Communications, out var d) < 0 || d == null) return null;
        if (!Bluetooth(d) || InUse(d)) return d;
        var all = Inputs(e).Where(x => !Bluetooth(x)).ToList();
        return all.FirstOrDefault(BuiltIn) ?? all.FirstOrDefault() ?? d;
    }
}

/// <summary>One device, read on its own thread into a track.</summary>
internal sealed unsafe class Reader : IDisposable
{
    private readonly Thread t;
    private readonly ManualResetEventSlim ready = new();
    private volatile bool stop;
    public string Id { get; }
    public int Error { get; private set; }
    public bool Dead { get; private set; }
    public int Silent { get; private set; }
    public string Format { get; private set; } = "";

    public Reader(IMMDevice dev, bool loopback, Track track)
    {
        Id = Devices.Id(dev) ?? "";
        t = new Thread(() =>
        {
            try { Run(loopback, track); } catch (Exception x) { Error = x.HResult; }
            Dead = true; ready.Set();
        }) { IsBackground = true, Priority = ThreadPriority.Highest, Name = "minutes.audio" };
        t.SetApartmentState(ApartmentState.MTA);
        t.Start();
        ready.Wait(4000);
    }

    private static void Check(int hr) => Marshal.ThrowExceptionForHR(hr);

    private void Run(bool loopback, Track track)
    {
        Check(Devices.Enumerator().GetDevice(Id, out var dev));
        var client = Devices.Activate<IAudioClient>(dev!, out var hr); Check(hr);
        Check(client!.GetMixFormat(out var fmt));
        int tag, ch, bits; double hz;
        try
        {
            tag = (ushort)Marshal.ReadInt16(fmt); ch = Marshal.ReadInt16(fmt, 2); hz = Marshal.ReadInt32(fmt, 4); bits = Marshal.ReadInt16(fmt, 14);
            if (tag == 0xFFFE) tag = Marshal.ReadInt16(fmt, 24);           // the first bytes of the subformat are the classic tag
            Check(client.Initialize(0, loopback ? 0x20000u : 0, 2_000_000, 0, fmt, 0));
        }
        finally { Marshal.FreeCoTaskMem(fmt); }
        Format = $"{hz} Hz, {ch} ch, {bits} bits, tag {tag}";
        bool real = tag == 3 && bits == 32;
        if (!real && !(tag == 1 && bits is 16 or 32)) throw new NotSupportedException();
        Check(client.GetService(typeof(IAudioCaptureClient).GUID, out var p));
        var cap = Devices.Wrap<IAudioCaptureClient>(p);
        Check(client.Start());
        ready.Set();
        var mono = new float[4800];
        try
        {
            while (!stop)
            {
                Thread.Sleep(8);
                while (true)
                {
                    Check(cap.GetNextPacketSize(out var next));
                    if (next == 0) break;
                    Check(cap.GetBuffer(out var data, out var frames, out var flags, out _, out var qpc));
                    int n = (int)frames;
                    if (mono.Length < n) mono = new float[n];
                    if ((flags & 2) != 0) { Array.Clear(mono, 0, n); Silent++; }      // AUDCLNT_BUFFERFLAGS_SILENT
                    else Mono(data, n, ch, bits, real, mono);
                    Check(cap.ReleaseBuffer(frames));
                    double now = Clock.Us, len = n / hz * 1e6, at = qpc / 10.0;
                    if ((flags & 4) != 0 || Math.Abs(now - len - at) > 500_000) at = now - len;      // no usable time: when it arrived
                    track.Put(mono.AsSpan(0, n), hz, at);
                }
            }
        }
        finally { _ = client.Stop(); Devices.Free(cap); Devices.Free(client); }
    }

    private static void Mono(nint data, int n, int ch, int bits, bool real, float[] o)
    {
        float k = 1f / ch;
        for (int i = 0; i < n; i++)
        {
            float s = 0;
            for (int c = 0; c < ch; c++) { int q = i * ch + c; s += real ? ((float*)data)[q] : bits == 16 ? ((short*)data)[q] / 32768f : ((int*)data)[q] / 2147483648f; }
            o[i] = s * k;
        }
    }

    public void Dispose() { stop = true; t.Join(1000); }
}

/// <summary>Both sides together, rebuilt when headphones or default devices change.</summary>
internal sealed class LiveSource : ISource
{
    private readonly Track call = new(), rest = new();
    private readonly Track? mic;
    private readonly string? wanted;
    private readonly Thread t;
    private readonly ManualResetEventSlim ready = new(), halt = new();
    private Reader? rCall, rRest, rMic;
    public Mixer Mixer { get; }
    public bool Finished => false;
    public bool AnyAudio { get; private set; }
    public int MicError { get; private set; }

    /// <summary>For the tests: one side alone.</summary>
    internal static LiveSource Only(Options o, bool meeting = true) => new(o, meeting);

    private readonly bool wantPc;
    private LiveSource(Options o, bool pc = true)
    {
        wantPc = pc;
        wanted = o.MicId;
        mic = o.WithMic ? new() : null;
        // Windows can send calls to one device and everything else to another: both are recorded
        Mixer = new Mixer([call, rest], mic);
        t = new Thread(Watch) { IsBackground = true, Name = "minutes.devices" };
        t.SetApartmentState(ApartmentState.MTA);
        t.Start();
        ready.Wait(8000);
    }

    private static void Swap(ref Reader? r, IMMDevice? d, bool loopback, Track track)
    {
        if (r != null) { r.Dispose(); track.Cut(); r = null; }
        if (d != null) r = new Reader(d, loopback, track);
    }

    private void Watch()
    {
        int blocks = 0, still = 0; long retry = 0;
        try
        {
            var e = Devices.Enumerator();
            do
            {
                // once a second is enough, and it can't miss a change like notifications can
                bool again = Environment.TickCount64 >= retry;
                string? idRest = wantPc ? Devices.Default(e, Devices.Render, Devices.Console) : null, idCall = wantPc ? Devices.Default(e, Devices.Render, Devices.Communications) : null;
                if (idCall == idRest) idCall = null;
                if (idRest != rRest?.Id || (rRest is { Dead: true } && again)) { Swap(ref rRest, Get(e, idRest), true, rest); retry = Environment.TickCount64 + 3000; }
                if (idCall != rCall?.Id || (rCall is { Dead: true } && again)) { Swap(ref rCall, Get(e, idCall), true, call); retry = Environment.TickCount64 + 3000; }
                if (mic != null)
                {
                    int b = mic.State.Blocks;
                    still = b == blocks ? still + 1 : 0; blocks = b;          // a mic always delivers, even silence
                    var d = Devices.Mic(e, wanted);
                    if (Devices.Id(d) != rMic?.Id || (rMic is { Dead: true } && again) || still > 4)
                    {
                        Swap(ref rMic, d, false, mic); still = 0; retry = Environment.TickCount64 + 3000;
                        MicError = rMic?.Error ?? 0;
                    }
                }
                AnyAudio = rRest is { Dead: false } || rCall is { Dead: false } || rMic is { Dead: false };
                ready.Set();
            } while (!halt.Wait(1000));
        }
        catch (COMException) { }                                             // no audio service at all
        finally { rRest?.Dispose(); rCall?.Dispose(); rMic?.Dispose(); ready.Set(); }
    }
    /// <summary>For the tests.</summary>
    internal string Describe() => string.Join("; ", new[] { ("output", rRest, rest), ("calls", rCall, call), ("mic", rMic, mic) }.Where(x => x.Item3 != null)
        .Select(x => $"{x.Item1}: {(x.Item2 == null ? "none" : x.Item2.Dead ? $"dead {x.Item2.Error:X8}" : $"running, {x.Item2.Format}, {x.Item2.Silent} flagged silent")}, {x.Item3!.State.Blocks} blocks, peak {x.Item3.State.Peak:F4}"));

    private static IMMDevice? Get(IMMDeviceEnumerator e, string? id) => id != null && e.GetDevice(id, out var d) >= 0 ? d : null;

    public void Dispose() { halt.Set(); t.Join(4000); }

    public static ISource? Open(Options o)
    {
        var s = new LiveSource(o);
        if (s.AnyAudio) return s;
        s.Dispose();
        return null;
    }
}
