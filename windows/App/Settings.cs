// SPDX-License-Identifier: GPL-3.0-or-later

using System.IO;
using System.Text.Json;
using Microsoft.Win32;

namespace Minutes.App;

public sealed class Settings
{
    public bool WithMic { get; set; } = true;
    public string? MicId { get; set; }
    public bool Listen { get; set; } = true;
    public string? Kode { get; set; }
    public bool KeepCopy { get; set; }
    public string? Folder { get; set; }
    public bool Started { get; set; }            // the first screen has been read and accepted
    public bool ToldEveryone { get; set; }

    private static string Path_ => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Minutes for Windows", "settings.json");

    public static Settings Load()
    {
        try { return JsonSerializer.Deserialize<Settings>(File.ReadAllText(Path_)) ?? new(); }
        catch (Exception x) when (x is IOException or JsonException or UnauthorizedAccessException) { return new(); }
    }
    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(Path_)!);
            File.WriteAllText(Path_ + ".new", JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true }));
            File.Move(Path_ + ".new", Path_, true);
        }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException) { }
    }

    public WavCopy? NewCopy()
    {
        if (!KeepCopy || Folder == null) return null;
        Directory.CreateDirectory(Folder);
        return new WavCopy(Path.Combine(Folder, $"Meeting {DateTime.Now:yyyy-MM-dd HH.mm.ss}.wav"));
    }

    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run", RunName = "Minutes for Windows";
    public static bool AtLogin
    {
        get { using var k = Registry.CurrentUser.OpenSubKey(RunKey); return k?.GetValue(RunName) is string s && s == $"\"{Environment.ProcessPath}\""; }
        set
        {
            using var k = Registry.CurrentUser.CreateSubKey(RunKey);
            if (value) k.SetValue(RunName, $"\"{Environment.ProcessPath}\""); else k.DeleteValue(RunName, false);
        }
    }
}
