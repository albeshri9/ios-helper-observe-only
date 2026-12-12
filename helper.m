#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <os/log.h>
#import <mach-o/dyld.h>
#import <netdb.h>
#import <sys/socket.h>
#import <errno.h>
#import <string.h>
#import <stdint.h>
#import "fishhook.h"

// ============================================================================
// Academic Research Companion Library: Helper.dylib
// Target: ExtensionOVA (__DATA_CONST,__got rebinding + runtime state telemetry)
// ============================================================================

// Known ExtensionOVA relative offsets (Mach-O UUID: 86eb51a09116389b87be80f0aa2ba9ed)
static const uintptr_t OVA_OFF_GATE_F0             = 0x00be28f0;
static const uintptr_t OVA_OFF_GATE_F8             = 0x00be28f8;
static const uintptr_t OVA_OFF_SLOT_CSTR           = 0x0113df68; // const char *
static const uintptr_t OVA_OFF_APPLY_SELECTED_GRPS = 0x00279564; // void (*)(NSArray *classes)

// Set to 1 to isolate activation domains (e.g. 0devs.org) and prevent Watchdog (0x8BADF00D)
#define HELPER_ISOLATE_NETWORK 1

static os_log_t g_log = NULL;
static uintptr_t g_ova_base = 0;
static intptr_t  g_ova_slide = 0;

// Original function pointers populated by fishhook
static int (*orig_getaddrinfo)(const char *hostname, const char *servname,
                               const struct addrinfo *hints, struct addrinfo **res) = NULL;
static int (*orig_connect)(int socket, const struct sockaddr *address, socklen_t address_len) = NULL;
static int (*orig_csops)(pid_t pid, unsigned int ops, void *useraddr, size_t usersize) = NULL;

// ----------------------------------------------------------------------------
// 1. Rebound Symbol Implementations (via __DATA_CONST,__got)
// ----------------------------------------------------------------------------

static int hooked_getaddrinfo(const char *hostname, const char *servname,
                              const struct addrinfo *hints, struct addrinfo **res) {
    if (hostname != NULL) {
        if (strstr(hostname, "0devs.org") != NULL) {
            os_log(g_log, "[HELPER][NET] Blocked getaddrinfo for %{public}s (fast-fail)", hostname);
            NSLog(@"[HELPER][NET] Blocked getaddrinfo for %s (fast-fail)", hostname);
#if HELPER_ISOLATE_NETWORK
            return EAI_NONAME; // Fast non-blocking return to avoid Watchdog 0x8BADF00D
#endif
        }
    }
    if (orig_getaddrinfo) {
        return orig_getaddrinfo(hostname, servname, hints, res);
    }
    return EAI_FAIL;
}

static int hooked_connect(int socket, const struct sockaddr *address, socklen_t address_len) {
    if (orig_connect) {
        return orig_connect(socket, address, address_len);
    }
    errno = ECONNREFUSED;
    return -1;
}

static int hooked_csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize) {
    int ret = orig_csops ? orig_csops(pid, ops, useraddr, usersize) : 0;
    os_log(g_log, "[HELPER][CSOPS] pid=%d ops=0x%x ret=%d", pid, ops, ret);
    return ret;
}

// ----------------------------------------------------------------------------
// 2. Locate ExtensionOVA Image & Inspect Key Offsets
// ----------------------------------------------------------------------------

static void locate_extension_ova(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && strstr(name, "ExtensionOVA") != NULL) {
            const struct mach_header *hdr = _dyld_get_image_header(i);
            g_ova_base  = (uintptr_t)hdr;
            g_ova_slide = _dyld_get_image_vmaddr_slide(i);

            os_log(g_log, "[HELPER][OVA] Found ExtensionOVA: base=0x%lx slide=0x%lx",
                   (unsigned long)g_ova_base, (unsigned long)g_ova_slide);
            NSLog(@"[HELPER][OVA] Found ExtensionOVA: base=0x%lx slide=0x%lx",
                  (unsigned long)g_ova_base, (unsigned long)g_ova_slide);

            // Rebind specifically inside ExtensionOVA's __DATA_CONST,__got
            struct rebinding ova_rebindings[] = {
                { "getaddrinfo", (void *)hooked_getaddrinfo, (void **)&orig_getaddrinfo },
                { "connect",     (void *)hooked_connect,     (void **)&orig_connect     },
                { "csops",       (void *)hooked_csops,       (void **)&orig_csops       }
            };
            int rc = rebind_symbols_image((void *)hdr, g_ova_slide, ova_rebindings,
                                          sizeof(ova_rebindings) / sizeof(ova_rebindings[0]));
            NSLog(@"[HELPER][GOT] rebind_symbols_image(ExtensionOVA) rc=%d", rc);
            break;
        }
    }
}

static void log_ova_state_snapshot(const char *tag) {
    if (g_ova_base == 0) return;

    uint64_t gate_f0  = *(volatile uint64_t *)(g_ova_base + OVA_OFF_GATE_F0);
    uint64_t gate_f8  = *(volatile uint64_t *)(g_ova_base + OVA_OFF_GATE_F8);
    const char *slot  = *(const char * volatile *)(g_ova_base + OVA_OFF_SLOT_CSTR);

    NSLog(@"[HELPER][STATE:%s] gate_f0=0x%llx | gate_f8=0x%llx | off_slot=%p (%s)",
          tag,
          (unsigned long long)gate_f0,
          (unsigned long long)gate_f8,
          (const void *)slot,
          (slot != NULL) ? "non-null" : "NULL");
}

// ----------------------------------------------------------------------------
// 3. Early Constructor (Proven to run ~151ms before ExtensionOVA +load)
// ----------------------------------------------------------------------------

__attribute__((constructor))
static void helper_init(void) {
    g_log = os_log_create("com.research.helper", "init");
    os_log(g_log, "[HELPER] Helper.dylib constructor started.");
    NSLog(@"[HELPER] Helper.dylib constructor started.");

    // Global fishhook registration (covers already-loaded & future images)
    struct rebinding global_rebindings[] = {
        { "getaddrinfo", (void *)hooked_getaddrinfo, (void **)&orig_getaddrinfo },
        { "connect",     (void *)hooked_connect,     (void **)&orig_connect     },
        { "csops",       (void *)hooked_csops,       (void **)&orig_csops       }
    };
    int rc = rebind_symbols(global_rebindings,
                            sizeof(global_rebindings) / sizeof(global_rebindings[0]));
    NSLog(@"[HELPER][GOT] global rebind_symbols rc=%d", rc);

    locate_extension_ova();
    log_ova_state_snapshot("T0_CONSTRUCTOR");

    // Delayed telemetry check after activation window (+3.5s)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        if (g_ova_base == 0) {
            locate_extension_ova();
        }
        log_ova_state_snapshot("T3.5S_POST_LOAD");
    });

    NSLog(@"[HELPER] Helper.dylib constructor finished.");
}
