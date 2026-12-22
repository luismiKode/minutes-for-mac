// SPDX-License-Identifier: GPL-3.0-or-later
//
// The engine without Windows: the same code against the fake Kode of pruebas/ on macOS, through a pseudoterminal.

using System.Runtime.InteropServices;
using Minutes;

Console.SetOut(new StreamWriter(Console.OpenStandardOutput()) { AutoFlush = true });
return Commands.Run(args, new PtyPorts(), null);

internal sealed unsafe partial class PtyPorts : IPorts
{
    public IReadOnlyList<KodeUsb> Find() => [];

    public (Opening, ICable?) Open(string port)
    {
        int fd = Pty.open(port, 2 | 0x20000 | 4);                    // macOS: O_RDWR | O_NOCTTY | O_NONBLOCK
        if (fd < 0) return (Opening.Failed, null);
        byte* t = stackalloc byte[256];
        if (Pty.tcgetattr(fd, t) != 0) { _ = Pty.close(fd); return (Opening.Failed, null); }
        Pty.cfmakeraw(t);
        _ = Pty.tcsetattr(fd, 0, t);
        return (Opening.Open, new Pty(fd));
    }
}

internal sealed unsafe partial class Pty(int fd) : ICable
{
    [StructLayout(LayoutKind.Sequential)] private struct PollFd { public int Fd; public short Events, Revents; }
    [LibraryImport("libc", StringMarshalling = StringMarshalling.Utf8)] internal static partial int open(string p, int flags);
    [LibraryImport("libc")] internal static partial int close(int fd);
    [LibraryImport("libc")] internal static partial int tcgetattr(int fd, byte* t);
    [LibraryImport("libc")] internal static partial int tcsetattr(int fd, int how, byte* t);
    [LibraryImport("libc")] internal static partial void cfmakeraw(byte* t);
    [LibraryImport("libc", SetLastError = true)] private static partial nint read(int fd, byte* b, nint n);
    [LibraryImport("libc", SetLastError = true)] private static partial nint write(int fd, byte* b, nint n);
    [LibraryImport("libc")] private static partial int poll(PollFd* f, uint n, int ms);

    private bool open_ = true;
    private static bool Again => Marshal.GetLastPInvokeError() is 35 or 4;      // EAGAIN, EINTR

    public int Read(Span<byte> b, int ms)
    {
        if (!open_) return -1;
        var f = new PollFd { Fd = fd, Events = 1 };
        if (poll(&f, 1, ms) <= 0) return 0;
        fixed (byte* p = b) { var n = (int)read(fd, p, b.Length); return n > 0 ? n : n < 0 && Again ? 0 : -1; }
    }
    public int Write(ReadOnlySpan<byte> b)
    {
        if (!open_) return -1;
        fixed (byte* p = b) { var n = (int)write(fd, p, b.Length); return n >= 0 ? n : Again ? 0 : -1; }
    }
    public void Close() { if (open_) { open_ = false; _ = close(fd); } }
}
