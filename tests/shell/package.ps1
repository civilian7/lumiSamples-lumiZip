# The menu of the registered package (store\build.ps1 -Register): asks its classes as Explorer does, from another process,
# prints the entries for some selections, and packs and unpacks with them.
#Requires -Version 7
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class PackageTest {
  [DllImport("ole32", PreserveSig = false)] static extern void CoCreateInstance(ref Guid c, IntPtr o, uint x, ref Guid i, [MarshalAs(UnmanagedType.Interface)] out IExplorerCommand r);
  [DllImport("shell32", CharSet = CharSet.Unicode, PreserveSig = false)] static extern void SHParseDisplayName(string n, IntPtr b, out IntPtr p, uint a, out uint o);
  [DllImport("shell32", PreserveSig = false)] static extern void SHCreateShellItemArrayFromIDLists(uint n, IntPtr[] p, [MarshalAs(UnmanagedType.IUnknown)] out object a);
  [ComImport, Guid("a08ce4d0-fa25-44ab-b57c-c7b1c323e0b9"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IExplorerCommand {
    [PreserveSig] int GetTitle([MarshalAs(UnmanagedType.IUnknown)] object a, [MarshalAs(UnmanagedType.LPWStr)] out string s);
    [PreserveSig] int GetIcon([MarshalAs(UnmanagedType.IUnknown)] object a, [MarshalAs(UnmanagedType.LPWStr)] out string s);
    [PreserveSig] int GetToolTip([MarshalAs(UnmanagedType.IUnknown)] object a, [MarshalAs(UnmanagedType.LPWStr)] out string s);
    [PreserveSig] int GetCanonicalName(out Guid g);
    [PreserveSig] int GetState([MarshalAs(UnmanagedType.IUnknown)] object a, bool slow, out uint s);
    [PreserveSig] int Invoke([MarshalAs(UnmanagedType.IUnknown)] object a, IntPtr b);
    [PreserveSig] int GetFlags(out uint f);
    [PreserveSig] int EnumSubCommands(out IEnumExplorerCommand e); }
  [ComImport, Guid("a88826f8-186f-4987-aade-ea0cef8fbfe8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IEnumExplorerCommand { [PreserveSig] int Next(uint n, [MarshalAs(UnmanagedType.Interface)] out IExplorerCommand c, out uint got); }
  static string Show(IExplorerCommand c, object items) {
    c.GetState(items, true, out var state); if (state == 2) return null;
    var r = c.GetTitle(items, out var title); return r == 0 ? title : "title: " + r.ToString("x"); }
  // choose: the title of the entry to start, or null
  public static string[] Entries(string id, string[] files, string choose) {
    var classId = new Guid(id); var commandId = typeof(IExplorerCommand).GUID;
    CoCreateInstance(ref classId, IntPtr.Zero, 4, ref commandId, out var root);
    var ids = new IntPtr[files.Length];
    for (int i = 0; i < files.Length; i++) SHParseDisplayName(files[i], IntPtr.Zero, out ids[i], 0, out _);
    SHCreateShellItemArrayFromIDLists((uint)ids.Length, ids, out var items);
    var texts = new List<string>(); var top = Show(root, items); if (top == null) return new[] { "(hidden)" };
    root.GetIcon(items, out var icon); texts.Add(top + "  [" + System.IO.Path.GetFileName(icon) + "]");
    root.GetFlags(out var flags);
    if ((flags & 1) == 0) { if (choose == top) Marshal.ThrowExceptionForHR(root.Invoke(items, IntPtr.Zero)); return texts.ToArray(); }
    Marshal.ThrowExceptionForHR(root.EnumSubCommands(out var list));
    while (list.Next(1, out var command, out var got) == 0 && got == 1) {
      var title = Show(command, items); if (title == null) continue; texts.Add("  " + title);
      if (title == choose) Marshal.ThrowExceptionForHR(command.Invoke(items, IntPtr.Zero)); }
    return texts.ToArray(); } }
'@
$menu = 'b3d6a1f2-58c7-4e0b-9a64-2f7c91e5d803'
$background = 'b3d6a1f3-58c7-4e0b-9a64-2f7c91e5d803'
function Wait-For([string]$Path) {
    for ($i = 0; $i -lt 100 -and -not (Test-Path -LiteralPath $Path); $i++) { Start-Sleep -Milliseconds 100 }
    if (-not (Test-Path -LiteralPath $Path)) { throw "not made: $Path" }
    Start-Sleep -Milliseconds 500
    "made: $(Split-Path $Path -Leaf)"
}
$work = Join-Path $PSScriptRoot 'out\패키지 & 시험'
Remove-Item $work -Recurse -Force -ErrorAction Ignore
New-Item -ItemType Directory -Force "$work\folder" | Out-Null
'a.txt', 'b.txt', 'folder\c.txt' | ForEach-Object { Set-Content "$work\$_" 'text' }
try {
    [PackageTest]::Entries($menu, [string[]]("$work\a.txt", "$work\b.txt"), "$(Split-Path $work -Leaf)".Replace('&', '&&') + '.zip으로 압축하기') | Out-Null
    $archive = "$work\$(Split-Path $work -Leaf).zip"
    Wait-For $archive
    Rename-Item -LiteralPath $archive '사진.zip'
    [PackageTest]::Entries($menu, [string[]]("$work\사진.zip"), "사진\ 에 풀기") | Out-Null
    Wait-For "$work\사진\b.txt"
    foreach ($names in @('사진.zip'), @('a.txt'), @('a.txt', 'b.txt'), @('folder'), @('folder', '사진'), @('a.txt', '사진.zip')) {
        '== ' + ($names -join ' + ')
        [PackageTest]::Entries($menu, [string[]]($names | ForEach-Object { "$work\$_" }), $null)
    }
    '== on the empty space'
    [PackageTest]::Entries($background, [string[]]($work), $null)
}
finally { Remove-Item $work -Recurse -Force -ErrorAction Ignore }
