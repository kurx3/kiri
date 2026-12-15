// KiriWheel: lets the Kiri menu scroll with the mouse wheel.
// Scripts cannot read the wheel, so this counts wheel notches and writes the running total to
// kiri_wheel.txt, where the menu reads it. Keep KiriWheel.exe in the same folder as kiri.lua.
// It uses only the wheel, and only while Roblox is the window in front. No keys, clicks or positions are kept.
// Quit it from its tray icon. Build: csc /target:winexe /optimize KiriWheel.cs
using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

class KiriWheel : NativeWindow
{
    [StructLayout(LayoutKind.Sequential)]
    struct Device { public ushort Page, Usage; public uint Flags; public IntPtr Window; }
    [DllImport("user32.dll", SetLastError = true)] static extern bool RegisterRawInputDevices(Device[] d, uint count, uint size);
    [DllImport("user32.dll")] static extern uint GetRawInputData(IntPtr h, uint command, byte[] data, ref uint size, uint header);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);

    static readonly int Header = 8 + 2 * IntPtr.Size;
    readonly byte[] data = new byte[128];
    readonly string file, session = (DateTime.UtcNow.Ticks / 10000 % 1000000000).ToString();
    long total;
    IntPtr lastWindow;
    bool lastIsRoblox;

    KiriWheel(string file)
    {
        this.file = file;
        CreateHandle(new CreateParams());
        Save();
        var mouse = new Device { Page = 1, Usage = 2, Flags = 0x100, Window = Handle };     // 0x100: also while another window is in front
        if (!RegisterRawInputDevices(new[] { mouse }, 1, (uint)Marshal.SizeOf(typeof(Device))))
            throw new Exception("Windows refused access to the mouse wheel (error " + Marshal.GetLastWin32Error() + ").");
    }

    bool RobloxInFront()
    {
        IntPtr window = GetForegroundWindow();
        if (window != lastWindow)
        {
            lastWindow = window;
            lastIsRoblox = false;
            uint id;
            GetWindowThreadProcessId(window, out id);
            try { using (var p = Process.GetProcessById((int)id)) lastIsRoblox = p.ProcessName.StartsWith("RobloxPlayer", StringComparison.OrdinalIgnoreCase); }
            catch { }
        }
        return lastIsRoblox;
    }

    void Save()
    {
        var bytes = Encoding.ASCII.GetBytes((session + " " + total).PadRight(32));
        try { using (var s = new FileStream(file, FileMode.OpenOrCreate, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete)) s.Write(bytes, 0, bytes.Length); }
        catch (IOException) { }     // busy for a moment: the next notch writes the full total anyway
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x00FF)
        {
            uint size = (uint)data.Length;
            uint got = GetRawInputData(m.LParam, 0x10000003, data, ref size, (uint)Header);
            if (got != uint.MaxValue && BitConverter.ToInt32(data, 0) == 0 && (BitConverter.ToUInt16(data, Header + 4) & 0x0400) != 0 && RobloxInFront())
            {
                total += BitConverter.ToInt16(data, Header + 6);
                Save();
            }
        }
        base.WndProc(ref m);
    }

    static Icon MakeIcon()
    {
        using (var b = new Bitmap(32, 32))
        {
            using (var g = Graphics.FromImage(b))
            using (var body = new Pen(Color.FromArgb(0xA7, 0x8B, 0xFA), 3))
            using (var wheel = new SolidBrush(Color.White))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.DrawArc(body, 7, 2, 18, 18, 180, 180);
                g.DrawArc(body, 7, 12, 18, 18, 0, 180);
                g.DrawLine(body, 7, 11, 7, 21);
                g.DrawLine(body, 25, 11, 25, 21);
                g.FillRectangle(wheel, 14, 8, 4, 8);
            }
            return Icon.FromHandle(b.GetHicon());
        }
    }

    [STAThread]
    static void Main(string[] args)
    {
        bool first;
        using (var only = new Mutex(true, "KiriWheel.single", out first))
        {
            if (!first) return;
            string folder = args.Length > 0 ? args[0] : AppDomain.CurrentDomain.BaseDirectory;
            if (!Directory.Exists(folder)) { MessageBox.Show("The folder was not found:\n" + folder, "Kiri wheel"); return; }
            string file = Path.Combine(folder, "kiri_wheel.txt");
            try
            {
                var wheel = new KiriWheel(file);
                var menu = new ContextMenuStrip();
                menu.Items.Add("Quit", null, delegate { Application.ExitThread(); });
                using (var tray = new NotifyIcon { Icon = MakeIcon(), Text = "Kiri wheel: scrolling for the menu", ContextMenuStrip = menu, Visible = true })
                {
                    Application.Run();
                    tray.Visible = false;
                }
                wheel.DestroyHandle();
            }
            catch (Exception e) { MessageBox.Show(e.Message, "Kiri wheel"); }
            try { File.Delete(file); } catch { }
            GC.KeepAlive(only);
        }
    }
}
