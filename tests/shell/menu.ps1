# The entries lumizipmenu.dll puts in a menu, for some selections: loads the DLL into this process, asks it as Explorer
# does and prints them. Its settings come from a key of this test's own, which stands in for HKEY_CURRENT_USER here only.
# -Start also chooses an entry: the program next to the DLL then packs two files.
param([string]$Dll = (Join-Path $PSScriptRoot '..\..\bin\lumizipmenu.dll'), [switch]$Start)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class MenuTest {
  [DllImport("shell32", CharSet = CharSet.Unicode, PreserveSig = false)] static extern void SHParseDisplayName(string n, IntPtr b, out IntPtr p, uint a, out uint o);
  [DllImport("shell32", PreserveSig = false)] static extern void SHBindToParent(IntPtr p, ref Guid r, [MarshalAs(UnmanagedType.Interface)] out IShellFolder f, out IntPtr c);
  [DllImport("user32")] static extern IntPtr CreatePopupMenu();
  [DllImport("user32")] static extern int GetMenuItemCount(IntPtr m);
  [DllImport("user32", CharSet = CharSet.Unicode)] static extern int GetMenuString(IntPtr m, uint i, StringBuilder s, int n, uint f);
  [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr LoadLibrary(string n);
  [DllImport("kernel32")] static extern IntPtr GetProcAddress(IntPtr m, string n);
  [DllImport("advapi32")] static extern int RegOverridePredefKey(IntPtr k, IntPtr n);
  delegate int GetClass(ref Guid c, ref Guid i, [MarshalAs(UnmanagedType.Interface)] out IClassFactory f);
  [ComImport, Guid("00000001-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IClassFactory { void CreateInstance(IntPtr o, ref Guid i, [MarshalAs(UnmanagedType.IUnknown)] out object r); }
  [ComImport, Guid("000214E6-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IShellFolder { void a(); void b(); void c(); void d(); void e(); void f(); void g();
    void GetUIObjectOf(IntPtr h, uint n, [MarshalAs(UnmanagedType.LPArray)] IntPtr[] a, ref Guid r, IntPtr z, out IntPtr o); }
  [ComImport, Guid("000214E8-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IShellExtInit { void Initialize(IntPtr f, IntPtr d, IntPtr k); }
  [ComImport, Guid("000214E4-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IContextMenu { [PreserveSig] int QueryContextMenu(IntPtr m, uint i, uint a, uint b, uint f); void InvokeCommand(ref Invoke i); }
  [StructLayout(LayoutKind.Sequential)] struct Invoke { public int Size, Mask; public IntPtr Window, Verb, Parameters, Folder; public int Show, HotKey; public IntPtr Icon; }
  public static void UseKey(IntPtr key) { RegOverridePredefKey(new IntPtr(unchecked((int)0x80000001)), key); }
  public static string[] Entries(string dll, string[] files, int invoke) {
    var folderId = new Guid("000214E6-0000-0000-C000-000000000046"); var ids = new List<IntPtr>(); IShellFolder folder = null;
    foreach (var file in files) { SHParseDisplayName(file, IntPtr.Zero, out var id, 0, out var _); SHBindToParent(id, ref folderId, out folder, out var child); ids.Add(child); }
    var dataId = new Guid("0000010E-0000-0000-C000-000000000046");
    folder.GetUIObjectOf(IntPtr.Zero, (uint)ids.Count, ids.ToArray(), ref dataId, IntPtr.Zero, out var data);
    var library = LoadLibrary(dll); if (library == IntPtr.Zero) throw new Exception("not loaded");
    var get = Marshal.GetDelegateForFunctionPointer<GetClass>(GetProcAddress(library, "DllGetClassObject"));
    var classId = new Guid("6F0C0B5E-4C1B-4C0E-9E55-7B1D5A3C2E41"); var factoryId = new Guid("00000001-0000-0000-C000-000000000046");
    if (get(ref classId, ref factoryId, out var factory) != 0) throw new Exception("no class");
    var unknown = new Guid("00000000-0000-0000-C000-000000000046"); factory.CreateInstance(IntPtr.Zero, ref unknown, out var made);
    ((IShellExtInit)made).Initialize(IntPtr.Zero, data, IntPtr.Zero);
    var menu = CreatePopupMenu(); var count = ((IContextMenu)made).QueryContextMenu(menu, 0, 100, 200, 0);
    var texts = new List<string>();
    for (int i = 0; i < GetMenuItemCount(menu); i++) { var text = new StringBuilder(500); GetMenuString(menu, (uint)i, text, 500, 0x400); texts.Add(text.ToString()); }
    if (count != texts.Count) throw new Exception("count " + count);
    if (invoke >= 0) { var x = new Invoke { Verb = (IntPtr)invoke, Show = 1 }; x.Size = Marshal.SizeOf(x); ((IContextMenu)made).InvokeCommand(ref x); }
    return texts.ToArray(); } }
'@
$work = Join-Path $PSScriptRoot 'out\메뉴 & 시험'
Remove-Item $work -Recurse -Force -ErrorAction Ignore
New-Item -ItemType Directory -Force "$work\folder" | Out-Null
'a.txt', 'b.txt', '사진.zip', '자료 & 표.7z' | ForEach-Object { Set-Content "$work\$_" 'x' }
$dllPath = (Resolve-Path $Dll).Path
$keyName = "Software\lumiZipMenuTest"
$key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($keyName)
try {
    $class = $key.CreateSubKey('Software\Classes\CLSID\{6F0C0B5E-4C1B-4C0E-9E55-7B1D5A3C2E41}')
    $class.SetValue('Program', (Join-Path (Split-Path $dllPath) 'LumiZip.exe'))
    $class.SetValue('Archives', '.zip;.7z;.egg;')
    [MenuTest]::UseKey($key.Handle.DangerousGetHandle())
    foreach ($names in @('사진.zip'), @('사진.zip', '자료 & 표.7z'), @('a.txt'), @('a.txt', 'b.txt'), @('folder'), @('a.txt', '사진.zip'), @('자료 & 표.7z')) {
        '== ' + ($names -join ' + ')
        [MenuTest]::Entries($dllPath, [string[]]($names | ForEach-Object { "$work\$_" }), -1) | ForEach-Object { "  $_" }
    }
    if ($Start) {
        [MenuTest]::Entries($dllPath, [string[]]("$work\a.txt", "$work\b.txt"), 1) | Out-Null
        $made = "$work\$(Split-Path $work -Leaf).7z"
        for ($i = 0; $i -lt 50 -and -not (Test-Path $made); $i++) { Start-Sleep -Milliseconds 100 }
        Start-Sleep -Milliseconds 500
        if (Test-Path $made) { "started: ok" } else { throw 'the program made no archive' }
    }
}
finally {
    [MenuTest]::UseKey([IntPtr]::Zero)
    [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($keyName)
    Remove-Item $work -Recurse -Force -ErrorAction Ignore
}
