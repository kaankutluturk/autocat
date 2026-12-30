// Runs inside Bongo Cat. Waits until the game's Mono runtime has loaded the game assembly, then loads
// AutoCat's managed component, which lies beside this library. No game file is touched.
#include <dlfcn.h>
#include <libgen.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define COMPONENT "autocat.runtime.dll"

static char component[PATH_MAX], status_path[PATH_MAX];
static void *attached;

// One line the menu can show: the loader has no other way to report a failure.
static void report(const char *format, ...) {
    FILE *file = fopen(status_path, "w");
    if (!file) return;
    va_list list;
    va_start(list, format);
    vfprintf(file, format, list);
    va_end(list);
    fputc('\n', file);
    fclose(file);
}

static void *mono_library(void) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && strstr(name, "/libmonobdwgc-2.0.dylib")) return dlopen(name, RTLD_NOLOAD | RTLD_LAZY);
    }
    return NULL;
}

// 0 loaded, 1 the game is not ready yet, -1 failed for good.
static int load(void *mono) {
#define MONO(result, name, ...) result (*name)(__VA_ARGS__) = (result (*)(__VA_ARGS__))dlsym(mono, #name)
    MONO(void *, mono_get_root_domain, void);
    MONO(void *, mono_thread_attach, void *);
    MONO(void *, mono_image_loaded, const char *);
    MONO(void *, mono_domain_assembly_open, void *, const char *);
    MONO(void *, mono_assembly_get_image, void *);
    MONO(void *, mono_class_from_name, void *, const char *, const char *);
    MONO(void *, mono_class_get_method_from_name, void *, const char *, int);
    MONO(void *, mono_runtime_invoke, void *, void *, void **, void **);
    MONO(void *, mono_object_to_string, void *, void **);
    MONO(char *, mono_string_to_utf8, void *);
    MONO(void, mono_free, void *);
#undef MONO
    if (!mono_get_root_domain || !mono_thread_attach || !mono_image_loaded ||
        !mono_domain_assembly_open || !mono_assembly_get_image || !mono_class_from_name ||
        !mono_class_get_method_from_name || !mono_runtime_invoke || !mono_object_to_string ||
        !mono_string_to_utf8 || !mono_free) {
        report("failed: the game's Mono runtime has changed");
        return -1;
    }
    void *domain = mono_get_root_domain();
    if (!domain || !mono_image_loaded("Assembly-CSharp")) return 1;
    // Attached once; Mono detaches the thread itself when it ends.
    if (!attached) attached = mono_thread_attach(domain);
    int result = -1;
    void *assembly = mono_domain_assembly_open(domain, component);
    void *image = assembly ? mono_assembly_get_image(assembly) : NULL;
    void *class = image ? mono_class_from_name(image, "AutocatBridge", "Entry") : NULL;
    void *method = class ? mono_class_get_method_from_name(class, "Load", 0) : NULL;
    if (!method) report("failed: the AutoCat component could not be loaded");
    else {
        void *exception = NULL;
        mono_runtime_invoke(method, NULL, NULL, &exception);
        if (!exception) {
            report("loaded");
            result = 0;
        } else {
            void *nested = NULL, *text = mono_object_to_string(exception, &nested);
            char *message = text && !nested ? mono_string_to_utf8(text) : NULL;
            if (message && strstr(message, "not initialized")) result = 1;
            else {
                if (message) message[strcspn(message, "\r\n")] = 0;
                report("failed: %.300s", message ? message : "unknown error");
            }
            if (message) mono_free(message);
        }
    }
    return result;
}

static void *run(void *unused) {
    (void)unused;
    pthread_setname_np("autocat loader");
    report("waiting for the game to start");
    for (int i = 0; i < 360; i++) {
        void *mono = mono_library();
        if (mono) {
            int result = load(mono);
            dlclose(mono);
            if (result <= 0) return NULL;
        }
        usleep(500000);
    }
    report("failed: Bongo Cat did not finish starting");
    return NULL;
}

__attribute__((constructor)) static void start(void) {
    const char *program = getprogname();
    if (!program || strcmp(program, "BongoCat")) return;
    Dl_info info;
    char self[PATH_MAX], temporary[PATH_MAX];
    if (!dladdr((void *)start, &info) || !realpath(info.dli_fname, self)) return;
    // Programs the game starts must not inherit the library; a launcher's own list stays as it is.
    const char *inserted = getenv("DYLD_INSERT_LIBRARIES");
    if (inserted && !strcmp(inserted, info.dli_fname)) unsetenv("DYLD_INSERT_LIBRARIES");
    snprintf(component, sizeof component, "%s/" COMPONENT, dirname(self));
    if (!confstr(_CS_DARWIN_USER_TEMP_DIR, temporary, sizeof temporary)) strcpy(temporary, "/tmp/");
    snprintf(status_path, sizeof status_path, "%sautocat-loader-%d.txt", temporary, getpid());
    pthread_t thread;
    if (!pthread_create(&thread, NULL, run, NULL)) pthread_detach(thread);
}
