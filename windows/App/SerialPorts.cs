// SPDX-License-Identifier: GPL-3.0-or-later
//
// The Kode's COM port. Its USB is Espressif's built-in serial/JTAG (303A:1001), where DTR and RTS aren't modem lines: RTS on with
// DTR off resets the chip, and DTR on with RTS off arms download mode. So both stay off from the first moment to the last.
// Windows gives a COM port to one program at a time: Release in the panel is how another tool gets its turn.

using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32;
using Microsoft.Win32.SafeHandles;

namespace Minutes.App;

internal sealed class SerialPorts : IPorts
{
    private static string? Text(RegistryKey? k, string name) => k?.GetValue(name) as string;

    /// <summary>The ports that are there now, matched with their USB device in the registry. No admin rights needed.</summary>
    public IReadOnlyList<KodeUsb> Find()
    {
        var here = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        using (var k = Registry.LocalMachine.OpenSubKey(@"HARDWARE\DEVICEMAP\SERIALCOMM"))
            if (k != null) foreach (var n in k.GetValueNames()) if (k.GetValue(n) is string s) here.Add(s.TrimEnd('\0'));
        if (here.Count == 0) return [];
        using var usb = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Enum\USB");
        return usb == null ? [] : Match(usb, here);
    }

    internal static IReadOnlyList<KodeUsb> Match(RegistryKey usb, ISet<string> here)
    {
        var found = new Dictionary<string, KodeUsb>(StringComparer.OrdinalIgnoreCase);
        foreach (var dev in usb.GetSubKeyNames().Where(n => n.StartsWith("VID_303A&", StringComparison.OrdinalIgnoreCase)))
        {
            using var d = usb.OpenSubKey(dev);
            if (d == null) continue;
            int mi = dev.IndexOf("&MI_", StringComparison.OrdinalIgnoreCase);
            foreach (var inst in d.GetSubKeyNames())
            {
                using var i = d.OpenSubKey(inst);
                using var par = i?.OpenSubKey("Device Parameters");
                if (Text(par, "PortName") is not { } port || !here.Contains(port)) continue;
                found[port] = new KodeUsb(port, mi < 0 ? Serial(inst) : Parent(usb, dev[..mi], inst));
            }
        }
        return [.. found.Values.OrderBy(k => k.Id, StringComparer.Ordinal)];
    }

    /// <summary>Windows makes up an id with & when the device has no serial number.</summary>
    private static string Serial(string instance) => instance.Contains('&') ? "" : instance.ToUpperInvariant();

    /// <summary>An interface of a composite device is called ParentIdPrefix&amp;interface: the serial number is its parent's.</summary>
    private static string Parent(RegistryKey usb, string dev, string child)
    {
        using var d = usb.OpenSubKey(dev);
        if (d != null)
            foreach (var inst in d.GetSubKeyNames())
            {
                using var i = d.OpenSubKey(inst);
                if (Text(i, "ParentIdPrefix") is { Length: > 0 } p && child.StartsWith(p + "&", StringComparison.OrdinalIgnoreCase)) return Serial(inst);
            }
        return "";
    }

    public (Opening, ICable?) Open(string port)
    {
        var path = port.StartsWith(@"\\", StringComparison.Ordinal) ? port : @"\\.\" + port;
        var h = Win.CreateFile(path, 0xC0000000, 0, 0, 3, 0, 0);
        if (h.IsInvalid) { int e = Marshal.GetLastPInvokeError(); h.Dispose(); return (e is 5 or 32 or 231 ? Opening.Busy : Opening.Failed, null); }
        // A pipe stands in for the port in the tests: same reads and writes, no line settings
        bool pipe = port.StartsWith(@"\\.\pipe\", StringComparison.Ordinal);
        if (!pipe && !Win.SetLines(h)) { h.Dispose(); return (Opening.Failed, null); }
        return (Opening.Open, new SerialCable(h, pipe));
    }
}

internal sealed unsafe class SerialCable(SafeFileHandle h, bool pipe) : ICable
{
    private int waiting = -1;

    public int Read(Span<byte> b, int ms)
    {
        if (h.IsClosed) return -1;
        ms = Math.Max(ms, 1);
        if (pipe)
        {
            uint there = 0;
            for (long until = Environment.TickCount64 + ms; ;)
            {
                if (!Win.PeekNamedPipe(h, null, 0, null, &there, null)) return -1;
                if (there > 0) break;
                if (Environment.TickCount64 >= until) return 0;
                Thread.Sleep(1);
            }
            b = b[..(int)Math.Min(there, (uint)b.Length)];
        }
        else if (ms != waiting)
        {
            // MAXDWORD, MAXDWORD, n: come back with the first bytes there are, or after n ms with none
            var t = new Win.CommTimeouts { ReadInterval = uint.MaxValue, ReadMultiplier = uint.MaxValue, ReadConstant = (uint)ms, WriteMultiplier = 0, WriteConstant = 1000 };
            if (!Win.SetCommTimeouts(h, &t)) return -1;
            waiting = ms;
        }
        uint n = 0;
        fixed (byte* p = b) if (!Win.ReadFile(h, p, (uint)b.Length, &n, 0)) return -1;
        // Some drivers go on answering "nothing" after the cable is pulled; asking for the port's state gives them away
        uint err;
        if (n == 0 && !pipe && !Win.ClearCommError(h, &err, 0)) return -1;
        return (int)n;
    }

    /// <summary>All or nothing: with the Kode's window there is always room, so 1 s without moving means the cable is dead.</summary>
    public int Write(ReadOnlySpan<byte> b)
    {
        if (h.IsClosed) return -1;
        uint n = 0;
        fixed (byte* p = b) if (!Win.WriteFile(h, p, (uint)b.Length, &n, 0)) return -1;
        return n == b.Length ? (int)n : -1;
    }

    public void Close() => h.Dispose();
}

internal static unsafe partial class Win
{
    [StructLayout(LayoutKind.Sequential)] internal struct CommTimeouts { public uint ReadInterval, ReadMultiplier, ReadConstant, WriteMultiplier, WriteConstant; }
    [StructLayout(LayoutKind.Sequential)]
    internal struct Dcb
    {
        public uint Length, BaudRate, Flags;
        public ushort Reserved, XonLim, XoffLim;
        public byte ByteSize, Parity, StopBits, XonChar, XoffChar, ErrorChar, EofChar, EvtChar;
        public ushort Reserved1;
    }

    [LibraryImport("kernel32", EntryPoint = "CreateFileW", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    internal static partial SafeFileHandle CreateFile(string name, uint access, uint share, nint sec, uint how, uint flags, nint template);
    [LibraryImport("kernel32", SetLastError = true)][return: MarshalAs(UnmanagedType.Bool)] internal static partial bool ReadFile(SafeFileHandle h, byte* b, uint n, uint* got, nint o);
    [LibraryImport("kernel32", SetLastError = true)][return: MarshalAs(UnmanagedType.Bool)] internal static partial bool WriteFile(SafeFileHandle h, byte* b, uint n, uint* put, nint o);
    [LibraryImport("kernel32", SetLastError = true)][return: MarshalAs(UnmanagedType.Bool)] internal static partial bool PeekNamedPipe(SafeFileHandle h, byte* b, uint n, uint* read, uint* there, uint* left);
    [LibraryImport("kernel32", SetLastError = true)][return: MarshalAs(UnmanagedType.Bool)] internal static partial bool SetCommTimeouts(SafeFileHandle h, CommTimeouts* t);
    [LibraryImport("kernel32", SetLastError = true)][return: MarshalAs(UnmanagedType.Bool)] internal static partial bool GetCommState(SafeFileHandle h, Dcb* d);
    [LibraryImport("kernel32", SetLastError = true)][return: MarshalAs(UnmanagedType.Bool)] internal static partial bool SetCommState(SafeFileHandle h, Dcb* d);
    [LibraryImport("kernel32", SetLastError = true)][return: MarshalAs(UnmanagedType.Bool)] internal static partial bool ClearCommError(SafeFileHandle h, uint* err, nint stat);
    [LibraryImport("kernel32", SetLastError = true)][return: MarshalAs(UnmanagedType.Bool)] internal static partial bool EscapeCommFunction(SafeFileHandle h, uint what);
    [LibraryImport("kernel32")] internal static partial uint SetThreadExecutionState(uint what);
    [LibraryImport("kernel32")][return: MarshalAs(UnmanagedType.Bool)] internal static partial bool AttachConsole(int pid);
    [LibraryImport("user32")][return: MarshalAs(UnmanagedType.Bool)] internal static partial bool DestroyIcon(nint h);

    internal static bool SetLines(SafeFileHandle h)
    {
        var d = new Dcb { Length = (uint)sizeof(Dcb) };
        if (!GetCommState(h, &d)) return false;
        // RTS first: from both on, dropping DTR alone would be the reset combination
        EscapeCommFunction(h, 4 /* CLRRTS */);
        d.BaudRate = 115200; d.ByteSize = 8; d.Parity = 0; d.StopBits = 0;
        d.Flags = 1;                    // binary; no parity, no flow control, DTR_CONTROL_DISABLE, RTS_CONTROL_DISABLE
        return SetCommState(h, &d);
    }
}
