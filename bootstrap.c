// Start the URL session listener only when NotProton loads this plugin.
#define _DARWIN_C_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <sys/wait.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern char **environ;

static void *reap_bridge(void *argument)
{
    pid_t child = *(pid_t *)argument;
    free(argument);
    while (waitpid(child, NULL, 0) < 0 && errno == EINTR) {}
    return NULL;
}

static void start_bridge(void) __attribute__((constructor));
static void start_bridge(void)
{
    const char *enabled = getenv("NP_URL_PLUGIN");
    const char *root = getenv("CX_ROOT");
    const char *prefix = getenv("WINEPREFIX");
    if (!enabled || strcmp(enabled, "1") || !root || root[0] != '/' ||
        !prefix || prefix[0] != '/') return;

    char executable[PATH_MAX];
    uint32_t size = sizeof(executable);
    if (_NSGetExecutablePath(executable, &size)) return;
    const char *name = strrchr(executable, '/');
    if (!name || strcmp(name, "/wine")) return;

    Dl_info info;
    if (!dladdr((const void *)start_bridge, &info)) return;
    const char *slash = strrchr(info.dli_fname, '/');
    if (!slash || info.dli_fname[0] != '/') return;
    int length = (int)(slash - info.dli_fname);

#ifdef __arm64__
    const char *loader_suffix = "/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine";
#else
    const char *loader_suffix = "/lib/wine/x86_64-unix/wine";
#endif
    char host[PATH_MAX], plugin_root[PATH_MAX + 16], loader[PATH_MAX], parent[32];
    if (snprintf(host, sizeof(host), "%.*s/url-handler", length, info.dli_fname) >= (int)sizeof(host) ||
        snprintf(plugin_root, sizeof(plugin_root), "NP_URL_ROOT=%.*s", length, info.dli_fname) >= (int)sizeof(plugin_root) ||
        snprintf(loader, sizeof(loader), "%s%s", root, loader_suffix) >= (int)sizeof(loader) ||
        access(host, X_OK) || access(loader, X_OK)) return;

    size_t count = 0;
    while (environ[count]) ++count;
    char **env = calloc(count + 2, sizeof(*env));
    if (!env) return;
    size_t kept = 0;
    for (size_t i = 0; i < count; ++i) {
        const char *entry = environ[i];
        if (!strncmp(entry, "NP_URL_ROOT=", 12) ||
            !strncmp(entry, "DYLD_", 5) ||
            !strncmp(entry, "STEAM_DYLD_", 11) ||
            !strncmp(entry, "NOTPROTON_PLUGIN_", 17) ||
            !strncmp(entry, "NOTPROTON_OVERLAY_", 18) ||
            !strncmp(entry, "NOTPROTON_GAME_LOADER=", 22) ||
            !strncmp(entry, "NP_URL_PLUGIN=", sizeof("NP_URL_PLUGIN=") - 1) ||
            !strncmp(entry, "NOTPROTON_FEATURE_DYLIBS=", 25) ||
            !strncmp(entry, "WINELOADER=", 11) ||
            !strncmp(entry, "WINEDLLPATH=", 12)) continue;
        env[kept++] = environ[i];
    }

    env[kept++] = plugin_root;
    snprintf(parent, sizeof(parent), "%ld", (long)getpid());
    char *argv[] = {host, parent, loader, (char *)prefix, NULL};
    pid_t *child = malloc(sizeof(*child));
    if (!child) { free(env); return; }
    int error = posix_spawn(child, host, NULL, NULL, argv, env);
    free(env);
    // Wine children also need to attach; only the listener environment is filtered.
    if (error) {
        free(child);
        fprintf(stderr, "NotProton URL Handler: could not start listener: %s\n", strerror(error));
    } else {
        pthread_t waiter;
        int result = pthread_create(&waiter, NULL, reap_bridge, child);
        if (!result) pthread_detach(waiter);
        else {
            free(child);
            fprintf(stderr, "NotProton URL Handler: could not create listener waiter: %s\n", strerror(result));
        }
    }
}
