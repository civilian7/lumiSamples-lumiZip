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
  [DllImport("user32")] static extern IntPtr GetSubMenu(IntPtr m, int i);
  static void Read(IntPtr menu, string before, List<string> texts) {
    for (int i = 0; i < GetMenuItemCount(menu); i++) { var text = new StringBuilder(500); GetMenuString(menu, (uint)i, text, 500, 0x400);
      texts.Add(before + text); var under = GetSubMenu(menu, i); if (under != IntPtr.Zero) Read(under, before + text + " > ", texts); } }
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
    var texts = new List<string>(); Read(menu, "", texts);
    if (count != texts.Count) throw new Exception("count " + count);
    if (invoke >= 0) { var x = new Invoke { Verb = (IntPtr)invoke, Show = 1 }; x.Size = Marshal.SizeOf(x); ((IContextMenu)made).InvokeCommand(ref x); }
    return texts.ToArray(); } }
'@
$work = Join-Path $PSScriptRoot 'out\메뉴 & 시험'
Remove-Item $work -Recurse -Force -ErrorAction Ignore
New-Item -ItemType Directory -Force "$work\folder" | Out-Null
New-Item -ItemType Directory "$work\folder.zip" | Out-Null
'a.txt', 'b.txt', '사진.zip', '자료 & 표.7z', '나눔.z01', '나눔.z02', '나눔.zip' | ForEach-Object { Set-Content "$work\$_" 'x' }
$dllPath = (Resolve-Path $Dll).Path
$keyName = "Software\lumiZipMenuTest"
$key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($keyName)
try {
    $class = $key.CreateSubKey('Software\Classes\CLSID\{6F0C0B5E-4C1B-4C0E-9E55-7B1D5A3C2E41}')
    $class.SetValue('Program', (Join-Path (Split-Path $dllPath) 'LumiZip.exe'))
    $class.SetValue('Archives', '.zip;.7z;.egg;.z01;')
    [MenuTest]::UseKey($key.Handle.DangerousGetHandle())
    foreach ($language in 'ko', 'en') {
    $key.CreateSubKey('Software\lumiZip').SetValue('Language', $language)
    foreach ($names in @('사진.zip'), @('사진.zip', '자료 & 표.7z'), @('a.txt'), @('a.txt', 'b.txt'), @('folder'), @('a.txt', '사진.zip'), @('자료 & 표.7z')) {
        '== ' + ($names -join ' + ')
        [MenuTest]::Entries($dllPath, [string[]]($names | ForEach-Object { "$work\$_" }), -1) | ForEach-Object { "  $_" }
    }
    }
    # what the options leave out, and all under one
    function Compare-Entries([string]$Hidden, [string]$Cascade, [string[]]$Names, [string[]]$Expected) {
        $options = $key.CreateSubKey('Software\lumiZip')
        $options.SetValue('Language', 'ko'); $options.SetValue('MenuHidden', $Hidden); $options.SetValue('MenuCascade', $Cascade)
        $found = [MenuTest]::Entries($dllPath, [string[]]($Names | ForEach-Object { "$work\$_" }), -1)
        if (($found -join '|') -cne ($Expected -join '|')) { throw "hidden '$Hidden' cascade '$Cascade': $($found -join '|')" }
    }
    $all = ';bx -target:here;bx -target:auto;bx -target:name;x -target:dlg;open;c -fmt:zip;c -fmt:7z;bc -fmt:zip;cd;h;'
    Compare-Entries ';bx -target:here;open;h;' '' '사진.zip' '알아서 풀기(&Z)', '사진\ 에 풀기(&E)', 'lumiZip으로 압축 풀기(&B)...'
    Compare-Entries ';c -fmt:7z;' '' 'folder' 'folder.zip으로 압축하기(&Z)', 'lumiZip으로 압축하기(&L)...', '체크섬 정보...'
    Compare-Entries $all '' '사진.zip' @()
    Compare-Entries $all '1' '사진.zip' @()
    Compare-Entries $all '1' 'folder' 'lumiZip', 'lumiZip > lumiZip 폴더 보관'
    Compare-Entries "${all}s;" '1' 'folder' @()
    Compare-Entries ';c -fmt:7z;h;' '1' 'a.txt' 'lumiZip', 'lumiZip > a.zip으로 압축하기(&Z)', 'lumiZip > lumiZip으로 압축하기(&L)...'
    Compare-Entries '' '' 'a.txt' 'a.zip으로 압축하기(&Z)', 'a.7z로 압축하기(&7)', 'lumiZip으로 압축하기(&L)...', '체크섬 정보...'
    # archives among other files, and the parts of a split one
    $packing = "$(Split-Path $work -Leaf)".Replace('&', '&&')
    $packing = "$packing.zip으로 압축하기(&Z)", "$packing.7z로 압축하기(&7)", '각각 파일명/폴더명으로 압축하기(&U)', 'lumiZip으로 압축하기(&L)...', '체크섬 정보...'
    $some = '압축 파일만 여기에 풀기(&X)', '압축 파일만 각각 알아서 풀기(&1)', '압축 파일만 각각 파일명 폴더에 풀기(&E)', 'lumiZip으로 압축 파일만 풀기(&B)...'
    Compare-Entries '' '' ('a.txt', '사진.zip', 'folder') ($some + $packing)
    Compare-Entries '' '' ('나눔.z01', '나눔.z02', '나눔.zip') ($some + $packing)
    Compare-Entries '' '' ('a.txt', 'folder.zip') $packing
    'options: ok'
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
