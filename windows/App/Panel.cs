// SPDX-License-Identifier: GPL-3.0-or-later
//
// The panel that opens from the notification area. It is rebuilt when something changes shape; the clock and the meters only move.

using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;

namespace Minutes.App;

internal enum Page { Main, Settings, TellEveryone }

internal sealed class Panel : Border
{
    private static readonly Color Red = Color.FromRgb(0xC9, 0x30, 0x3D), Amber = Color.FromRgb(0xFF, 0xAC, 0x00), Green = Color.FromRgb(0x31, 0xC4, 0x5A);
    private readonly Settings set;
    private readonly bool dark;
    private readonly StackPanel body = new();
    private string shape = "";
    private TextBlock? clock;
    private Meter? meeting, you;
    private State s = new();
    private Page page;
    public IReadOnlyList<Input> Inputs = [];
    public bool AtLogin, Released;
    public Action? Record, Switch, Stop, Quit, Changed, ChooseFolder;
    public Action<bool>? Release, SetAtLogin;
    public Action<string>? OpenLink;

    public Panel(Settings settings, bool dark)
    {
        set = settings; this.dark = dark;
        Width = 340; Padding = new(18); CornerRadius = new(10); BorderThickness = new(1);
        Background = B(dark ? 0xFF1F1F1F : 0xFFF9F9F9); BorderBrush = B(dark ? 0xFF3A3A3A : 0xFFD5D5D5);
        TextElement.SetFontFamily(this, new("Segoe UI Variable Text, Segoe UI")); TextElement.SetFontSize(this, 14); TextElement.SetForeground(this, Ink);
        Child = body;
    }

    private static SolidColorBrush B(uint c) { var b = new SolidColorBrush(Color.FromArgb((byte)(c >> 24), (byte)(c >> 16), (byte)(c >> 8), (byte)c)); b.Freeze(); return b; }
    private Brush Ink => B(dark ? 0xFFF3F3F3 : 0xFF1B1B1B);
    private Brush Soft => B(dark ? 0xFFB4B4B4 : 0xFF5C5C5C);
    private Brush Fill => B(dark ? 0xFF2D2D2D : 0xFFECECEC);

    public void Go(Page p) { page = p; Show(s); }

    public void Show(State now)
    {
        s = now;
        var k = string.Join('|', page, s.Kode, s.Recording, s.Notice, s.MicSilent, set.Started, set.WithMic, set.MicId, set.Listen, set.KeepCopy, set.Folder, set.Kode, AtLogin, Released,
            string.Join(',', s.Kodes.Select(x => x.Id)), string.Join(',', Inputs.Select(x => x.Id)));
        if (k != shape)
        {
            shape = k; clock = null; meeting = you = null;
            body.Children.Clear();
            if (!set.Started) First(); else if (page == Page.TellEveryone) Tell(); else if (page == Page.Settings) Options(); else Main();
        }
        if (clock != null) clock.Text = Words.Time(s.Ms);
        meeting?.Set(s.Meeting); you?.Set(s.You);
    }

    // ---- pieces

    private void Add(UIElement e, double top = 12) { if (e is FrameworkElement f && body.Children.Count > 0) f.Margin = new(f.Margin.Left, top, f.Margin.Right, 0); body.Children.Add(e); }
    private TextBlock T(string t, double size = 14, bool bold = false, Brush? ink = null, bool centre = false) => new()
    {
        Text = t, FontSize = size, FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal, Foreground = ink ?? Ink, TextWrapping = TextWrapping.Wrap,
        TextAlignment = centre ? TextAlignment.Center : TextAlignment.Left,
    };

    private Button Big(string t, Action? go, bool red = true, bool on = true)
    {
        var ink = !on ? Soft : red ? Brushes.White : Ink;
        var b = new Button { Content = new TextBlock { Text = t, FontWeight = FontWeights.SemiBold, FontSize = 15, Foreground = ink }, IsEnabled = on, Cursor = Cursors.Hand, Height = 42, HorizontalAlignment = HorizontalAlignment.Stretch, Template = Round(8), Background = !on || !red ? Fill : new SolidColorBrush(Red) };
        AutomationProperties.SetName(b, t);
        b.Click += (_, _) => go?.Invoke();
        return b;
    }
    private Button Plain(string t, Action? go)
    {
        var b = new Button { Content = new TextBlock { Text = t, Foreground = Soft }, Background = Brushes.Transparent, Cursor = Cursors.Hand, Padding = new(6, 3, 6, 3), Margin = new(-6, 0, -6, 0), Template = Round(4), HorizontalAlignment = HorizontalAlignment.Left };
        AutomationProperties.SetName(b, t);
        b.Click += (_, _) => go?.Invoke();
        return b;
    }
    private static ControlTemplate Round(double r)
    {
        var t = new ControlTemplate(typeof(Button));
        var b = new FrameworkElementFactory(typeof(Border), "b");
        b.SetValue(Border.CornerRadiusProperty, new CornerRadius(r));
        b.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(Control.BackgroundProperty));
        b.SetValue(Border.PaddingProperty, new TemplateBindingExtension(Control.PaddingProperty));
        var c = new FrameworkElementFactory(typeof(ContentPresenter));
        c.SetValue(HorizontalAlignmentProperty, HorizontalAlignment.Center); c.SetValue(VerticalAlignmentProperty, VerticalAlignment.Center);
        b.AppendChild(c); t.VisualTree = b;
        foreach (var (p, o) in new[] { (UIElement.IsMouseOverProperty, 0.88), (System.Windows.Controls.Primitives.ButtonBase.IsPressedProperty, 0.72) })
        {
            var g = new Trigger { Property = p, Value = true }; g.Setters.Add(new Setter(OpacityProperty, o, "b")); t.Triggers.Add(g);
        }
        return t;
    }

    private Border Note(string title, string detail, bool good, string? link = null, string? to = null)
    {
        var words = new StackPanel();
        words.Children.Add(T(title, bold: true));
        var d = T(detail, 13, ink: Soft); d.Margin = new(0, 2, 0, 0); words.Children.Add(d);
        if (link != null) { var l = Plain(link, () => OpenLink?.Invoke(to!)); ((TextBlock)l.Content).TextDecorations = TextDecorations.Underline; l.Margin = new(-6, 4, 0, 0); words.Children.Add(l); }
        var g = new DockPanel();
        var dot = new Ellipse { Width = 10, Height = 10, Fill = new SolidColorBrush(good ? Green : Amber), Margin = new(0, 5, 10, 0), VerticalAlignment = VerticalAlignment.Top };
        DockPanel.SetDock(dot, Dock.Left); g.Children.Add(dot); g.Children.Add(words);
        return new Border { Background = Fill, CornerRadius = new(8), Padding = new(12), Child = g };
    }

    private void Foot(params (string, Action?)[] items)
    {
        Add(new Border { Height = 1, Background = Fill }, 16);
        var g = new DockPanel { LastChildFill = false };
        for (int i = 0; i < items.Length; i++) { var b = Plain(items[i].Item1, items[i].Item2); if (i > 0 && i < items.Length - 1) b.Margin = new(12, 0, 0, 0); DockPanel.SetDock(b, i == items.Length - 1 && i > 0 ? Dock.Right : Dock.Left); g.Children.Add(b); }
        Add(g, 10);
    }

    // ---- pages

    private void First()
    {
        Add(new Image { Source = new BitmapImage(new Uri("pack://application:,,,/app.png")), Width = 64, Height = 64, HorizontalAlignment = HorizontalAlignment.Center });
        Add(T("Meetings, straight to your Kode", 19, true, centre: true));
        Add(T("Minutes records what this PC plays and your microphone, and saves it on your Kode's card. Nothing goes to the internet.", ink: Soft, centre: true), 8);
        Add(T("When you press the blue button on a connected Kode, this PC's audio and your microphone join in. It never starts by itself.", ink: Soft, centre: true), 8);
        Add(Note("Untested beta", "Nobody has tried this version with a real Kode yet. Make a short test recording before you rely on it.", false), 14);
        Add(Big("Got it", () => { set.Started = true; Changed?.Invoke(); Show(s); }), 14);
        Foot(("Quit", Quit));
    }

    private void Tell()
    {
        Add(T("Tell everyone first", 19, true));
        Add(T("Let the people in the meeting know you're recording. In many places you need their permission.", ink: Soft), 8);
        Add(Big("They know. Record", () => { set.ToldEveryone = true; page = Page.Main; Changed?.Invoke(); Show(s); Record?.Invoke(); }), 16);
        Add(Big("Not now", () => Go(Page.Main), red: false), 8);
    }

    private void Main()
    {
        var (t, tone) = Words.Status(s, set.WithMic);
        var row = new DockPanel();
        var dot = new Ellipse { Width = 9, Height = 9, Margin = new(0, 6, 10, 0), VerticalAlignment = VerticalAlignment.Top, Fill = tone switch { Tone.Good => new SolidColorBrush(Green), Tone.Careful => new SolidColorBrush(Amber), Tone.Red => new SolidColorBrush(Red), _ => Soft } };
        DockPanel.SetDock(dot, Dock.Left); row.Children.Add(dot); row.Children.Add(T(t));
        Add(row);

        bool pc = s.Recording is Recording.Pc or Recording.Closing;
        if (s.Kodes.Count > 1 && s.Recording == Recording.No)
            Add(Pick("Kode", s.Kode == KodeIs.Choose ? [("", "Choose..."), .. s.Kodes.Select(k => (k.Id, k.Short))] : s.Kodes.Select(k => (k.Id, k.Short)), s.Kode == KodeIs.Choose ? "" : set.Kode, v => set.Kode = v));
        if (pc || s.Recording == Recording.KodeMic)
        {
            clock = new TextBlock { FontSize = 46, FontWeight = FontWeights.SemiBold, Foreground = Ink, HorizontalAlignment = HorizontalAlignment.Center, FontFamily = new("Segoe UI Variable Display, Segoe UI") };
            Typography.SetNumeralAlignment(clock, FontNumeralAlignment.Tabular);
            Add(clock, 6);
        }
        if (pc)
        {
            meeting = new Meter("Meeting", Ink, Fill, Red); Add(meeting, 8);
            if (set.WithMic) { you = new Meter("You", Ink, Fill, Red); Add(you, 8); }
            if (set.WithMic && s.MicSilent) Add(Note("Your mic is silent", "Check the microphone in Settings, and that Windows lets desktop apps use it.", false, "Open Windows microphone settings", "ms-settings:privacy-microphone"));
        }
        else if (s.Notice != Notice.None && s.Recording != Recording.Opening)
        {
            var (a, b, good) = Words.Of(s.Notice, s.Ms);
            Add(Note(a, b, good));
        }
        switch (s.Recording)
        {
            case Recording.No:
                if (s.Kode == KodeIs.Released) { Add(Big("Use my Kode again", () => Release?.Invoke(false), red: false), 14); break; }
                Add(Big("Record meeting", () => { if (set.ToldEveryone) Record?.Invoke(); else Go(Page.TellEveryone); }, on: s.Kode is KodeIs.Ready or KodeIs.OtherApp), 14);
                if (s.Kode == KodeIs.Ready && set.Listen) Add(T("Or press the blue button on your Kode.", 13, ink: Soft, centre: true), 8);
                break;
            case Recording.Opening: Add(Big("Starting...", null, on: false), 14); break;
            case Recording.Pc: Add(Big("Stop", Stop), 14); break;
            case Recording.Closing: Add(Big("Saving...", null, on: false), 14); break;
            case Recording.KodeMic:
                if (s.Kode == KodeIs.Ready) Add(Big("Switch to PC audio", Switch, red: false), 14);
                Add(Big("Stop", Stop), 8);
                break;
        }
        if (s.Recording == Recording.No && s.Kode is KodeIs.Ready or KodeIs.OtherApp or KodeIs.Silent or KodeIs.Old or KodeIs.Looking) Foot(("Settings", () => Go(Page.Settings)), ("Release Kode", () => Release?.Invoke(true)), ("Quit", Quit));
        else Foot(("Settings", () => Go(Page.Settings)), ("Quit", Quit));
    }

    private void Options()
    {
        Add(T("Settings", 19, true));
        Add(Tick("Record my microphone too", null, set.WithMic, v => set.WithMic = v));
        if (set.WithMic) Add(Pick("Microphone", [("", "The one Windows uses for calls"), .. Inputs.Select(i => (i.Id, i.Name))], set.MicId ?? "", v => set.MicId = v.Length > 0 ? v : null));
        Add(Tick("Join in with the blue button", "Uses this PC's audio when you record on a connected Kode.", set.Listen, v => set.Listen = v));
        Add(Tick("Keep a copy on this PC", "About 115 MB per hour.", set.KeepCopy, v => { if (v && set.Folder == null) ChooseFolder?.Invoke(); set.KeepCopy = v && set.Folder != null; }));
        if (set.KeepCopy) { var b = Plain("Folder: " + System.IO.Path.GetFileName(set.Folder), ChooseFolder); b.Margin = new(22, 0, 0, 0); Add(b, 2); }
        Add(Tick("Open when I sign in", null, AtLogin, v => { SetAtLogin?.Invoke(v); }));
        Foot(("Back", () => Go(Page.Main)), ("Source code", () => OpenLink?.Invoke("https://github.com/luismiKode/minutes-for-mac")));
    }

    private CheckBox Tick(string t, string? more, bool on, Action<bool> go)
    {
        var w = new StackPanel(); w.Children.Add(T(t)); if (more != null) w.Children.Add(T(more, 13, ink: Soft));
        var c = new CheckBox { Content = w, IsChecked = on, VerticalContentAlignment = VerticalAlignment.Top, HorizontalContentAlignment = HorizontalAlignment.Stretch };
        AutomationProperties.SetName(c, t);
        c.Click += (_, _) => { go(c.IsChecked == true); Changed?.Invoke(); shape = ""; Show(s); };
        return c;
    }
    private StackPanel Pick(string t, IEnumerable<(string Id, string Name)> all, string? now, Action<string> go)
    {
        var c = new ComboBox { Margin = new(0, 4, 0, 0), HorizontalAlignment = HorizontalAlignment.Stretch };
        AutomationProperties.SetName(c, t);
        foreach (var (id, name) in all) { var i = new ComboBoxItem { Content = name, Tag = id }; c.Items.Add(i); if (id == now) c.SelectedItem = i; }
        c.SelectionChanged += (_, _) => { if (c.SelectedItem is ComboBoxItem { Tag: string id }) { go(id); Changed?.Invoke(); } };
        var p = new StackPanel(); p.Children.Add(T(t, 13, ink: Soft)); p.Children.Add(c);
        return p;
    }
}

internal sealed class Meter : DockPanel
{
    private const int N = 30;
    private readonly Rectangle[] bars = new Rectangle[N];
    private readonly Brush off, on;
    private int lit;
    public Meter(string name, Brush ink, Brush off, Color on)
    {
        this.off = off; this.on = new SolidColorBrush(on);
        var t = new TextBlock { Text = name, Width = 70, Foreground = ink, VerticalAlignment = VerticalAlignment.Center };
        SetDock(t, Dock.Left); Children.Add(t);
        var g = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        for (int i = 0; i < N; i++) { bars[i] = new Rectangle { Width = 4, Height = 14, RadiusX = 2, RadiusY = 2, Fill = off, Margin = new(i == 0 ? 0 : 3, 0, 0, 0) }; g.Children.Add(bars[i]); }
        Children.Add(g);
        AutomationProperties.SetName(this, name + " level");
    }
    public void Set(float v)
    {
        int n = Math.Clamp((int)Math.Ceiling(v * N), 0, N);
        for (int i = Math.Min(n, lit); i < Math.Max(n, lit); i++) bars[i].Fill = i < n ? on : off;
        lit = n;
    }
}
