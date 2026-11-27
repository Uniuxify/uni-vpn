param(
    [Parameter(Mandatory)]
    [string]$ArchivePath
)

$ErrorActionPreference = 'Stop'
$archive = Get-Item -LiteralPath $ArchivePath
& (Join-Path $PSScriptRoot 'verify-windows-package.ps1') -ArchivePath $archive.FullName
if (Get-Process -Name uni_vpn_client -ErrorAction SilentlyContinue) {
    throw 'Close the existing Uni VPN window before testing the portable build.'
}

if (-not ('UniVpnPortableStartup' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

public static class UniVpnPortableStartup {
    private const uint LoadAsResource = 0x22; // AS_DATAFILE | AS_IMAGE_RESOURCE.
    private static readonly IntPtr ApplicationManifest = new IntPtr(1);
    private static readonly IntPtr ManifestResourceType = new IntPtr(24);
    private const uint ChildWindow = 5;
    private const uint NearestMonitor = 2;
    private delegate bool WindowVisitor(IntPtr window, IntPtr context);

    [StructLayout(LayoutKind.Sequential)]
    private struct Rect {
        public int Left, Top, Right, Bottom;
        public int Width { get { return Right - Left; } }
        public int Height { get { return Bottom - Top; } }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MonitorInfo {
        public int Size;
        public Rect Bounds, Work;
        public uint Flags;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr LoadLibraryEx(string path, IntPtr file, uint flags);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr FindResource(IntPtr module, IntPtr name, IntPtr type);
    [DllImport("kernel32.dll")] private static extern int SizeofResource(IntPtr module, IntPtr resource);
    [DllImport("kernel32.dll")] private static extern IntPtr LoadResource(IntPtr module, IntPtr resource);
    [DllImport("kernel32.dll")] private static extern IntPtr LockResource(IntPtr resource);
    [DllImport("kernel32.dll")] private static extern bool FreeLibrary(IntPtr module);
    [DllImport("user32.dll")] private static extern bool EnumWindows(WindowVisitor visit, IntPtr context);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(IntPtr window, StringBuilder name, int length);
    [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr window, uint command);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out Rect bounds);
    [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr window, out Rect bounds);
    [DllImport("user32.dll")] private static extern uint GetDpiForWindow(IntPtr window);
    [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr awareness);
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromWindow(IntPtr window, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr window, uint message, IntPtr wparam, IntPtr lparam);

    public static byte[] ReadApplicationManifest(string path) {
        var module = LoadLibraryEx(path, IntPtr.Zero, LoadAsResource);
        if (module == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error());
        try {
            var resource = FindResource(module, ApplicationManifest, ManifestResourceType);
            if (resource == IntPtr.Zero) throw new InvalidOperationException("Missing embedded application manifest.");
            var size = SizeofResource(module, resource);
            var data = LockResource(LoadResource(module, resource));
            if (size <= 0 || data == IntPtr.Zero) throw new InvalidOperationException("Could not read the embedded application manifest.");
            var bytes = new byte[size];
            Marshal.Copy(data, bytes, 0, size);
            return bytes;
        } finally {
            FreeLibrary(module);
        }
    }

    public static IntPtr FindRunnerWindow(uint pid) {
        var result = IntPtr.Zero;
        EnumWindows(delegate(IntPtr window, IntPtr context) {
            uint owner;
            GetWindowThreadProcessId(window, out owner);
            if (owner != pid) return true;
            var name = new StringBuilder(128);
            GetClassName(window, name, name.Capacity);
            if (name.ToString() != "FLUTTER_RUNNER_WIN32_WINDOW") return true;
            result = window;
            return false;
        }, IntPtr.Zero);
        return result;
    }

    public static bool HasFlutterChild(IntPtr window) {
        return GetWindow(window, ChildWindow) != IntPtr.Zero;
    }

    public static string Inspect(IntPtr window) {
        var previous = SetThreadDpiAwarenessContext(new IntPtr(-4)); // Per-monitor v2.
        if (previous == IntPtr.Zero) throw new InvalidOperationException("Could not enter the per-monitor DPI context.");
        try {
            uint dpi = GetDpiForWindow(window);
            Rect frame, content, child;
            var monitor = new MonitorInfo { Size = Marshal.SizeOf(typeof(MonitorInfo)) };
            if (dpi == 0 || !GetWindowRect(window, out frame) ||
                !GetClientRect(window, out content) || !GetClientRect(GetWindow(window, ChildWindow), out child) ||
                !GetMonitorInfo(MonitorFromWindow(window, NearestMonitor), ref monitor)) {
                throw new InvalidOperationException("Could not read the native window dimensions.");
            }
            if (frame.Width >= frame.Height || frame.Width * 96L > 500L * dpi) {
                throw new InvalidOperationException("The portable window did not open at portrait dimensions.");
            }
            var work = monitor.Work;
            if (frame.Left < work.Left || frame.Right > work.Right ||
                frame.Top < work.Top || frame.Bottom > work.Bottom) {
                throw new InvalidOperationException("The portable window exceeded the monitor work area.");
            }
            if (content.Width <= 0 || content.Height <= 0 ||
                content.Width != child.Width || content.Height != child.Height) {
                throw new InvalidOperationException("The Flutter child did not fill the window client area.");
            }
            return String.Format("DPI {0}, window {1}x{2}, client {3}x{4}, work area {5}x{6}",
                dpi, frame.Width, frame.Height, content.Width, content.Height, work.Width, work.Height);
        } finally {
            SetThreadDpiAwarenessContext(previous);
        }
    }

    public static bool Close(IntPtr window) {
        return PostMessage(window, 0x10, IntPtr.Zero, IntPtr.Zero); // WM_CLOSE.
    }
}
'@
}

$repository = Split-Path $PSScriptRoot -Parent
$results = (New-Item -ItemType Directory -Force -Path (Join-Path $repository 'test-results')).FullName
$work = (New-Item -ItemType Directory -Path (Join-Path $results ('portable-startup-' + [guid]::NewGuid().ToString('N')))).FullName
$process = $null
try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($archive.FullName, $work)
    $workingDirectory = (New-Item -ItemType Directory -Path (Join-Path $work 'empty-working-directory')).FullName
    $executable = Join-Path $work ($archive.BaseName + '/uni_vpn_client.exe')
    $manifest = [Xml.XmlDocument]::new()
    $manifest.XmlResolver = $null
    $manifestStream = [IO.MemoryStream]::new([UniVpnPortableStartup]::ReadApplicationManifest($executable), $false)
    try { $manifest.Load($manifestStream) } finally { $manifestStream.Dispose() }
    $namespaces = [Xml.XmlNamespaceManager]::new($manifest.NameTable)
    $namespaces.AddNamespace('uac', 'urn:schemas-microsoft-com:asm.v3')
    $levels = $manifest.SelectNodes('//uac:trustInfo/uac:security/uac:requestedPrivileges/uac:requestedExecutionLevel', $namespaces)
    if ($levels.Count -ne 1 -or $levels[0].GetAttribute('level') -cne 'requireAdministrator' -or
        $levels[0].GetAttribute('uiAccess') -cne 'false') {
        throw 'The portable executable must embed a requireAdministrator manifest with uiAccess disabled.'
    }
    Write-Output 'Verified the embedded requireAdministrator manifest.'

    # Bypass the shell to exercise the executable without prompting for UAC.
    $start = [Diagnostics.ProcessStartInfo]::new($executable)
    $start.WorkingDirectory = $workingDirectory
    $start.UseShellExecute = $false
    $start.WindowStyle = 'Hidden'
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $elevated = [Security.Principal.WindowsPrincipal]::new($identity).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
    try {
        $process = [Diagnostics.Process]::Start($start)
    } catch {
        $cause = $_.Exception.GetBaseException()
        if (-not $elevated -and $cause -is [ComponentModel.Win32Exception] -and $cause.NativeErrorCode -eq 740) {
            Write-Output 'Verified that the portable executable requires elevation. Run from an administrator shell to check the window.'
            return
        }
        throw
    }
    if (-not $elevated) { throw 'The portable executable started without requiring elevation.' }
    $window = [IntPtr]::Zero
    $deadline = [DateTime]::UtcNow.AddSeconds(20)
    while (-not $process.HasExited -and [DateTime]::UtcNow -lt $deadline) {
        $window = [UniVpnPortableStartup]::FindRunnerWindow([uint32]$process.Id)
        if ($window -ne [IntPtr]::Zero -and [UniVpnPortableStartup]::HasFlutterChild($window)) { break }
        Start-Sleep -Milliseconds 100
    }
    if ($process.HasExited -or $window -eq [IntPtr]::Zero -or -not [UniVpnPortableStartup]::HasFlutterChild($window)) {
        throw 'The extracted executable did not create its Flutter window.'
    }
    $observed = [UniVpnPortableStartup]::Inspect($window)
    if (-not [UniVpnPortableStartup]::Close($window) -or -not $process.WaitForExit(10000) -or $process.ExitCode -ne 0) {
        throw 'The extracted executable did not close normally.'
    }
    Write-Output "Portable Windows build $([Environment]::OSVersion.Version.Build): $observed. Exit code 0."
} finally {
    if ($null -ne $process) {
        if (-not $process.HasExited) {
            Stop-Process -InputObject $process -Force
            $process.WaitForExit(5000) | Out-Null
        }
        $process.Dispose()
    }
    $resolved = (Resolve-Path -LiteralPath $work).Path
    if ((Split-Path -Parent $resolved) -eq $results) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
