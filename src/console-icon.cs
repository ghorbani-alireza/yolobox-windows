using System;
using System.IO;
using System.Runtime.InteropServices;

internal static class ConsoleIcon
{
    private const uint ImageIcon = 1;
    private const uint LoadFromFile = 0x0010;
    private const uint DefaultSize = 0x0040;
    private const uint SetIcon = 0x0080;
    private static readonly Guid AppUserModel = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetConsoleWindow();

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr LoadImage(IntPtr instance, string name, uint type, int width, int height, uint flags);

    [DllImport("user32.dll")]
    private static extern IntPtr SendMessage(IntPtr window, uint message, IntPtr parameter, IntPtr data);

    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int index);

    [DllImport("shell32.dll", PreserveSig = false)]
    private static extern void SHGetPropertyStoreForWindow(IntPtr window, ref Guid iid, out IPropertyStore store);

    [StructLayout(LayoutKind.Sequential)]
    private struct PropertyKey
    {
        internal Guid Format;
        internal uint Id;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct PropVariant
    {
        internal ushort Type, Reserved1, Reserved2, Reserved3;
        internal IntPtr Value;
        // The native union must also have room for a count and a pointer.
        internal IntPtr ReservedUnion;
    }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPropertyStore
    {
        uint GetCount();
        void GetAt(uint index, out PropertyKey key);
        void GetValue(ref PropertyKey key, out PropVariant value);
        void SetValue(ref PropertyKey key, ref PropVariant value);
    }

    internal static void Apply(string agent)
    {
        try
        {
            string path = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "icons", agent + ".ico");
            IntPtr window = GetConsoleWindow();
            if (window == IntPtr.Zero)
                return;

            IntPtr icon = LoadImage(IntPtr.Zero, path, ImageIcon, 0, 0, LoadFromFile | DefaultSize);
            if (icon == IntPtr.Zero)
                return;

            // The window references the handles until this console session ends.
            IntPtr small = LoadImage(IntPtr.Zero, path, ImageIcon, GetSystemMetrics(49), GetSystemMetrics(50), LoadFromFile);
            SendMessage(window, SetIcon, (IntPtr)1, icon);
            SendMessage(window, SetIcon, IntPtr.Zero, small == IntPtr.Zero ? icon : small);

            SetTaskbarGroup(window, agent);
        }
        catch (COMException)
        {
            // The console icon works even when Explorer rejects the grouping change.
        }
    }

    private static void SetTaskbarGroup(IntPtr window, string agent)
    {
        Guid iid = typeof(IPropertyStore).GUID;
        IPropertyStore store;
        SHGetPropertyStoreForWindow(window, ref iid, out store);
        try
        {
            // A running agent needs the original project's working directory and sandbox logon.
            // Set PreventPinning first so Explorer won't offer a generic console relaunch.
            var preventPinning = new PropertyKey { Format = AppUserModel, Id = 9 };
            var enabled = new PropVariant { Type = (ushort)VarEnum.VT_BOOL, Value = new IntPtr(-1) };
            store.SetValue(ref preventPinning, ref enabled);

            var appId = new PropertyKey { Format = AppUserModel, Id = 5 };
            var id = new PropVariant
            {
                Type = (ushort)VarEnum.VT_LPWSTR,
                Value = Marshal.StringToCoTaskMemUni("WindowsAgentLauncher.Console." + agent)
            };
            try
            {
                store.SetValue(ref appId, ref id);
            }
            finally
            {
                Marshal.FreeCoTaskMem(id.Value);
            }
        }
        finally
        {
            Marshal.ReleaseComObject(store);
        }
    }
}
