// autocat-attach <pid> <library>: loads AutoCat's loader into a Bongo Cat that is already running, however
// it was started. Needs administrator rights, which the menu requests through macOS's own password dialog.
#include <dlfcn.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <unistd.h>

#if defined(__arm64__)
#include <ptrauth.h>
#endif
int pthread_create_from_mach_thread(pthread_t *, const pthread_attr_t *, void *(*)(void *), void *);

#define PAGE 0x4000
#define STACK 0x40000

// Offsets in the data page.
enum { CREATE = 0, OPEN = 8, HANDLE = 16, STATE = 24, THREAD = 32, PATH = 64 };

// x19 or rbx = data page, set by the thread state. The first part runs on a bare Mach thread, which only may
// start a real thread; the second part is that thread and calls dlopen(path, RTLD_NOW).
#if defined(__arm64__)
static const uint32_t code[] = {
    0x91008260, // add  x0, x19, #THREAD
    0xd2800001, // mov  x1, #0
    0x10000122, // adr  x2, second (+36)
    0xaa1303e3, // mov  x3, x19
    0xf9400268, // ldr  x8, [x19, #CREATE]
    0xd63f0100, // blr  x8
    0xd2800029, // mov  x9, #1
    0xf9000e69, // str  x9, [x19, #STATE]
    0x14000000, // b    .
    0x00000000, // (unused)
    0x00000000, // (unused)
    // second:
    0xa9be7bfd, // stp  x29, x30, [sp, #-32]!
    0xf9000bf3, // str  x19, [sp, #16]
    0x910003fd, // mov  x29, sp
    0xaa0003f3, // mov  x19, x0
    0x91010260, // add  x0, x19, #PATH
    0xd2800041, // mov  x1, #RTLD_NOW
    0xf9400668, // ldr  x8, [x19, #OPEN]
    0xd63f0100, // blr  x8
    0xf9000a60, // str  x0, [x19, #HANDLE]
    0xd2800049, // mov  x9, #2
    0xf9000e69, // str  x9, [x19, #STATE]
    0xd2800000, // mov  x0, #0
    0xf9400bf3, // ldr  x19, [sp, #16]
    0xa8c27bfd, // ldp  x29, x30, [sp], #32
    0xd65f03c0, // ret
};
#else
static const unsigned char code[] = {
    0x48, 0x8d, 0x7b, 0x20,                         // lea  rdi, [rbx + THREAD]
    0x31, 0xf6,                                     // xor  esi, esi
    0x48, 0x8d, 0x15, 0x07, 0x00, 0x00, 0x00,       // lea  rdx, [rip + second]
    0x48, 0x89, 0xd9,                               // mov  rcx, rbx
    0xff, 0x13,                                     // call [rbx + CREATE]
    0xeb, 0xfe,                                     // jmp  .
    // second:
    0x53,                                           // push rbx
    0x48, 0x89, 0xfb,                               // mov  rbx, rdi
    0x48, 0x8d, 0x7b, 0x40,                         // lea  rdi, [rbx + PATH]
    0xbe, 0x02, 0x00, 0x00, 0x00,                   // mov  esi, RTLD_NOW
    0xff, 0x53, 0x08,                               // call [rbx + OPEN]
    0x48, 0x89, 0x43, 0x10,                         // mov  [rbx + HANDLE], rax
    0x48, 0xc7, 0x43, 0x18, 0x02, 0x00, 0x00, 0x00, // mov  qword [rbx + STATE], 2
    0x31, 0xc0,                                     // xor  eax, eax
    0x5b,                                           // pop  rbx
    0xc3,                                           // ret
};
#endif

static int fail(const char *what, kern_return_t result) {
    fprintf(stderr, "%s: %s\n", what, mach_error_string(result));
    return 1;
}

static uint64_t read64(task_t task, mach_vm_address_t address) {
    uint64_t value = 0;
    mach_vm_size_t size = 0;
    mach_vm_read_overwrite(task, address, sizeof value, (mach_vm_address_t)&value, &size);
    return value;
}

// Starts the code above on a new Mach thread in the game.
static kern_return_t start(task_t task, uint64_t text, uint64_t data, uint64_t top, thread_act_t *thread) {
#if defined(__arm64__)
    arm_thread_state64_t state;
    memset(&state, 0, sizeof state);
    state.__x[19] = data;
    arm_thread_state64_set_pc_fptr(state, (void *)text);
    arm_thread_state64_set_sp(state, (void *)top);
    return thread_create_running(task, ARM_THREAD_STATE64, (thread_state_t)&state,
        ARM_THREAD_STATE64_COUNT, thread);
#else
    x86_thread_state64_t state;
    memset(&state, 0, sizeof state);
    state.__rbx = data;
    state.__rip = text;
    state.__rsp = top;
    return thread_create_running(task, x86_THREAD_STATE64, (thread_state_t)&state,
        x86_THREAD_STATE64_COUNT, thread);
#endif
}

// Whether the process is an Intel one that runs under Rosetta.
static int translated(int pid) {
    int name[] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, pid};
    struct kinfo_proc info;
    size_t size = sizeof info;
    memset(&info, 0, sizeof info);
    return !sysctl(name, 4, &info, &size, NULL, 0) && (info.kp_proc.p_flag & P_TRANSLATED);
}

int main(int argc, char **argv) {
    char path[PROC_PIDPATHINFO_MAXSIZE] = "", library[PATH_MAX];
    const char *suffix = "/BongoCat.app/Contents/MacOS/BongoCat";
    int pid = argc == 3 ? atoi(argv[1]) : 0;
    if (pid <= 0 || !realpath(argv[2], library) || strlen(library) > PAGE - PATH - 1) {
        fputs("usage: autocat-attach <pid> <library>\n", stderr);
        return 2;
    }
    if (proc_pidpath(pid, path, sizeof path) <= 0 || strlen(path) < strlen(suffix) ||
        strcmp(path + strlen(path) - strlen(suffix), suffix)) {
        fputs("that process is not Bongo Cat\n", stderr);
        return 1;
    }
    if (translated(pid) != translated(getpid())) {
        fputs("turn off Open using Rosetta for Bongo Cat and restart it\n", stderr);
        return 1;
    }
    task_t task;
    kern_return_t result = task_for_pid(mach_task_self(), pid, &task);
    if (result) return fail("macOS did not allow access to Bongo Cat", result);
    mach_vm_address_t text = 0, data = 0, stack = 0;
    if ((result = mach_vm_allocate(task, &text, PAGE, VM_FLAGS_ANYWHERE)) ||
        (result = mach_vm_allocate(task, &data, PAGE, VM_FLAGS_ANYWHERE)) ||
        (result = mach_vm_allocate(task, &stack, STACK, VM_FLAGS_ANYWHERE)))
        return fail("allocate", result);
    // System libraries sit at the same address in every process until the next restart.
    unsigned char block[PAGE] = {0};
#if defined(__arm64__)
    uint64_t create = (uint64_t)ptrauth_strip((void *)pthread_create_from_mach_thread,
        ptrauth_key_function_pointer);
    uint64_t open = (uint64_t)ptrauth_strip((void *)dlopen, ptrauth_key_function_pointer);
#else
    uint64_t create = (uint64_t)pthread_create_from_mach_thread, open = (uint64_t)dlopen;
#endif
    memcpy(block + CREATE, &create, 8);
    memcpy(block + OPEN, &open, 8);
    strcpy((char *)block + PATH, library);
    if ((result = mach_vm_write(task, data, (vm_offset_t)block, PAGE)) ||
        (result = mach_vm_write(task, text, (vm_offset_t)code, sizeof code)) ||
        (result = mach_vm_protect(task, text, PAGE, 0, VM_PROT_READ | VM_PROT_EXECUTE)))
        return fail("write", result);
    thread_act_t thread;
    result = start(task, text, data, stack + STACK - 256, &thread);
    if (result) return fail("start", result);
    uint64_t progress = 0;
    for (int i = 0; i < 100 && progress < 2; i++) {
        usleep(100000);
        progress = read64(task, data + STATE);
    }
    uint64_t handle = read64(task, data + HANDLE);
    // The spinning Mach thread is ours; the real thread it started has ended by itself.
    thread_terminate(thread);
    if (progress == 2) {
        mach_vm_deallocate(task, text, PAGE);
        mach_vm_deallocate(task, data, PAGE);
        mach_vm_deallocate(task, stack, STACK);
    }
    if (progress != 2 || !handle) {
        fputs(progress == 2 ? "macOS refused to load the AutoCat library\n" :
            "the game did not respond; restart it\n", stderr);
        return 1;
    }
    puts("attached");
    return 0;
}
