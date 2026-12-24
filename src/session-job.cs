using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

internal static class SessionJob
{
    [StructLayout(LayoutKind.Sequential)]
    private struct BasicLimitInformation
    {
        internal long PerProcessUserTimeLimit, PerJobUserTimeLimit;
        internal uint LimitFlags;
        internal UIntPtr MinimumWorkingSetSize, MaximumWorkingSetSize;
        internal uint ActiveProcessLimit;
        internal UIntPtr Affinity;
        internal uint PriorityClass, SchedulingClass;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct IoCounters
    {
        internal ulong ReadOperations, WriteOperations, OtherOperations;
        internal ulong ReadBytes, WriteBytes, OtherBytes;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ExtendedLimitInformation
    {
        internal BasicLimitInformation BasicLimits;
        internal IoCounters Io;
        internal UIntPtr ProcessMemoryLimit, JobMemoryLimit;
        internal UIntPtr PeakProcessMemoryUsed, PeakJobMemoryUsed;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateJobObject(IntPtr attributes, string name);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetInformationJobObject(SafeFileHandle job, int informationClass,
        ref ExtendedLimitInformation information, int size);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool AssignProcessToJobObject(SafeFileHandle job, IntPtr process);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetCurrentProcess();

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct ProcessEntry
    {
        internal uint Size, Usage, Id;
        internal IntPtr DefaultHeap;
        internal uint Module, Threads, ParentId;
        internal int BasePriority;
        internal uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
        internal string FileName;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern SafeFileHandle CreateToolhelp32Snapshot(uint flags, uint processId);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool Process32First(SafeFileHandle snapshot, ref ProcessEntry process);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool Process32Next(SafeFileHandle snapshot, ref ProcessEntry process);

    // Keep the only handle alive until the supervisor exits, including on console close.
    private static SafeFileHandle session;

    internal static void Join()
    {
        const uint KillOnJobClose = 0x2000;
        const int ExtendedLimitClass = 9;
        var limits = new ExtendedLimitInformation();
        limits.BasicLimits.LimitFlags = KillOnJobClose;
        session = CreateJobObject(IntPtr.Zero, null);
        if (session.IsInvalid ||
            !SetInformationJobObject(session, ExtendedLimitClass, ref limits, Marshal.SizeOf(limits)) ||
            !AssignProcessToJobObject(session, GetCurrentProcess()))
        {
            throw new Win32Exception(Marshal.GetLastWin32Error(), "could not enable session process cleanup");
        }
    }

    internal static Process WatchHost()
    {
        const uint ProcessSnapshot = 0x00000002;
        int selfId;
        using (Process self = Process.GetCurrentProcess())
            selfId = self.Id;

        using (SafeFileHandle snapshot = CreateToolhelp32Snapshot(ProcessSnapshot, 0))
        {
            if (snapshot.IsInvalid)
                throw new Win32Exception(Marshal.GetLastWin32Error(), "could not find the console host");

            var entry = new ProcessEntry { Size = (uint)Marshal.SizeOf(typeof(ProcessEntry)) };
            for (bool found = Process32First(snapshot, ref entry); found; found = Process32Next(snapshot, ref entry))
            {
                if (entry.Id != selfId)
                    continue;

                Process host = Process.GetProcessById((int)entry.ParentId);
                try
                {
                    // Closing a console sends a control event. A forcibly terminated host
                    // can disappear without sending it, so also monitor the process handle.
                    host.Exited += (sender, e) => Environment.Exit(1);
                    host.EnableRaisingEvents = true;
                    return host;
                }
                catch
                {
                    host.Dispose();
                    throw;
                }
            }
        }
        throw new InvalidOperationException("could not find the console host");
    }
}
