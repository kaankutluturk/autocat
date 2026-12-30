// The stand-in's program: starts the game's Mono with the stub assemblies.
// usage: BongoCat <libmono> <Managed> <stubs> <seconds>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define GET(r, n, ...) r (*n)(__VA_ARGS__) = (r (*)(__VA_ARGS__))dlsym(m, #n)
int main(int argc, char **argv) {
    if (argc != 5) return 2;
    void *m = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!m) return puts(dlerror()), 1;
    GET(void, mono_set_assemblies_path, const char *);
    GET(void *, mono_jit_init_version, const char *, const char *);
    GET(void *, mono_domain_assembly_open, void *, const char *);
    GET(void *, mono_assembly_get_image, void *);
    GET(void *, mono_class_from_name, void *, const char *, const char *);
    GET(void *, mono_class_get_method_from_name, void *, const char *, int);
    GET(void *, mono_runtime_invoke, void *, void *, void **, void **);
    GET(void *, mono_object_to_string, void *, void **);
    GET(char *, mono_string_to_utf8, void *);
    char path[4096];
    // Unity maps the class library's native half the same way.
    GET(void, mono_dllmap_insert, void *, const char *, const char *, const char *, const char *);
    snprintf(path, sizeof path, "%s", argv[1]);
    snprintf(strrchr(path, '/'), 32, "/libmono-native.dylib");
    mono_dllmap_insert(NULL, "System.Native", NULL, path, NULL);
    snprintf(path, sizeof path, "%s:%s", argv[3], argv[2]);
    mono_set_assemblies_path(path);
    void *domain = mono_jit_init_version("rig", "v4.0.30319");
    snprintf(path, sizeof path, "%s/Assembly-CSharp.dll", argv[3]);
    void *assembly = mono_domain_assembly_open(domain, path);
    if (!assembly) return puts("no stub assembly"), 1;
    void *class = mono_class_from_name(mono_assembly_get_image(assembly), "", "Rig"), *error = NULL;
    int seconds = atoi(argv[4]);
    void *arguments[] = {&seconds};
    mono_runtime_invoke(mono_class_get_method_from_name(class, "Run", 1), NULL, arguments, &error);
    if (error) puts(mono_string_to_utf8(mono_object_to_string(error, NULL)));
    fflush(stdout);
    _Exit(error != NULL);
}
