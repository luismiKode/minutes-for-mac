// SPDX-License-Identifier: GPL-3.0-or-later
//
// From what the sound cards give to one 16 kHz stream: resampling, both sources on one clock, echo, level and ceiling.
// A port of Sources/Mezcla.swift. Keep the two in step: pruebas/probar.py checks both with the same signals.

using System.Diagnostics;
using System.Numerics;
using System.Runtime.InteropServices;

namespace Minutes;

public static class Clock
{
    /// <summary>Microseconds. On Windows this is the performance counter, the same clock WASAPI stamps its packets with.</summary>
    public static double Us => Stopwatch.GetTimestamp() * (1e6 / Stopwatch.Frequency);
}

internal static class V
{
    public static float Dot(ReadOnlySpan<float> a, ReadOnlySpan<float> b)
    {
        var va = MemoryMarshal.Cast<float, Vector<float>>(a);
        var vb = MemoryMarshal.Cast<float, Vector<float>>(b);
        var s = Vector<float>.Zero;
        for (int i = 0; i < va.Length; i++) s += va[i] * vb[i];
        float r = Vector.Sum(s);
        for (int i = va.Length * Vector<float>.Count; i < a.Length; i++) r += a[i] * b[i];
        return r;
    }
    public static float MeanSquare(ReadOnlySpan<float> x) => x.Length == 0 ? 0 : Dot(x, x) / x.Length;
    public static float Peak(ReadOnlySpan<float> x) { float m = 0; foreach (var v in x) m = Math.Max(m, Math.Abs(v)); return m; }
}

/// <summary>Plain radix-2 complex FFT, unscaled in both directions.</summary>
internal sealed class Fft
{
    private readonly int n;
    private readonly int[] rev;
    private readonly float[] c, s;

    public Fft(int n)
    {
        this.n = n;
        int bits = BitOperations.Log2((uint)n);
        rev = new int[n]; c = new float[n / 2]; s = new float[n / 2];
        for (int i = 1; i < n; i++) rev[i] = (rev[i >> 1] >> 1) | ((i & 1) << (bits - 1));
        for (int i = 0; i < n / 2; i++) { c[i] = (float)Math.Cos(2 * Math.PI * i / n); s[i] = (float)-Math.Sin(2 * Math.PI * i / n); }
    }

    public void Run(float[] re, float[] im, bool inverse = false)
    {
        for (int i = 0; i < n; i++) { int j = rev[i]; if (j > i) { (re[i], re[j]) = (re[j], re[i]); (im[i], im[j]) = (im[j], im[i]); } }
        float sign = inverse ? -1 : 1;
        for (int half = 1, step = n / 2; half < n; half <<= 1, step >>= 1)
            for (int a = 0; a < n; a += half << 1)
                for (int k = 0; k < half; k++)
                {
                    float wr = c[k * step], wi = sign * s[k * step];
                    int p = a + k, q = p + half;
                    float xr = re[q] * wr - im[q] * wi, xi = re[q] * wi + im[q] * wr;
                    re[q] = re[p] - xr; im[q] = im[p] - xi; re[p] += xr; im[p] += xi;
                }
    }
}

/// <summary>Any rate to 16 kHz with a windowed sinc in phases: flat to 7 kHz, below -65 dB from 8.2. The ratio can move a hair to
/// follow the sound card's clock without jumps.</summary>
public sealed class Resampler
{
    private const int Phases = 256;
    private readonly int half;
    private readonly float[] table;
    private readonly double step;
    private float[] buf;
    private int count;
    private double pos;

    /// <summary>Where the next output sample falls relative to the next input one, in output samples.</summary>
    public double Next => (pos - count) / step;

    public Resampler(double hz)
    {
        step = hz / Frame.Rate;
        half = (int)Math.Ceiling(32 * Math.Max(1, step));
        int n = half * 2;
        double fc = Math.Min(7600, hz * 0.475) / hz, beta = 7;
        static double I0(double x)
        {
            double s = 1, t = 1, k = 1;
            while (t > 1e-12 * s) { t *= x / (2 * k) * (x / (2 * k)); s += t; k++; }
            return s;
        }
        double b0 = I0(beta);
        table = new float[(Phases + 1) * n];
        var h = new double[n];
        for (int f = 0; f <= Phases; f++)
        {
            double frac = (double)f / Phases, sum = 0;
            for (int i = 0; i < n; i++)
            {
                double x = i - half + 1 - frac, u = x / half;
                double w = Math.Abs(u) >= 1 ? 0 : I0(beta * Math.Sqrt(1 - u * u)) / b0;
                h[i] = (x == 0 ? 2 * fc : Math.Sin(2 * Math.PI * fc * x) / (Math.PI * x)) * w;
                sum += h[i];
            }
            for (int i = 0; i < n; i++) table[f * n + i] = (float)(h[i] / sum);
        }
        buf = new float[Math.Max(8192, n * 4)];
        count = half - 1;
        pos = half - 1;
    }

    public void Run(ReadOnlySpan<float> x, double adjust, List<float> o)
    {
        if (count + x.Length > buf.Length) Array.Resize(ref buf, (count + x.Length) * 2);
        x.CopyTo(buf.AsSpan(count)); count += x.Length;
        int n = half * 2;
        double p = step / (1 + adjust);
        while (true)
        {
            int i = (int)pos, start = i - half + 1;
            if (start + n > count) break;
            double ff = (pos - i) * Phases;
            int f = (int)ff; float a = (float)(ff - f);
            var b = buf.AsSpan(start, n);
            float v0 = V.Dot(b, table.AsSpan(f * n, n)), v1 = V.Dot(b, table.AsSpan((f + 1) * n, n));
            o.Add(v0 + (v1 - v0) * a);
            pos += p;
        }
        int spare = Math.Min((int)pos - half + 1, count);
        if (spare > 0) { Array.Copy(buf, spare, buf, 0, count - spare); count -= spare; pos -= spare; }
    }
}

/// <summary>A 2 s ring where every sample sits at the time it was heard. If the card's clock drifts it is stretched (0.2 % at most);
/// a jump (other headphones) leaves silence in the gap and everything else in place. Windows sends nothing at all while nothing
/// plays, and that is exactly such a gap.</summary>
public sealed class Track(double margin = 45_000)
{
    public const int Size = 32768;
    private readonly float[] d = new float[Size];
    private long end = -1;
    private Resampler? res;
    private double hz, offset, mean;
    private readonly List<float> outp = [];
    private readonly Lock l = new();
    private int blocks;
    private float peak;

    public (int Blocks, float Peak) State { get { lock (l) return (blocks, peak); } }

    /// <summary><paramref name="t0"/> is the time (us) of the first sample.</summary>
    public void Put(ReadOnlySpan<float> x, double rate, double t0) => Put(x, rate, t0, Clock.Us);

    public void Put(ReadOnlySpan<float> x, double rate, double t0, double now)
    {
        if (x.Length == 0) return;
        lock (l)
        {
            if (res == null || rate != hz) { res = new Resampler(rate); hz = rate; end = -1; offset = 0; }
            double late = now - (t0 + offset + x.Length / rate * 1e6);
            if (late > margin) offset += late - margin * 0.6;            // slow headphones: taken as they are
            double want = (t0 + offset) * Frame.Rate / 1e6 + res.Next;
            if (end < 0) { end = (long)Math.Round(want); mean = want - end; }
            double e = want - mean - end;
            if (Math.Abs(e) > 480)                                       // over 30 ms is a jump, not drift
            {
                long at = (long)Math.Round(want);
                if (at > end) Clear(end, (int)Math.Min(at - end, Size));
                end = at; e = 0;
            }
            outp.Clear();
            res.Run(x, Math.Clamp(e / 32000, -0.002, 0.002), outp);
            foreach (var v in outp) { d[(int)(end & (Size - 1))] = v; end++; peak = Math.Max(peak, Math.Abs(v)); }
            blocks++;
        }
    }

    private void Clear(long from, int n) { for (int k = 0; k < n; k++) d[(int)((from + k) & (Size - 1))] = 0; }

    /// <summary>What was heard from <paramref name="p"/> on, added to <paramref name="o"/>; what hasn't arrived is silence.</summary>
    public void AddTo(Span<float> o, long p)
    {
        lock (l)
        {
            if (end < 0) return;
            for (int k = 0; k < o.Length; k++) { long q = p + k; if (q < end && q >= end - Size && q >= 0) o[k] += d[(int)(q & (Size - 1))]; }
        }
    }

    /// <summary>The source is gone: whatever comes next starts afresh at its own time.</summary>
    public void Cut() { lock (l) { if (end >= 0) Clear(end, Size / 2); res = null; } }
}

/// <summary>When the meeting plays through speakers the mic hears it again and it would come out double. What was played is known, so:
/// 1) check whether it is inside the mic and how late, by comparing waveforms (phase correlation; two different voices never match);
/// 2) if it is, learn how much comes back in each band and lower just that. With headphones it does nothing.</summary>
public sealed class EchoRemover
{
    public const int H = 256;                       // 16 ms steps. What comes out is what went in the step before
    private const int N = 512, B = 40, G = 16384;
    private readonly Fft small = new(N), big = new(G);
    private readonly float[] win = new float[N];
    private float[] prevM = new float[H], prevR = new float[H];
    private readonly float[] tail = new float[H];
    private readonly float[] lm = new float[G], lr = new float[G + H];
    private readonly float[] cRe = new float[G], cIm = new float[G];
    private readonly int[] edge = new int[B + 1];
    private readonly float[] env = new float[B], g = new float[B], mx = new float[B], my = new float[B], sxx = new float[B], sxy = new float[B];
    private float weight;
    private int steps, without, delay;
    public bool Active { get; private set; }

    /// <summary>dB of the meeting that comes back through the mic.</summary>
    public float Coupling
    {
        get
        {
            if (!Active) return -80;
            float a = 0, b = 0;
            for (int k = 5; k < 30; k++) { a += sxy[k] / Math.Max(sxx[k], 1e-12f) * mx[k]; b += mx[k]; }
            return 20 * MathF.Log10(Math.Max(1e-4f, a / Math.Max(b, 1e-9f)));
        }
    }

    public EchoRemover()
    {
        for (int i = 0; i < N; i++) win[i] = (float)Math.Sqrt(0.5 - 0.5 * Math.Cos(2 * Math.PI * (i + 0.5) / N));
        for (int k = 0; k <= B; k++) edge[k] = (int)Math.Round(256.0 * (Math.Pow(10, k / 40.0 * 1.3) - 1) / (Math.Pow(10, 1.3) - 1), MidpointRounding.AwayFromZero);
        for (int k = 1; k <= B; k++) if (edge[k] <= edge[k - 1]) edge[k] = edge[k - 1] + 1;
        edge[B] = 257;
        Array.Fill(g, 1f);
    }

    private void Search()
    {
        if (V.MeanSquare(lr.AsSpan(H + 4096, G - 4096)) <= 1e-6f) return;     // nothing playing: what we knew still holds
        float[] mr = new float[G], mi = new float[G], rr = new float[G], ri = new float[G];
        Array.Copy(lm, G / 2, mr, G / 2, G / 2);
        Array.Copy(lr, H, rr, 0, G);
        big.Run(mr, mi); big.Run(rr, ri);
        for (int k = 200; k < 4000; k++)            // 200 to 3900 Hz
        {
            float a = mr[k] * rr[k] + mi[k] * ri[k], b = mi[k] * rr[k] - mr[k] * ri[k], n = MathF.Sqrt(a * a + b * b) + 1e-9f;
            cRe[k] = cRe[k] * 0.92f + a / n * 0.08f; cIm[k] = cIm[k] * 0.92f + b / n * 0.08f;
        }
        float[] y = (float[])cRe.Clone(), yi = (float[])cIm.Clone();
        big.Run(y, yi, inverse: true);
        float top = 0, sum = 0; int at = 0;
        for (int k = 0; k < 7000; k++) { float v = y[k] * y[k] + yi[k] * yi[k]; sum += v; if (v > top) { top = v; at = k; } }
        float clear = top / (sum / 7000 + 1e-12f);
        if (clear > (Active && Math.Abs(at - delay) < 200 ? 30 : 60))
        {
            if (!Active || Math.Abs(at - delay) > 200) { weight = 0; Array.Clear(mx); Array.Clear(my); Array.Clear(sxx); Array.Clear(sxy); }
            if (Math.Abs(at - delay) > 32 || !Active) delay = at;
            Active = true; without = 0;
        }
        else if (++without > 60) Active = false;    // about 4 s playing without coming back: headphones are on
    }

    private (float[] Re, float[] Im) Spectrum(float[] a, float[] b)
    {
        float[] re = new float[N], im = new float[N];
        for (int i = 0; i < H; i++) { re[i] = a[i] * win[i]; re[i + H] = b[i] * win[i + H]; }
        small.Run(re, im);
        return (re, im);
    }

    private float[] Bands((float[] Re, float[] Im) s)
    {
        var o = new float[B];
        for (int b = 0; b < B; b++)
        {
            float p = 0;
            for (int k = edge[b]; k < edge[b + 1]; k++) p += s.Re[k] * s.Re[k] + s.Im[k] * s.Im[k];
            o[b] = MathF.Sqrt(p / (edge[b + 1] - edge[b]));
        }
        return o;
    }

    public float[] Run(float[] mic, float[] reference)
    {
        Array.Copy(lm, H, lm, 0, G - H); mic.CopyTo(lm, G - H);
        Array.Copy(lr, H, lr, 0, G); reference.CopyTo(lr, G);
        if (++steps % 4 == 0) Search();
        var r = lr.AsSpan(lr.Length - delay - H, H).ToArray();       // what played, at the time the mic hears it
        var sm = Spectrum(prevM, mic);
        float[] pm = Bands(sm), pr = Bands(Spectrum(prevR, r));
        prevM = mic; prevR = r;
        if (Active)
        {
            // how much comes back: the slope between the two envelopes. One's own voice, which goes its own way, doesn't move it
            bool playing = false;
            foreach (var v in pr) playing |= v > 0.02f;
            if (playing || weight > 0)
            {
                float a = Math.Max(0.004f, 1 / (weight + 1)); weight++;
                for (int b = 0; b < B; b++)
                {
                    float dx = pr[b] - mx[b], dy = pm[b] - my[b];
                    mx[b] += a * dx; my[b] += a * dy;
                    sxx[b] += a * (dx * (pr[b] - mx[b]) - sxx[b]); sxy[b] += a * (dx * (pm[b] - my[b]) - sxy[b]);
                }
            }
        }
        for (int b = 0; b < B; b++)
        {
            env[b] = Math.Max(env[b] * 0.72f, pr[b]);                // the room's tail: about 340 ms down to -60 dB
            float v = 1;
            if (Active && weight > 12)
            {
                float echo = env[b] * Math.Max(0, sxy[b] / Math.Max(sxx[b], 1e-9f)) * 2;     // 6 dB extra: better short than double
                float q = echo / Math.Max(pm[b], 1e-6f);
                v = Math.Max(0.04f, 1 - q * q);
            }
            g[b] = v < g[b] ? v : g[b] + (v - g[b]) * 0.5f;
        }
        var gk = new float[H + 1]; Array.Fill(gk, 1f);               // from band to band without steps
        for (int b = 0; b < B; b++)
        {
            float c0 = (edge[b] + edge[b + 1] - 1) / 2f, c1 = b + 1 < B ? (edge[b + 1] + edge[b + 2] - 1) / 2f : 256;
            for (int k = (int)c0; k <= Math.Max((int)c0, Math.Min(256, (int)c1)); k++)
            {
                float a = c1 > c0 ? Math.Clamp((k - c0) / (c1 - c0), 0, 1) : 0;
                gk[k] = g[b] * (1 - a) + (b + 1 < B ? g[b + 1] : g[b]) * a;
            }
        }
        for (int k = 0; k < (int)((edge[0] + edge[1] - 1) / 2f); k++) gk[k] = g[0];
        for (int k = 0; k <= H; k++)
        {
            sm.Re[k] *= gk[k]; sm.Im[k] *= gk[k];
            if (k > 0 && k < H) { sm.Re[N - k] = sm.Re[k]; sm.Im[N - k] = -sm.Im[k]; }
        }
        small.Run(sm.Re, sm.Im, inverse: true);
        var o = new float[H];
        for (int i = 0; i < H; i++) { o[i] = tail[i] + sm.Re[i] * win[i] / N; tail[i] = sm.Re[i + H] * win[i + H] / N; }
        return o;
    }
}

/// <summary>Takes one side's voice towards -23 dBFS, slowly, and only learns while there is a voice: silence isn't raised.</summary>
public sealed class Leveler
{
    private float voice = -23, floor = -70, db, k = 1;
    private int n;
    public void Run(float[] x)
    {
        float l = 10 * MathF.Log10(V.MeanSquare(x) + 1e-10f);
        floor = l < floor ? floor + (l - floor) * 0.3f : floor + 0.02f;
        if (l > -52 && l > floor + 10 && l > voice - 18) { n++; voice += (l - voice) * (n < 60 ? 0.12f : 0.015f); }
        else if (l > -52 && l > floor + 10) voice -= 0.03f;          // someone much quieter: they end up being heard
        db += Math.Clamp(Math.Clamp(-23 - voice, -12, 18) - db, -0.10f, 0.05f);
        float k1 = MathF.Pow(10, db / 20), inc = (k1 - k) / x.Length;
        for (int i = 0; i < x.Length; i++) x[i] *= k + inc * i;
        k = k1;
    }
}

/// <summary>A ceiling at -1 dBFS that looks 5 ms ahead: two voices at once don't clip.</summary>
public sealed class Ceiling
{
    private const int D = 80;
    private float[] line = new float[D];
    private float g = 1;
    public float[] Run(float[] x)
    {
        var all = new float[D + x.Length];
        line.CopyTo(all, 0); x.CopyTo(all, D);
        var o = new float[x.Length];
        for (int i = 0; i < x.Length; i++)
        {
            float m = V.Peak(all.AsSpan(i, D + 1)), q = m > 0.89f ? 0.89f / m : 1;
            g = q < g ? g + (q - g) * 0.06f : g + (1 - g) * 0.0006f;
            o[i] = Math.Clamp(all[i] * Math.Min(g, 1), -0.99f, 0.99f);
        }
        line = all[^D..];
        return o;
    }
}

/// <param name="meeting">What the PC plays; more than one when calls and everything else go to different devices.</param>
public sealed class Mixer(IReadOnlyList<Track> meeting, Track? mic, bool flat = false)
{
    /// <summary>With the frame and the cable, the 100 ms the Kode counts on (MX_RETRASO_US).</summary>
    public const double Delay = 90_000;
    private readonly EchoRemover echo = new();
    private readonly Leveler lr = new(), lm = new();
    private readonly Ceiling top = new();
    private long p = (long)((Clock.Us - Delay) * Frame.Rate / 1e6);

    public float MeetingLevel { get; private set; }
    public float MicLevel { get; private set; }
    public float Coupling => echo.Coupling;
    public bool RemovingEcho => echo.Active;
    public bool MicSilent => mic != null && mic.State.Peak == 0;

    private static float[] Read(IReadOnlyList<Track> t, long p) { var x = new float[EchoRemover.H]; foreach (var k in t) k.AddTo(x, p); return x; }

    /// <summary>Whatever is due, 16 ms at a time.</summary>
    public short[] Take()
    {
        const int H = EchoRemover.H;
        var o = new List<short>();
        long until = (long)((Clock.Us - Delay) * Frame.Rate / 1e6);
        while (p + H <= until)
        {
            var sum = new float[H];
            if (meeting.Count > 0)
            {
                var r = Read(meeting, p);
                MeetingLevel = Meter(r, MeetingLevel);
                if (!flat) lr.Run(r);
                for (int i = 0; i < H; i++) sum[i] += r[i];
            }
            if (mic != null)
            {
                // the echo remover gives back the previous step: it gets the next one and everything stays on time
                var m = flat ? Read([mic], p) : echo.Run(Read([mic], p + H), Read(meeting, p + H));
                MicLevel = Meter(m, MicLevel);
                if (!flat) lm.Run(m);
                for (int i = 0; i < H; i++) sum[i] += m[i];
            }
            foreach (var v in flat ? sum : top.Run(sum)) o.Add((short)Math.Clamp(MathF.Round(v * 32767), -32768, 32767));
            p += H;
        }
        return [.. o];
    }

    /// <summary>0...1 for the screen: up at once, down calmly.</summary>
    public static float Meter(ReadOnlySpan<float> x, float before) =>
        Math.Max(Math.Clamp((20 * MathF.Log10(V.Peak(x) + 1e-7f) + 55) / 50, 0, 1), before - 0.03f);
}
