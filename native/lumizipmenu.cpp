// lumizipmenu.dll: lumiZip's entries in Explorer's menu. The registry alone cannot make them: they hold the name of the
// file that will be made, and depend on what is selected.
// It runs inside Explorer, so it only looks at names and starts the program: no runtime library beside it, no archive
// is opened. What it needs is in its CLSID key, which the program writes (LumiZip.Shell.pas): Program, and Archives (the
// extensions, ".zip;.7z;...").
// In the package for the Microsoft Store (store\build.ps1) the registry is out of reach: the package's manifest names the
// two Command classes instead, Windows runs them in a process of the package, the program is beside this library, and
// lumizipmenu.txt there has the extensions.
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <strsafe.h>
#include <new>
#include <string>
#include <vector>

// {6F0C0B5E-4C1B-4C0E-9E55-7B1D5A3C2E41}
static const CLSID ClassId = {0x6f0c0b5e, 0x4c1b, 0x4c0e, {0x9e, 0x55, 0x7b, 0x1d, 0x5a, 0x3c, 0x2e, 0x41}};
static const wchar_t ClassKey[] = L"Software\\Classes\\CLSID\\{6F0C0B5E-4C1B-4C0E-9E55-7B1D5A3C2E41}";

// the same two are in store\AppxManifest.xml
// {B3D6A1F2-58C7-4E0B-9A64-2F7C91E5D803}: on files and folders
static const CLSID CommandId = {0xb3d6a1f2, 0x58c7, 0x4e0b, {0x9a, 0x64, 0x2f, 0x7c, 0x91, 0xe5, 0xd8, 0x03}};
// {B3D6A1F3-58C7-4E0B-9A64-2F7C91E5D803}: on the empty space in a folder
static const CLSID BackgroundId = {0xb3d6a1f3, 0x58c7, 0x4e0b, {0x9a, 0x64, 0x2f, 0x7c, 0x91, 0xe5, 0xd8, 0x03}};

static LONG Objects;
static HINSTANCE Library;

static std::wstring TextAt(const wchar_t* key, const wchar_t* name)
{
    DWORD size = 0;
    if (RegGetValueW(HKEY_CURRENT_USER, key, name, RRF_RT_REG_SZ, nullptr, nullptr, &size) != ERROR_SUCCESS)
        return {};
    std::wstring text(size / sizeof(wchar_t), L'\0');
    if (RegGetValueW(HKEY_CURRENT_USER, key, name, RRF_RT_REG_SZ, nullptr, &text[0], &size) != ERROR_SUCCESS)
        return {};
    text.resize(wcslen(text.c_str()));
    return text;
}

static std::wstring Setting(const wchar_t* name)
{
    return TextAt(ClassKey, name);
}

// what the user chose in the program's options (LumiZip.Shell.pas, SetMenuOptions): read for each menu, so that a change
// is there at once
static std::wstring Option(const wchar_t* name)
{
    return TextAt(L"Software\\lumiZip", name);
}

// hidden: the parameters of the entries that are left out, ";h;c -fmt:7z;open;"
static bool IsHidden(const std::wstring& hidden, const std::wstring& parameters)
{
    return hidden.find(L";" + (parameters.empty() ? L"open" : parameters) + L";") != std::wstring::npos;
}

static bool IsArchive(const std::wstring& path, const std::wstring& extensions)
{
    const wchar_t* extension = PathFindExtensionW(path.c_str());
    if (!*extension)
        return false;
    std::wstring wanted = std::wstring(L";") + extension + L";";
    return StrStrIW((L";" + extensions + L";").c_str(), wanted.c_str()) != nullptr;
}

// the options of the program, else the language of Windows
static bool IsKorean()
{
    std::wstring language = Option(L"Language");
    if (!language.empty())
        return language == L"ko";
    return PRIMARYLANGID(GetUserDefaultUILanguage()) == LANG_KOREAN;
}

// Windows' menus take & for the access key
static std::wstring Shown(const std::wstring& name)
{
    std::wstring text;
    for (wchar_t letter : name)
    {
        text += letter;
        if (letter == L'&')
            text += letter;
    }
    return text;
}

static std::wstring WithoutExtension(const std::wstring& path)
{
    std::wstring name = PathFindFileNameW(path.c_str());
    return name.substr(0, PathFindExtensionW(name.c_str()) - name.c_str());
}

static HBITMAP IconBitmap(const std::wstring& program)
{
    int size = GetSystemMetrics(SM_CXSMICON);
    HICON icon = nullptr;
    if (PrivateExtractIconsW(program.c_str(), 0, size, size, &icon, nullptr, 1, 0) != 1 || !icon)
        return nullptr;
    BITMAPINFO info = {};
    info.bmiHeader = {sizeof(BITMAPINFOHEADER), size, -size, 1, 32, BI_RGB};
    void* bits;
    HBITMAP bitmap = CreateDIBSection(nullptr, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (bitmap)
    {
        HDC dc = CreateCompatibleDC(nullptr);
        HGDIOBJ before = SelectObject(dc, bitmap);
        DrawIconEx(dc, 0, 0, icon, size, size, 0, nullptr, DI_NORMAL);
        SelectObject(dc, before);
        DeleteDC(dc);
    }
    DestroyIcon(icon);
    return bitmap;
}

// the names go in a file, which the program deletes: a command line has no room for thousands of them
static bool WriteList(const std::vector<std::wstring>& paths, std::wstring& file)
{
    wchar_t folder[MAX_PATH + 1], name[MAX_PATH + 1];
    if (!GetTempPathW(MAX_PATH, folder) || !GetTempFileNameW(folder, L"lmz", 0, name))
        return false;
    std::wstring text;
    for (const std::wstring& path : paths)
        text += path + L"\n";
    int size = WideCharToMultiByte(CP_UTF8, 0, text.c_str(), (int)text.size(), nullptr, 0, nullptr, nullptr);
    std::string bytes(size, '\0');
    WideCharToMultiByte(CP_UTF8, 0, text.c_str(), (int)text.size(), &bytes[0], size, nullptr, nullptr);
    HANDLE handle = CreateFileW(name, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_TEMPORARY, nullptr);
    if (handle == INVALID_HANDLE_VALUE)
        return false;
    DWORD written = 0;
    bool done = WriteFile(handle, bytes.data(), (DWORD)bytes.size(), &written, nullptr) && written == bytes.size();
    CloseHandle(handle);
    file = name;
    if (!done)
        DeleteFileW(name);
    return done;
}

// how many of the chosen ones are looked at on the disk
static const size_t AskedMost = 50;

struct Entry
{
    std::wstring caption;
    std::wstring parameters;
};

static std::vector<Entry> EntriesFor(const std::vector<std::wstring>& paths, const std::wstring& extensions)
{
    std::vector<Entry> entries;
    bool korean = IsKorean();
    bool several = paths.size() > 1;
    // Explorer waits for this: the names first, and the disk (it may be a network) is asked about a few only
    size_t archives = 0, asked = 0;
    for (const std::wstring& path : paths)
        if (IsArchive(path, extensions) && (asked++ >= AskedMost || !PathIsDirectoryW(path.c_str())))
            archives++;
    bool extract = archives > 0;
    // the other files are left alone then (Start)
    bool mixed = extract && archives < paths.size();

    if (mixed)
    {
        entries.push_back({korean ? L"압축 파일만 여기에 풀기(&X)" : L"E&xtract Archives Here", L"bx -target:here"});
        entries.push_back({korean ? L"압축 파일만 각각 알아서 풀기(&1)" : L"Smart Extract &Each Archive", L"bx -target:auto"});
        entries.push_back({korean ? L"압축 파일만 각각 파일명 폴더에 풀기(&E)" : L"Extract Each Archive to Its Own &Folder",
            L"bx -target:name"});
        entries.push_back({korean ? L"lumiZip으로 압축 파일만 풀기(&B)..." : L"Extract Archives with lumiZi&p...",
            L"x -target:dlg"});
    }
    else if (extract)
    {
        entries.push_back({korean ? L"여기에 풀기(&X)" : L"E&xtract Here", L"bx -target:here"});
        entries.push_back({korean ? (several ? L"각각 알아서 풀기(&1)" : L"알아서 풀기(&Z)")
            : several ? L"Smart Extract &Each" : L"&Smart Extract", L"bx -target:auto"});
        entries.push_back({several ? std::wstring(korean ? L"각각 파일명 폴더에 풀기(&E)" : L"Extract Each to Its Own &Folder")
            : korean ? Shown(WithoutExtension(paths[0])) + L"\\ 에 풀기(&E)"
            : L"Extract &to " + Shown(WithoutExtension(paths[0])) + L"\\", L"bx -target:name"});
        entries.push_back({korean ? L"lumiZip으로 압축 풀기(&B)..." : L"Extract with lumiZi&p...", L"x -target:dlg"});
    }
    if (!extract || several)
    {
        std::wstring name;
        if (several)
        {
            std::wstring folder = paths[0].substr(0, paths[0].find_last_of(L'\\'));
            name = PathFindFileNameW(folder.c_str());
            // at the top of a drive
            if (name.empty() || name.find(L':') != std::wstring::npos)
                name = PathFindFileNameW(paths[0].c_str());
        }
        else
            name = PathIsDirectoryW(paths[0].c_str()) ? PathFindFileNameW(paths[0].c_str())
                : WithoutExtension(paths[0]);
        name = Shown(name);
        entries.push_back({korean ? name + L".zip으로 압축하기(&Z)" : L"Compress to " + name + L".&zip", L"c -fmt:zip"});
        entries.push_back({korean ? name + L".7z로 압축하기(&7)" : L"Compress to " + name + L".&7z", L"c -fmt:7z"});
        if (several)
            entries.push_back({korean ? L"각각 파일명/폴더명으로 압축하기(&U)" : L"Compress Each to Its &Own Archive", L"bc -fmt:zip"});
        entries.push_back({korean ? L"lumiZip으로 압축하기(&L)..." : L"Compress with &lumiZip...", L"cd"});
    }
    if (extract && !several)
        entries.push_back({korean ? L"lumiZip으로 열기" : L"Open with lumiZip", L""});
    entries.push_back({korean ? L"체크섬 정보..." : L"Checksums...", L"h"});

    std::wstring hidden = Option(L"MenuHidden");
    for (size_t i = entries.size(); i-- > 0;)
        if (IsHidden(hidden, entries[i].parameters))
            entries.erase(entries.begin() + i);
    return entries;
}

static HRESULT Start(const std::wstring& program, const std::wstring& parameters, std::vector<std::wstring> paths,
    const std::wstring& extensions)
{
    // only archives are extracted, whatever else was chosen; the program leaves out folders with such a name
    if (paths.size() > 1 && (parameters.rfind(L"bx ", 0) == 0 || parameters.rfind(L"x ", 0) == 0))
    {
        std::vector<std::wstring> archives;
        for (const std::wstring& path : paths)
            if (IsArchive(path, extensions))
                archives.push_back(path);
        paths.swap(archives);
        if (paths.empty())
            return E_FAIL;
    }
    std::wstring line = L"\"" + program + L"\" ";
    std::wstring list;
    if (parameters.empty())
        line += L"\"" + paths[0] + L"\"";
    else
    {
        if (!WriteList(paths, list))
            return E_FAIL;
        line += parameters + L" \"-list:" + list + L"\"";
    }
    std::wstring folder = paths[0].substr(0, paths[0].find_last_of(L'\\') + 1);
    STARTUPINFOW startup = {sizeof(startup)};
    PROCESS_INFORMATION process;
    if (!CreateProcessW(program.c_str(), &line[0], nullptr, nullptr, FALSE, 0, nullptr, folder.c_str(), &startup,
        &process))
    {
        HRESULT result = HRESULT_FROM_WIN32(GetLastError());
        if (!list.empty())
            DeleteFileW(list.c_str());
        return result;
    }
    AllowSetForegroundWindow(process.dwProcessId);
    CloseHandle(process.hThread);
    CloseHandle(process.hProcess);
    return S_OK;
}

static bool AreFolders(const std::vector<std::wstring>& paths)
{
    for (size_t i = 0; i < paths.size() && i < AskedMost; i++)
        if (!PathIsDirectoryW(paths[i].c_str()))
            return false;
    return !paths.empty();
}

static const wchar_t* StoreCaption()
{
    return IsKorean() ? L"lumiZip 폴더 보관" : L"Back Up Folder with lumiZip";
}

class Menu : public IShellExtInit, public IContextMenu
{
    LONG references = 1;
    std::vector<std::wstring> paths;
    std::vector<Entry> entries;
    HBITMAP bitmap = nullptr;

    ~Menu()
    {
        if (bitmap)
            DeleteObject(bitmap);
        InterlockedDecrement(&Objects);
    }

public:
    Menu() { InterlockedIncrement(&Objects); }

    IFACEMETHODIMP QueryInterface(REFIID id, void** object) override
    {
        static const QITAB table[] = {QITABENT(Menu, IShellExtInit), QITABENT(Menu, IContextMenu), {}};
        return QISearch(this, table, id, object);
    }
    IFACEMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&references); }
    IFACEMETHODIMP_(ULONG) Release() override
    {
        ULONG left = InterlockedDecrement(&references);
        if (!left)
            delete this;
        return left;
    }

    IFACEMETHODIMP Initialize(PCIDLIST_ABSOLUTE, IDataObject* data, HKEY) override
    try
    {
        paths.clear();
        if (!data)
            return E_INVALIDARG;
        FORMATETC format = {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
        STGMEDIUM medium;
        HRESULT result = data->GetData(&format, &medium);
        if (FAILED(result))
            return result;
        HDROP drop = (HDROP)medium.hGlobal;
        UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
        for (UINT i = 0; i < count; i++)
        {
            std::wstring path(DragQueryFileW(drop, i, nullptr, 0) + 1, L'\0');
            DragQueryFileW(drop, i, &path[0], (UINT)path.size());
            path.resize(path.size() - 1);
            paths.push_back(path);
        }
        ReleaseStgMedium(&medium);
        return paths.empty() ? E_INVALIDARG : S_OK;
    }
    catch (...)
    {
        return E_FAIL;
    }

    IFACEMETHODIMP QueryContextMenu(HMENU menu, UINT index, UINT first, UINT last, UINT flags) override
    try
    {
        if ((flags & CMF_DEFAULTONLY) || paths.empty())
            return MAKE_HRESULT(SEVERITY_SUCCESS, 0, 0);
        entries = EntriesFor(paths, Setting(L"Archives"));
        bool cascade = Option(L"MenuCascade") == L"1";
        // else it is an entry of the registry
        if (cascade && AreFolders(paths) && !IsHidden(Option(L"MenuHidden"), L"s"))
            entries.push_back({StoreCaption(), L"s"});
        // and the one the others are under
        if (entries.empty() || first + entries.size() > last)
            return MAKE_HRESULT(SEVERITY_SUCCESS, 0, 0);
        if (!bitmap)
            bitmap = IconBitmap(Setting(L"Program"));
        HMENU under = cascade ? CreatePopupMenu() : nullptr;
        for (size_t i = 0; i < entries.size(); i++)
        {
            MENUITEMINFOW item = {sizeof(item)};
            item.fMask = MIIM_ID | MIIM_STRING | MIIM_FTYPE | MIIM_STATE | (bitmap && !under ? MIIM_BITMAP : 0);
            item.fType = MFT_STRING;
            item.fState = MFS_ENABLED;
            item.wID = first + (UINT)i;
            item.dwTypeData = &entries[i].caption[0];
            item.hbmpItem = bitmap;
            InsertMenuItemW(under ? under : menu, under ? (UINT)i : index + (UINT)i, TRUE, &item);
        }
        if (under)
        {
            wchar_t caption[] = L"lumiZip";
            MENUITEMINFOW item = {sizeof(item)};
            item.fMask = MIIM_ID | MIIM_STRING | MIIM_SUBMENU | (bitmap ? MIIM_BITMAP : 0);
            item.wID = first + (UINT)entries.size();
            item.hSubMenu = under;
            item.dwTypeData = caption;
            item.hbmpItem = bitmap;
            if (!InsertMenuItemW(menu, index, TRUE, &item))
            {
                DestroyMenu(under);
                return MAKE_HRESULT(SEVERITY_SUCCESS, 0, 0);
            }
        }
        return MAKE_HRESULT(SEVERITY_SUCCESS, 0, (USHORT)(entries.size() + (under ? 1 : 0)));
    }
    catch (...)
    {
        return E_FAIL;
    }

    IFACEMETHODIMP InvokeCommand(CMINVOKECOMMANDINFO* info) override
    try
    {
        // by position only: a verb's name is somebody else's
        if (HIWORD(info->lpVerb) || LOWORD(info->lpVerb) >= entries.size())
            return E_FAIL;
        const Entry& entry = entries[LOWORD(info->lpVerb)];
        return Start(Setting(L"Program"), entry.parameters, paths, Setting(L"Archives"));
    }
    catch (...)
    {
        return E_FAIL;
    }

    IFACEMETHODIMP GetCommandString(UINT_PTR, UINT, UINT*, CHAR*, UINT) override { return E_NOTIMPL; }
};

// The package's menu. Nothing thrown may leave the methods; names are looked at in the first Looked items only, as each
// one is asked for from another process.
static const DWORD Looked = 100;

static std::wstring BesideLibrary(const wchar_t* name)
{
    wchar_t path[MAX_PATH];
    DWORD length = GetModuleFileNameW(Library, path, MAX_PATH);
    if (!length || length == MAX_PATH)
        return name;
    std::wstring text(path);
    return text.substr(0, text.find_last_of(L'\\') + 1) + name;
}

static const std::wstring& PackagedArchives()
{
    static const std::wstring archives = [] {
        char bytes[1024];
        DWORD size = 0;
        HANDLE file = CreateFileW(BesideLibrary(L"lumizipmenu.txt").c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
            OPEN_EXISTING, 0, nullptr);
        if (file != INVALID_HANDLE_VALUE)
        {
            if (!ReadFile(file, bytes, sizeof(bytes), &size, nullptr))
                size = 0;
            CloseHandle(file);
        }
        return std::wstring(bytes, bytes + size);
    }();
    return archives;
}

// the program's options turn it off (LumiZip.Shell.pas); the package has a registry of its own for this
static bool IsTurnedOff()
{
    return Option(L"ExplorerMenu") == L"0";
}

// without " (&X)": the menu of Windows 11 has no access keys
static std::wstring Plain(std::wstring text)
{
    size_t at = text.rfind(L"(&");
    if (at != std::wstring::npos && at + 3 < text.size() && text[at + 3] == L')')
        text.erase(at, 4);
    // in English it is within the words; && is one of a name
    for (size_t i = 0; i < text.size(); i++)
        if (text[i] == L'&')
        {
            if (i + 1 < text.size() && text[i + 1] == L'&')
                i++;
            else
                text.erase(i--, 1);
        }
    return text;
}

static std::vector<std::wstring> PathsOf(IShellItemArray* items, DWORD most)
{
    std::vector<std::wstring> paths;
    DWORD count = 0;
    if (!items || FAILED(items->GetCount(&count)))
        return paths;
    for (DWORD i = 0; i < count && i < most; i++)
    {
        IShellItem* item;
        if (FAILED(items->GetItemAt(i, &item)))
            continue;
        wchar_t* path;
        if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path)))
        {
            paths.push_back(path);
            CoTaskMemFree(path);
        }
        item->Release();
    }
    return paths;
}

// what the entries under "lumiZip" can be: which of them are there, and their names, depends on the selection, and
// Explorer asks each of them
static const wchar_t* const Verbs[] = {L"bx -target:here", L"bx -target:auto", L"bx -target:name", L"x -target:dlg",
    L"c -fmt:zip", L"c -fmt:7z", L"bc -fmt:zip", L"cd", L"s", L"", L"h"};

class Command : public IExplorerCommand, public IObjectWithSite
{
    LONG references = 1;
    // null: "lumiZip" itself, with the others under it
    const wchar_t* verb;
    bool background;
    IUnknown* site = nullptr;

    ~Command()
    {
        if (site)
            site->Release();
        InterlockedDecrement(&Objects);
    }

    // on the empty space there may be no selection: the folder is the window's then
    std::vector<std::wstring> Chosen(IShellItemArray* items, DWORD most)
    {
        std::vector<std::wstring> paths = PathsOf(items, most);
        IFolderView* view;
        if (!paths.empty() || !background || !site
            || FAILED(IUnknown_QueryService(site, SID_SFolderView, IID_PPV_ARGS(&view))))
            return paths;
        IPersistFolder2* folder;
        if (SUCCEEDED(view->GetFolder(IID_PPV_ARGS(&folder))))
        {
            PIDLIST_ABSOLUTE list;
            wchar_t path[MAX_PATH];
            if (SUCCEEDED(folder->GetCurFolder(&list)))
            {
                if (SHGetPathFromIDListW(list, path))
                    paths.push_back(path);
                CoTaskMemFree(list);
            }
            folder->Release();
        }
        view->Release();
        return paths;
    }

    std::wstring Caption(IShellItemArray* items)
    {
        if (background)
            return StoreCaption();
        if (!verb)
            return L"lumiZip";
        std::vector<std::wstring> paths = Chosen(items, Looked);
        if (paths.empty())
            return {};
        if (!wcscmp(verb, L"s"))
            return AreFolders(paths) && !IsHidden(Option(L"MenuHidden"), verb) ? StoreCaption() : L"";
        for (const Entry& entry : EntriesFor(paths, PackagedArchives()))
            if (entry.parameters == verb)
                return Plain(entry.caption);
        return {};
    }

public:
    Command(const wchar_t* itsVerb, bool onBackground) : verb(itsVerb), background(onBackground)
    {
        InterlockedIncrement(&Objects);
    }

    IFACEMETHODIMP QueryInterface(REFIID id, void** object) override
    {
        static const QITAB table[] = {QITABENT(Command, IExplorerCommand), QITABENT(Command, IObjectWithSite), {}};
        return QISearch(this, table, id, object);
    }
    IFACEMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&references); }
    IFACEMETHODIMP_(ULONG) Release() override
    {
        ULONG left = InterlockedDecrement(&references);
        if (!left)
            delete this;
        return left;
    }

    IFACEMETHODIMP SetSite(IUnknown* given) override
    {
        if (given)
            given->AddRef();
        if (site)
            site->Release();
        site = given;
        return S_OK;
    }
    IFACEMETHODIMP GetSite(REFIID id, void** object) override
    {
        *object = nullptr;
        return site ? site->QueryInterface(id, object) : E_FAIL;
    }

    IFACEMETHODIMP GetTitle(IShellItemArray* items, wchar_t** text) override
    try
    {
        *text = nullptr;
        std::wstring caption = Caption(items);
        return caption.empty() ? E_FAIL : SHStrDupW(caption.c_str(), text);
    }
    catch (...)
    {
        return E_FAIL;
    }

    IFACEMETHODIMP GetIcon(IShellItemArray*, wchar_t** text) override
    try
    {
        *text = nullptr;
        return verb && !background ? E_NOTIMPL : SHStrDupW((BesideLibrary(L"LumiZip.exe") + L",0").c_str(), text);
    }
    catch (...)
    {
        return E_FAIL;
    }

    IFACEMETHODIMP GetToolTip(IShellItemArray*, wchar_t** text) override
    {
        *text = nullptr;
        return E_NOTIMPL;
    }

    IFACEMETHODIMP GetCanonicalName(GUID* name) override
    {
        *name = GUID_NULL;
        return E_NOTIMPL;
    }

    // "lumiZip" with nothing under it, or the one on the empty space when it was left out
    bool IsLeftOut(IShellItemArray* items)
    {
        std::wstring hidden = Option(L"MenuHidden");
        if (hidden.empty() || (verb && !background))
            return false;
        if (background)
            return IsHidden(hidden, L"s");
        std::vector<std::wstring> paths = Chosen(items, Looked);
        return !paths.empty() && EntriesFor(paths, PackagedArchives()).empty()
            && (IsHidden(hidden, L"s") || !AreFolders(paths));
    }

    IFACEMETHODIMP GetState(IShellItemArray* items, BOOL, EXPCMDSTATE* state) override
    try
    {
        *state = IsTurnedOff() || Caption(items).empty() || IsLeftOut(items) ? ECS_HIDDEN : ECS_ENABLED;
        return S_OK;
    }
    catch (...)
    {
        *state = ECS_HIDDEN;
        return S_OK;
    }

    IFACEMETHODIMP GetFlags(EXPCMDFLAGS* flags) override
    {
        *flags = verb ? ECF_DEFAULT : ECF_HASSUBCOMMANDS;
        return S_OK;
    }

    IFACEMETHODIMP EnumSubCommands(IEnumExplorerCommand** commands) override;

    IFACEMETHODIMP Invoke(IShellItemArray* items, IBindCtx*) override
    try
    {
        if (!verb)
            return E_NOTIMPL;
        std::vector<std::wstring> paths = Chosen(items, MAXDWORD);
        return paths.empty() ? E_FAIL : Start(BesideLibrary(L"LumiZip.exe"), verb, paths,
            PackagedArchives());
    }
    catch (...)
    {
        return E_FAIL;
    }
};

class SubCommands : public IEnumExplorerCommand
{
    LONG references = 1;
    size_t next;

    ~SubCommands() { InterlockedDecrement(&Objects); }

public:
    explicit SubCommands(size_t first) : next(first) { InterlockedIncrement(&Objects); }

    IFACEMETHODIMP QueryInterface(REFIID id, void** object) override
    {
        static const QITAB table[] = {QITABENT(SubCommands, IEnumExplorerCommand), {}};
        return QISearch(this, table, id, object);
    }
    IFACEMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&references); }
    IFACEMETHODIMP_(ULONG) Release() override
    {
        ULONG left = InterlockedDecrement(&references);
        if (!left)
            delete this;
        return left;
    }

    IFACEMETHODIMP Next(ULONG count, IExplorerCommand** commands, ULONG* fetched) override
    {
        ULONG done = 0;
        for (; done < count && next < ARRAYSIZE(Verbs); done++, next++)
        {
            commands[done] = new (std::nothrow) Command(Verbs[next], false);
            if (!commands[done])
                break;
        }
        if (fetched)
            *fetched = done;
        return done == count ? S_OK : S_FALSE;
    }
    IFACEMETHODIMP Skip(ULONG count) override
    {
        size_t left = ARRAYSIZE(Verbs) - next;
        next += count < left ? count : left;
        return count <= left ? S_OK : S_FALSE;
    }
    IFACEMETHODIMP Reset() override
    {
        next = 0;
        return S_OK;
    }
    IFACEMETHODIMP Clone(IEnumExplorerCommand** commands) override
    {
        *commands = new (std::nothrow) SubCommands(next);
        return *commands ? S_OK : E_OUTOFMEMORY;
    }
};

IFACEMETHODIMP Command::EnumSubCommands(IEnumExplorerCommand** commands)
{
    *commands = verb ? nullptr : new (std::nothrow) SubCommands(0);
    return *commands ? S_OK : verb ? E_NOTIMPL : E_OUTOFMEMORY;
}

class Factory : public IClassFactory
{
    LONG references = 1;
    CLSID made;

public:
    explicit Factory(REFCLSID id) : made(id) { InterlockedIncrement(&Objects); }
    virtual ~Factory() { InterlockedDecrement(&Objects); }
    IFACEMETHODIMP QueryInterface(REFIID id, void** object) override
    {
        static const QITAB table[] = {QITABENT(Factory, IClassFactory), {}};
        return QISearch(this, table, id, object);
    }
    IFACEMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&references); }
    IFACEMETHODIMP_(ULONG) Release() override
    {
        ULONG left = InterlockedDecrement(&references);
        if (!left)
            delete this;
        return left;
    }
    IFACEMETHODIMP CreateInstance(IUnknown* outer, REFIID id, void** object) override
    {
        *object = nullptr;
        if (outer)
            return CLASS_E_NOAGGREGATION;
        if (IsEqualCLSID(made, ClassId))
            return Give(new (std::nothrow) Menu, id, object);
        bool background = IsEqualCLSID(made, BackgroundId);
        return Give(new (std::nothrow) Command(background ? L"s" : nullptr, background), id, object);
    }
    template <class T> static HRESULT Give(T* instance, REFIID id, void** object)
    {
        if (!instance)
            return E_OUTOFMEMORY;
        HRESULT result = instance->QueryInterface(id, object);
        instance->Release();
        return result;
    }
    IFACEMETHODIMP LockServer(BOOL lock) override
    {
        lock ? InterlockedIncrement(&Objects) : InterlockedDecrement(&Objects);
        return S_OK;
    }
};

STDAPI DllGetClassObject(REFCLSID id, REFIID interfaceId, void** object)
{
    *object = nullptr;
    if (!IsEqualCLSID(id, ClassId) && !IsEqualCLSID(id, CommandId) && !IsEqualCLSID(id, BackgroundId))
        return CLASS_E_CLASSNOTAVAILABLE;
    Factory* factory = new (std::nothrow) Factory(id);
    if (!factory)
        return E_OUTOFMEMORY;
    HRESULT result = factory->QueryInterface(interfaceId, object);
    factory->Release();
    return result;
}

STDAPI DllCanUnloadNow()
{
    return Objects ? S_FALSE : S_OK;
}

BOOL APIENTRY DllMain(HINSTANCE instance, DWORD reason, void*)
{
    if (reason == DLL_PROCESS_ATTACH)
    {
        Library = instance;
        DisableThreadLibraryCalls(instance);
    }
    return TRUE;
}
