# Windows app identity for a PowerShell-hosted WPF app. Without it the taskbar groups the window under
# powershell.exe and shows PowerShell's icon. Set-AppId (call before the first window) gives the process its own
# AppUserModelID, so the taskbar uses the window's icon; Set-ShortcutAppId stamps the same ID on a .lnk so a pinned
# shortcut and the running window are one taskbar button.
if (-not ('AppIdentity' -as [type])) {
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class AppIdentity {
  [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern int SetCurrentProcessExplicitAppUserModelID(string id);
  [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr bc, int flags, ref Guid iid, out IPropertyStore store);
  [StructLayout(LayoutKind.Sequential, Pack = 4)] struct PropertyKey { public Guid fmtid; public uint pid; }
  [StructLayout(LayoutKind.Explicit, Size = 24)] struct PropVariant { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; }
  [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IPropertyStore {
    int GetCount(out uint c); int GetAt(uint i, out PropertyKey k); int GetValue(ref PropertyKey k, out PropVariant v);
    int SetValue(ref PropertyKey k, ref PropVariant v); int Commit(); }
  [DllImport("shell32.dll")] static extern int SHGetPropertyStoreForWindow(IntPtr h, ref Guid iid, out IPropertyStore s);
  public static void SetProcess(string id) { SetCurrentProcessExplicitAppUserModelID(id); }
  public static void SetWindow(IntPtr hwnd, string id) {
    Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"); IPropertyStore s;
    Marshal.ThrowExceptionForHR(SHGetPropertyStoreForWindow(hwnd, ref iid, out s));
    try { var k = new PropertyKey { fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), pid = 5 };
      var v = new PropVariant { vt = 31, p = Marshal.StringToCoTaskMemUni(id) };
      try { Marshal.ThrowExceptionForHR(s.SetValue(ref k, ref v)); } finally { Marshal.FreeCoTaskMem(v.p); } }
    finally { Marshal.ReleaseComObject(s); }
  }
  public static void SetShortcut(string lnk, string id) {
    Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"); IPropertyStore s;
    int hr = SHGetPropertyStoreFromParsingName(lnk, IntPtr.Zero, 2, ref iid, out s); Marshal.ThrowExceptionForHR(hr);
    try {
      var k = new PropertyKey { fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), pid = 5 };
      var v = new PropVariant { vt = 31, p = Marshal.StringToCoTaskMemUni(id) };
      try { Marshal.ThrowExceptionForHR(s.SetValue(ref k, ref v)); Marshal.ThrowExceptionForHR(s.Commit()); }
      finally { Marshal.FreeCoTaskMem(v.p); }
    } finally { Marshal.ReleaseComObject(s); }
  }
}
'@
}
function Set-AppId([string]$Id) { try { [AppIdentity]::SetProcess($Id) } catch { } }
function Set-WindowAppId($Window, [string]$Id) {   # call before Show/ShowDialog
  try { $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle(); [AppIdentity]::SetWindow($h, $Id) } catch { } }
function Set-ShortcutAppId([string]$Path, [string]$Id) { [AppIdentity]::SetShortcut($Path, $Id) }
