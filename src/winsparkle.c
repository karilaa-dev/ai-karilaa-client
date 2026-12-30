// One short-lived "update" worker per check. The tray stays responsive and
// can stop the worker if a new session starts while WinSparkle downloads.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include "sparkle-key.h"

static HANDLE finished;
static const wchar_t *destination;
static uint8_t result = 12;

static void no_update(void) { result = 11; SetEvent(finished); }
static void finish(void) { SetEvent(finished); }

// WinSparkle calls this after checking the Ed25519 signature. Never let it
// execute feed-supplied arguments. Stage the bytes for the worker's independent
// checksum and Authenticode checks before the tray runs the fixed installer.
static int stage(const wchar_t *path) {
    result = CopyFileW(path, destination, TRUE) ? 0 : 14;
    return 1; // handled, including on failure
}

static uint8_t download(const wchar_t *version, const wchar_t *path, int probe,
                        const char *feed, const char *public_key) {
    HMODULE dll = LoadLibraryExW(L"WinSparkle.dll", NULL,
        LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!dll) return 12;
    // Bind the pinned x64 API without searching PATH or the working directory.
    #define LOAD(ret, name, args) \
        ret (*name) args = (void *)GetProcAddress(dll, "win_sparkle_" #name); \
        if (!name) return 12
    LOAD(void, set_app_details, (const wchar_t *, const wchar_t *, const wchar_t *));
    LOAD(void, set_appcast_url, (const char *));
    LOAD(int, set_eddsa_public_key, (const char *));
    LOAD(void, set_automatic_check_for_updates, (int));
    LOAD(void, set_error_callback, (void (*)(void)));
    LOAD(void, set_update_dismissed_callback, (void (*)(void)));
    LOAD(void, set_did_not_find_update_callback, (void (*)(void)));
    LOAD(void, set_user_run_installer_callback, (int (*)(const wchar_t *)));
    LOAD(void, set_shutdown_request_callback, (void (*)(void)));
    LOAD(void, init, (void));
    LOAD(void, check_update_with_ui_and_install, (void));
    LOAD(void, cleanup, (void));
    #undef LOAD

    if (!set_eddsa_public_key(public_key)) return 12;
    if (probe) return 0;
    destination = path;
    finished = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (!finished) return 12;
    set_app_details(L"KaRiLaA", L"AI KaRiLaA", version);
    set_appcast_url(feed);
    set_automatic_check_for_updates(0);
    set_error_callback(finish);
    set_update_dismissed_callback(no_update);
    set_did_not_find_update_callback(no_update);
    set_user_run_installer_callback(stage);
    set_shutdown_request_callback(finish);
    init();
    check_update_with_ui_and_install();
    DWORD status = WaitForSingleObject(finished, 180000);
    cleanup();
    return status == WAIT_OBJECT_0 ? result : 12;
}

uint8_t ka_winsparkle(const wchar_t *version, const wchar_t *path, int probe) {
    return download(version, path, probe,
        "https://github.com/karilaa-dev/ai-karilaa-client/releases/latest/download/appcast-windows.xml",
        KA_SPARKLE_PUBLIC_KEY);
}
