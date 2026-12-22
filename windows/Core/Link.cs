// SPDX-License-Identifier: GPL-3.0-or-later
//
// The Kode's console over a cable: orders and answers in lines, and the "#mx ..." notices the Kode sends on its own.

using System.Diagnostics;
using System.Text;
using System.Text.RegularExpressions;

namespace Minutes;

/// <summary>A serial port, or whatever stands in for one in the tests. Used from one thread only.</summary>
public interface ICable
{
    /// <summary>Waits up to <paramref name="ms"/> for at least one byte. 0: nothing came. Negative: the cable is gone.</summary>
    int Read(Span<byte> b, int ms);
    /// <summary>How much went out. Negative: the cable is gone, or it hasn't moved in a while.</summary>
    int Write(ReadOnlySpan<byte> b);
    void Close();
}

public sealed record KodeUsb(string Port, string Serial)
{
    public string Id => Serial.Length > 0 ? Serial : Port;
    public string Short { get { var s = new string(Id.Where(char.IsLetterOrDigit).ToArray()); return "Kode " + (s.Length > 4 ? s[^4..] : s); } }
}

public enum Opening { Open, Busy, Failed }

/// <summary>What changes from one system to another.</summary>
public interface IPorts
{
    IReadOnlyList<KodeUsb> Find();
    (Opening How, ICable? Cable) Open(string port);
}

public enum Reply { Ok, Error, None }

public sealed partial class Link(ICable cable)
{
    private readonly List<byte> pending = [];
    private readonly Queue<string> lines = [];
    private readonly byte[] buf = new byte[4096];
    public bool Alive { get; private set; } = true;
    /// <summary>"#mx ..." lines, without the prefix.</summary>
    public List<string> Notices { get; } = [];
    public Action<string>? Echo;

    [GeneratedRegex("\u001b\\[[0-9;]*[A-Za-z]")] private static partial Regex Ansi();

    public void Close() { if (Alive) { Alive = false; } cable.Close(); }

    public void Read(int ms)
    {
        if (!Alive) { Thread.Sleep(ms); return; }
        while (true)
        {
            int n = cable.Read(buf, ms);
            if (n < 0) { Alive = false; return; }
            for (int i = 0; i < n; i++)
            {
                if (buf[i] == 10) { Line(); pending.Clear(); } else pending.Add(buf[i]);
            }
            if (pending.Count > 65536) pending.Clear();
            if (n < buf.Length) return;
            ms = 0;
        }
    }

    private void Line()
    {
        var s = Ansi().Replace(Encoding.UTF8.GetString([.. pending]), "").Trim().Trim('\0');
        while (s.StartsWith("kode>", StringComparison.Ordinal)) s = s[5..].Trim();
        if (s.Length == 0) return;
        Echo?.Invoke(s);
        int i = s.IndexOf("#mx ", StringComparison.Ordinal);
        if (i >= 0) Notices.Add(s[(i + 4)..]); else if (s[0] == '>') lines.Enqueue(s);
    }

    /// <summary>As much as fits right now.</summary>
    public int Write(ReadOnlySpan<byte> b)
    {
        if (!Alive) return 0;
        int n = cable.Write(b);
        if (n < 0) { Alive = false; return 0; }
        return n;
    }

    /// <summary>One console order and its answer.</summary>
    public (Reply Is, List<string> Data) Order(string s, int ms = 1500)
    {
        var data = new List<string>();
        lines.Clear();
        var t = Stopwatch.StartNew();
        ReadOnlySpan<byte> b = Encoding.UTF8.GetBytes(s + "\n");
        while (Alive && b.Length > 0)
        {
            int n = Write(b); b = b[n..];
            if (n == 0) { if (t.ElapsedMilliseconds > 1000) Alive = false; else Thread.Sleep(1); }
        }
        while (Alive && t.ElapsedMilliseconds < ms)
        {
            Read(20);
            while (lines.TryDequeue(out var l))
            {
                if (l.StartsWith(">ok", StringComparison.Ordinal)) return (Reply.Ok, data);
                if (l.StartsWith(">err", StringComparison.Ordinal)) return (Reply.Error, data);
                data.Add(l);
            }
        }
        return (Reply.None, data);
    }
}
