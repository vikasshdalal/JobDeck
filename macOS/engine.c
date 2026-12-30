// A fixed entry point for both the app and scheduled cron invocations.
// Never import from the current directory, user site or an external Python.
#include <Python.h>
#include <mach-o/dyld.h>
#include <string.h>
#include <limits.h>

static void check(PyStatus status) {
    if (PyStatus_Exception(status)) Py_ExitStatusException(status);
}

int main(int argc, char **argv) {
    char exe[PATH_MAX], path[PATH_MAX], resolved[PATH_MAX];
    uint32_t size = sizeof(exe);
    if (_NSGetExecutablePath(exe, &size) || !realpath(exe, resolved)) return 2;
    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    config.site_import = 0;
    config.write_bytecode = 0;
    config.module_search_paths_set = 1;
    config.parse_argv = 0;
    check(PyConfig_SetBytesArgv(&config, argc, argv));
    check(PyConfig_SetBytesString(&config, &config.executable, resolved));
    // dirname() may use static storage. Split the resolved executable in place.
    *strrchr(resolved, '/') = 0;
    *strrchr(resolved, '/') = 0;
    const char *root = resolved;
    const char *modules[] = {"engine", "python311.zip"};
    for (int i = 0; i < 2; i++) {
        if (snprintf(path, sizeof(path), "%s/Resources/%s", root, modules[i]) >= sizeof(path)) return 2;
        wchar_t *item = Py_DecodeLocale(path, NULL);
        if (!item) return 2;
        check(PyWideStringList_Append(&config.module_search_paths, item));
        PyMem_RawFree(item);
    }
    check(PyConfig_SetString(&config, &config.run_module, L"desktop"));
    check(Py_InitializeFromConfig(&config));
    PyConfig_Clear(&config);
    return Py_RunMain();
}
