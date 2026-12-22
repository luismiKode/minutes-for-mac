// SPDX-License-Identifier: GPL-3.0-or-later
//
// Minutes for Windows: the notification area app that gives the Kode a meeting's audio. With --cli, the tests' command line.

using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;
using D = System.Drawing;
using WF = System.Windows.Forms;

namespace Minutes.App;

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        if (args is ["--cli", .. var rest])
        {
            Win.AttachConsole(-1);
            Console.SetOut(new StreamWriter(Console.OpenStandardOutput()) { AutoFlush = true });
            try
            {
                return rest.FirstOrDefault() switch
                {
                    "render" => Tests.Render(rest.ElementAtOrDefault(1) ?? "."),
                    "test-port" => Tests.Port(),
                    "test-registry" => Tests.Registry_(),
                    "test-tone" => Tests.PlayTone(),
                    "test-sound" => Tests.Sound(rest.ElementAtOrDefault(1) ?? "sound.wav"),
                    _ => Commands.Run(rest, new SerialPorts(), LiveSource.Open),
                };
            }
            catch (Exception x) { Console.WriteLine(x); return 1; }
        }
        using var one = new Mutex(true, @"Local\diy.kode.minutes-for-windows", out var first);
        using var show = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\diy.kode.minutes-for-windows.show");
        if (!first) { show.Set(); return 0; }
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown, ThemeMode = ThemeMode.System };
        using var tray = new Tray(app, show);
        return app.Run();
    }
}

internal sealed class Tray : IDisposable
{
    private readonly Application app;
    private readonly Settings set = Settings.Load();
    private readonly Engine engine;
    private readonly WF.NotifyIcon icon = new();
    private readonly RegisteredWaitHandle wait;
    private readonly Dispatcher ui = Dispatcher.CurrentDispatcher;
    private Window? win; private Panel? panel;
    private State s = new();
    private string drawn = "";
    private bool released, busy; private long closed;

    public Tray(Application a, EventWaitHandle show)
    {
        app = a;
        engine = new Engine(new SerialPorts(), LiveSource.Open)
        {
            Copy = () => set.NewCopy(),
            KeepAwake = on => Win.SetThreadExecutionState(on ? 0x80000001 : 0x80000000),      // the PC, not the screen
        };
        Pass();
        engine.Changed = x => ui.BeginInvoke(() => Arrived(x));
        icon.MouseClick += (_, e) => { if (e.Button is WF.MouseButtons.Left or WF.MouseButtons.Right) Toggle(); };
        icon.BalloonTipClicked += (_, _) => Open();
        Draw();
        icon.Visible = true;
        SystemEvents.PowerModeChanged += Power;
        SystemEvents.SessionEnding += Ending;
        wait = ThreadPool.RegisterWaitForSingleObject(show, (_, _) => ui.BeginInvoke(Open), null, -1, false);
        engine.Start();
        if (!set.Started) ui.BeginInvoke(Open, DispatcherPriority.ApplicationIdle);
    }

    private void Pass() => engine.Set(new Options(set.WithMic, set.MicId, set.Listen, set.Kode, set.Started, released));

    private void Arrived(State x)
    {
        var before = s; s = x;
        // the first time, if it began on the Kode, it's said once and in words
        if (x.Recording == Recording.Pc && before.Recording != Recording.Pc && !set.ToldEveryone)
        {
            set.ToldEveryone = true; set.Save();
            icon.ShowBalloonTip(6000, "Recording", "Remember to tell everyone you're recording.", WF.ToolTipIcon.None);
        }
        if (x.Notice != before.Notice && x.Notice is not (Notice.None or Notice.Saved or Notice.StoppedOnKode) && win is not { IsVisible: true })
        {
            var (t, d, _) = Words.Of(x.Notice, x.Ms);
            icon.ShowBalloonTip(8000, t, d, WF.ToolTipIcon.None);
        }
        Draw();
        if (win is { IsVisible: true }) { panel!.Show(s); }
    }

    private static bool Light(string name) { using var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"); return k?.GetValue(name) is int v && v != 0; }

    private void Draw()
    {
        bool rec = s.Recording is Recording.Pc or Recording.Closing or Recording.KodeMic, light = Light("SystemUsesLightTheme"), off = s.Kodes.Count == 0;
        var text = "Minutes: " + (rec ? Words.Time(s.Ms) + ", " : "") + Words.Status(s, set.WithMic).Item1;
        if (text.Length > 63) text = text[..63];
        if (icon.Text != text) icon.Text = text;
        var k = $"{rec}{light}{off}{WF.SystemInformation.SmallIconSize.Width}";
        if (k == drawn) return;
        drawn = k;
        var old = icon.Icon;
        icon.Icon = Pulse(WF.SystemInformation.SmallIconSize.Width, rec ? D.Color.FromArgb(0xE8, 0x3B, 0x4A) : light ? D.Color.Black : D.Color.White, off ? 110 : 255, off);
        old?.Dispose();
    }

    /// <summary>The line of the Minutes icon; flat with no Kode.</summary>
    internal static D.Icon Pulse(int n, D.Color c, int alpha, bool flat)
    {
        using var b = new D.Bitmap(n, n);
        using (var g = D.Graphics.FromImage(b))
        using (var pen = new D.Pen(D.Color.FromArgb(alpha, c), Math.Max(1.6f, n / 9f)) { LineJoin = D.Drawing2D.LineJoin.Round, StartCap = D.Drawing2D.LineCap.Round, EndCap = D.Drawing2D.LineCap.Round })
        {
            g.SmoothingMode = D.Drawing2D.SmoothingMode.AntiAlias;
            (float, float)[] p = flat ? [(9, 32), (55, 32)] : [(9, 32), (20, 32), (24, 26), (29, 46), (35, 14), (40, 38), (43, 32), (55, 32)];
            float u = n / 52f;
            g.DrawLines(pen, [.. p.Select(q => new D.PointF((q.Item1 - 6) * u, n / 2f + (q.Item2 - 30) * u))]);
        }
        var h = b.GetHicon();
        try { using var i = D.Icon.FromHandle(h); return (D.Icon)i.Clone(); } finally { Win.DestroyIcon(h); }
    }

    private void Toggle() { if (win is { IsVisible: true }) win.Hide(); else if (Environment.TickCount64 - closed > 250) Open(); }

    private void Open()
    {
        if (busy) return;
        if (win == null)
        {
            win = new Window { Title = "Minutes", WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, ShowInTaskbar = false, Topmost = true, SizeToContent = SizeToContent.WidthAndHeight, AllowsTransparency = true, Background = Brushes.Transparent, ShowActivated = true };
            win.Deactivated += (_, _) => { if (!busy) { win.Hide(); closed = Environment.TickCount64; } };
            win.PreviewKeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Escape) win.Hide(); };
            win.SizeChanged += (_, _) => Place();
            win.Closing += (_, e) => { if (!busy) { e.Cancel = true; win.Hide(); } };
        }
        panel = new Panel(set, !Light("AppsUseLightTheme"))
        {
            Inputs = Devices.List(), AtLogin = Settings.AtLogin, Released = released,
            Record = engine.Record, Switch = engine.SwitchToPc, Stop = engine.Stop, Quit = Quit,
            Changed = () => { set.Save(); Pass(); },
            ChooseFolder = Folder,
            Release = on => { released = on; panel!.Released = on; Pass(); },
            SetAtLogin = on => { try { Settings.AtLogin = on; } catch (UnauthorizedAccessException) { } panel!.AtLogin = Settings.AtLogin; },
            OpenLink = u => { try { Process.Start(new ProcessStartInfo(u) { UseShellExecute = true }); } catch (Win32Exception) { } },
        };
        win.Content = panel;
        panel.Show(s);
        win.Show(); Place(); win.Activate();
    }

    /// <summary>Next to the clock, wherever the taskbar is.</summary>
    private void Place()
    {
        if (win == null) return;
        var a = SystemParameters.WorkArea;
        win.Left = a.Right - win.ActualWidth - 12;
        win.Top = SystemParameters.WorkArea.Top > 0 ? a.Top + 12 : a.Bottom - win.ActualHeight - 12;
    }

    private void Folder()
    {
        busy = true;
        try
        {
            var d = new OpenFolderDialog { Title = "Choose a folder for copies of your recordings" };
            if (d.ShowDialog(win) == true) { set.Folder = d.FolderName; set.KeepCopy = true; set.Save(); Pass(); panel?.Show(s); }
        }
        finally { busy = false; }
    }

    private void Quit()
    {
        if (s.Recording is Recording.Pc or Recording.Opening)
        {
            busy = true;
            var ok = MessageBox.Show(win!, "Your Kode will keep recording with its own mic.", "Quit while recording?", MessageBoxButton.OKCancel) == MessageBoxResult.OK;
            busy = false;
            if (!ok) return;
        }
        busy = true;
        engine.Quit(2500);
        app.Shutdown();
    }

    private void Power(object _, PowerModeChangedEventArgs e) { if (e.Mode == PowerModes.Suspend) engine.Sleep(1800); else if (e.Mode == PowerModes.Resume) engine.Wake(); }
    private void Ending(object _, SessionEndingEventArgs e) => engine.Quit(1800);

    public void Dispose()
    {
        SystemEvents.PowerModeChanged -= Power; SystemEvents.SessionEnding -= Ending;
        wait.Unregister(null);
        icon.Visible = false; icon.Dispose();
    }
}
