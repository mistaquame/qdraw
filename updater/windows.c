#include <windows.h>
#include <wininet.h>
#include <wincrypt.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#define RELEASES L"https://github.com/mistaquame/qdraw/releases/"
#define LIMIT (48 * 1024 * 1024)

static DWORD fetch(HINTERNET session, const wchar_t *url, BYTE *data, DWORD limit) {
    HINTERNET request = InternetOpenUrlW(session, url, NULL, 0,
        INTERNET_FLAG_RELOAD | INTERNET_FLAG_NO_CACHE_WRITE | INTERNET_FLAG_NO_COOKIES |
        INTERNET_FLAG_NO_UI | INTERNET_FLAG_NO_AUTH, 0);
    if (!request) return 0;
    DWORD status, size = sizeof(status), used = 0, count;
    if (HttpQueryInfoW(request, HTTP_QUERY_STATUS_CODE | HTTP_QUERY_FLAG_NUMBER,
                       &status, &size, NULL) && status == 200) {
        while (used < limit) {
            if (!InternetReadFile(request, data + used, limit - used, &count)) {
                used = 0;
                break;
            }
            if (!count) break;
            used += count;
        }
    }
    InternetCloseHandle(request);
    return used == limit ? 0 : used;
}

static BOOL newer(const char *tag, const char *current) {
    unsigned a, b, c, x, y, z;
    char extra;
    const char *format = "v%9u.%9u.%9u%c";
    if (sscanf(tag, format, &a, &b, &c, &extra) != 3 ||
        sscanf(current, format, &x, &y, &z, &extra) != 3) return FALSE;
    return a != x ? a > x : b != y ? b > y : c > z;
}

static HANDLE download(HINTERNET session, const wchar_t *file) {
    char manifest[128] = {0}, tag[32], expected[65], extra;
    if (!fetch(session, RELEASES L"latest/download/windows.txt", (BYTE *)manifest, sizeof(manifest)) ||
        sscanf(manifest, "%31[v0-9.] %64[0-9a-f] %c", tag, expected, &extra) != 2 ||
        strlen(expected) != 64 || !newer(tag, QDRAW_TAG)) return FALSE;

    wchar_t url[256];
    swprintf(url, 256, RELEASES L"download/%hs/qDraw-Setup.exe", tag);
    BYTE *data = malloc(LIMIT);
    if (!data) return FALSE;
    DWORD size = fetch(session, url, data, LIMIT);
    BYTE hash[32];
    DWORD length = sizeof(hash);
    BOOL ok = size && CryptHashCertificate2(L"SHA256", 0, NULL, data, size, hash, &length);
    const char *hex = "0123456789abcdef";
    for (DWORD i = 0; ok && i < sizeof(hash); ++i)
        ok = expected[2*i] == hex[hash[i] >> 4] && expected[2*i+1] == hex[hash[i] & 15];
    HANDLE out = NULL;
    if (ok) {
        out = CreateFileW(file, GENERIC_WRITE, 0, NULL, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, NULL);
        DWORD written;
        ok = out != INVALID_HANDLE_VALUE && WriteFile(out, data, size, &written, NULL) && written == size;
        if (!ok && out != INVALID_HANDLE_VALUE) CloseHandle(out);
    }
    free(data);
    return ok ? out : NULL;
}

static HANDLE start(const wchar_t *exe, const wchar_t *args) {
    wchar_t cmd[32768];
    if (swprintf(cmd, 32768, L"\"%ls\" %ls", exe, args) < 0) return NULL;
    STARTUPINFOW info = { sizeof(info) };
    PROCESS_INFORMATION process;
    if (!CreateProcessW(exe, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &info, &process)) return NULL;
    CloseHandle(process.hThread);
    return process.hProcess;
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, PWSTR args, int show) {
    wchar_t path[MAX_PATH], setup[MAX_PATH];
    DWORD n = GetModuleFileNameW(NULL, path, MAX_PATH);
    if (!n || n >= MAX_PATH - 20) return 1;
    wchar_t *name = wcsrchr(path, L'\\') + 1;
    wcscpy(name, L"board.exe");
    HANDLE running = CreateEventW(NULL, TRUE, FALSE, L"Local\\qDraw.Running");
    HANDLE app = start(path, args);
    if (!app) {
        MessageBoxW(NULL, L"Could not start qDraw. Please reinstall it.", L"qDraw", MB_ICONERROR);
        return 1;
    }

    HANDLE owner = CreateMutexW(NULL, FALSE, L"Local\\qDraw.Update");
    HANDLE ready = NULL;
    if (owner && GetLastError() != ERROR_ALREADY_EXISTS) {
        wcscpy(name, L"..\\update.exe");
        GetFullPathNameW(path, MAX_PATH, setup, NULL);
        DeleteFileW(setup);
        if (!GetEnvironmentVariableW(L"QDRAW_NO_UPDATE", NULL, 0) && !strchr(QDRAW_TAG, '-')) {
            HINTERNET session = InternetOpenW(L"qDraw", INTERNET_OPEN_TYPE_PRECONFIG, NULL, NULL, 0);
            if (session) {
                DWORD timeout = 10000;
                InternetSetOptionW(session, INTERNET_OPTION_CONNECT_TIMEOUT, &timeout, sizeof(timeout));
                InternetSetOptionW(session, INTERNET_OPTION_RECEIVE_TIMEOUT, &timeout, sizeof(timeout));
                ready = download(session, setup);
                InternetCloseHandle(session);
            }
        }
    }
    WaitForSingleObject(app, INFINITE);
    CloseHandle(app);
    CloseHandle(running);
    if (ready) {
        // Each launcher holds this event until its own board has closed.
        while ((running = OpenEventW(SYNCHRONIZE, FALSE, L"Local\\qDraw.Running"))) {
            CloseHandle(running);
            Sleep(250);
        }
        CloseHandle(ready);
        start(setup, L"/S");
    }
    return 0;
}
