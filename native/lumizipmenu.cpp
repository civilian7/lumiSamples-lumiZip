// lumizipmenu.dll: lumiZip's entries in Explorer's menu. The registry alone cannot make them: they hold the name of the
// file that will be made, and depend on what is selected.
// It runs inside Explorer, so it only looks at names and starts the program: no runtime library beside it, no archive
// is opened. What it needs is in its CLSID key, which the program writes (LumiZip.Shell.pas): Program, and Archives (the
// extensions, ".zip;.7z;...").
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

static LONG Objects;

static std::wstring Setting(const wchar_t* name)
{
    DWORD size = 0;
    if (RegGetValueW(HKEY_CURRENT_USER, ClassKey, name, RRF_RT_REG_SZ, nullptr, nullptr, &size) != ERROR_SUCCESS)
        return {};
    std::wstring text(size / sizeof(wchar_t), L'\0');
    if (RegGetValueW(HKEY_CURRENT_USER, ClassKey, name, RRF_RT_REG_SZ, nullptr, &text[0], &size) != ERROR_SUCCESS)
        return {};
    text.resize(wcslen(text.c_str()));
    return text;
}

static bool IsArchive(const std::wstring& path, const std::wstring& extensions)
{
    const wchar_t* extension = PathFindExtensionW(path.c_str());
    if (!*extension)
        return false;
    std::wstring wanted = std::wstring(L";") + extension + L";";
    return StrStrIW((L";" + extensions + L";").c_str(), wanted.c_str()) != nullptr;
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

class Menu : public IShellExtInit, public IContextMenu
{
    struct Entry
    {
        std::wstring caption;
        std::wstring parameters;
    };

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

    void Fill()
    {
        entries.clear();
        std::wstring extensions = Setting(L"Archives");
        size_t archives = 0;
        for (const std::wstring& path : paths)
            if (!PathIsDirectoryW(path.c_str()) && IsArchive(path, extensions))
                archives++;
        bool several = paths.size() > 1;
        bool extract = archives == paths.size();

        if (extract)
        {
            entries.push_back({L"여기에 풀기(&X)", L"bx -target:here"});
            entries.push_back({several ? L"각각 알아서 풀기(&1)" : L"알아서 풀기(&Z)", L"bx -target:auto"});
            entries.push_back({several ? std::wstring(L"각각 파일명 폴더에 풀기(&E)")
                : Shown(WithoutExtension(paths[0])) + L"\\ 에 풀기(&E)", L"bx -target:name"});
            entries.push_back({L"lumiZip으로 압축 풀기(&B)...", L"x -target:dlg"});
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
            entries.push_back({name + L".zip으로 압축하기(&Z)", L"c -fmt:zip"});
            entries.push_back({name + L".7z로 압축하기(&7)", L"c -fmt:7z"});
            if (several)
                entries.push_back({L"각각 파일명/폴더명으로 압축하기(&U)", L"bc -fmt:zip"});
            entries.push_back({L"lumiZip으로 압축하기(&L)...", L"cd"});
        }
        if (extract && !several)
            entries.push_back({L"lumiZip으로 열기", L""});
        entries.push_back({L"체크섬 정보...", L"h"});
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
        Fill();
        if (first + entries.size() > last)
            return MAKE_HRESULT(SEVERITY_SUCCESS, 0, 0);
        if (!bitmap)
            bitmap = IconBitmap(Setting(L"Program"));
        for (size_t i = 0; i < entries.size(); i++)
        {
            MENUITEMINFOW item = {sizeof(item)};
            item.fMask = MIIM_ID | MIIM_STRING | MIIM_FTYPE | MIIM_STATE | (bitmap ? MIIM_BITMAP : 0);
            item.fType = MFT_STRING;
            item.fState = MFS_ENABLED;
            item.wID = first + (UINT)i;
            item.dwTypeData = &entries[i].caption[0];
            item.hbmpItem = bitmap;
            InsertMenuItemW(menu, index + (UINT)i, TRUE, &item);
        }
        return MAKE_HRESULT(SEVERITY_SUCCESS, 0, (USHORT)entries.size());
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
        std::wstring program = Setting(L"Program");
        std::wstring line = L"\"" + program + L"\" ";
        std::wstring list;
        const Entry& entry = entries[LOWORD(info->lpVerb)];
        if (entry.parameters.empty())
            line += L"\"" + paths[0] + L"\"";
        else
        {
            if (!WriteList(paths, list))
                return E_FAIL;
            line += entry.parameters + L" \"-list:" + list + L"\"";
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
    catch (...)
    {
        return E_FAIL;
    }

    IFACEMETHODIMP GetCommandString(UINT_PTR, UINT, UINT*, CHAR*, UINT) override { return E_NOTIMPL; }
};

class Factory : public IClassFactory
{
    LONG references = 1;

public:
    Factory() { InterlockedIncrement(&Objects); }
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
        Menu* menu = new (std::nothrow) Menu;
        if (!menu)
            return E_OUTOFMEMORY;
        HRESULT result = menu->QueryInterface(id, object);
        menu->Release();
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
    if (!IsEqualCLSID(id, ClassId))
        return CLASS_E_CLASSNOTAVAILABLE;
    Factory* factory = new (std::nothrow) Factory;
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
        DisableThreadLibraryCalls(instance);
    return TRUE;
}
