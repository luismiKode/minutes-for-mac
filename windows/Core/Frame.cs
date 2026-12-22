// SPDX-License-Identifier: GPL-3.0-or-later
//
// What goes down the cable: 16 kHz mono PCM in frames with a CRC (kode/mx.h), and the optional WAV copy on the PC.

namespace Minutes;

public static class Frame
{
    public const int Rate = 16000;
    public const int Samples = 512;                 // 32 ms, 1024 bytes
    public const int Overhead = 8;

    public enum Kind : byte { Audio = 1, Stop = 2, Leaving = 3 }

    public static ushort Crc(ReadOnlySpan<byte> d)
    {
        ushort c = 0xFFFF;
        foreach (var v in d)
        {
            c = (ushort)((c >> 8) | (c << 8));
            c ^= v;
            c ^= (ushort)((c & 0xFF) >> 4);
            c ^= (ushort)(c << 12);
            c ^= (ushort)((c & 0xFF) << 5);
        }
        return c;
    }

    public static byte[] Make(Kind kind, int seq, ReadOnlySpan<short> x)
    {
        int n = x.Length * 2;
        var b = new byte[n + Overhead];
        b[0] = 0xA5; b[1] = 0x5A; b[2] = (byte)kind; b[3] = (byte)seq; b[4] = (byte)n; b[5] = (byte)(n >> 8);
        for (int i = 0; i < x.Length; i++) { b[6 + 2 * i] = (byte)x[i]; b[7 + 2 * i] = (byte)(x[i] >> 8); }
        var c = Crc(b.AsSpan(2, n + 4));
        b[n + 6] = (byte)c; b[n + 7] = (byte)(c >> 8);
        return b;
    }
}

/// <summary>16-bit PCM WAV. The header is refreshed every 10 s, so a crash leaves something that plays.</summary>
public sealed class WavCopy : IDisposable
{
    private readonly FileStream f;
    private long bytes, sealedAt;

    public WavCopy(string path)
    {
        f = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.Read);
        try { Header(); } catch { f.Dispose(); throw; }
    }

    private void Header()
    {
        using var m = new MemoryStream();
        using (var w = new BinaryWriter(m))
        {
            uint n = (uint)Math.Min(bytes, uint.MaxValue - 36);
            w.Write("RIFF"u8); w.Write(36 + n); w.Write("WAVEfmt "u8);
            w.Write(16); w.Write((short)1); w.Write((short)1); w.Write(Frame.Rate); w.Write(Frame.Rate * 2); w.Write((short)2); w.Write((short)16);
            w.Write("data"u8); w.Write(n);
            w.Flush();
            f.Position = 0; f.Write(m.ToArray());
        }
        f.Seek(0, SeekOrigin.End);
        f.Flush();
        sealedAt = bytes;
    }

    public void Write(short[] x)
    {
        if (x.Length == 0) return;
        try
        {
            var b = new byte[x.Length * 2];
            Buffer.BlockCopy(x, 0, b, 0, b.Length);
            f.Write(b); bytes += b.Length;
            if (bytes - sealedAt >= Frame.Rate * 20) Header();
        }
        catch (IOException) { /* disk full: the recording on the Kode goes on, and that's the one that matters */ }
    }

    public void Dispose()
    {
        try { Header(); } catch (IOException) { }
        try { f.Dispose(); } catch (IOException) { }
    }
}

/// <summary>Just enough of a WAV reader for the tests: PCM16 or float32, first channel.</summary>
public static class WavFile
{
    public static (float[] X, double Hz) Read(string path)
    {
        var d = File.ReadAllBytes(path);
        int p = 12, tag = 0, ch = 0, hz = 0, bits = 0;
        while (p + 8 <= d.Length)
        {
            var id = System.Text.Encoding.ASCII.GetString(d, p, 4);
            int n = BitConverter.ToInt32(d, p + 4); p += 8;
            if (id == "fmt ") { tag = BitConverter.ToInt16(d, p); ch = BitConverter.ToInt16(d, p + 2); hz = BitConverter.ToInt32(d, p + 4); bits = BitConverter.ToInt16(d, p + 14); }
            if (id == "data")
            {
                n = Math.Min(n, d.Length - p);
                int step = ch * bits / 8;
                var x = new float[n / step];
                for (int i = 0; i < x.Length; i++)
                    x[i] = tag == 1 && bits == 16 ? BitConverter.ToInt16(d, p + i * step) / 32768f : BitConverter.ToSingle(d, p + i * step);
                return (x, hz);
            }
            p += n + (n & 1);
        }
        throw new InvalidDataException("not a WAV: " + path);
    }
}
