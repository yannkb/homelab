// The few macOS pieces Blood's packages don't cover: child processes with pollable pipes, the
// menu-bar item, Open at Login, the system appearance, and this Mac's own readings.
//
// Everything runs on the main thread. AppKit callbacks queue a short text event and write one
// byte to a pipe; the Blood loop watches that pipe and reads the events with hl_next_event.

#import <AppKit/AppKit.h>
#import <IOKit/ps/IOPSKeys.h>
#import <IOKit/ps/IOPowerSources.h>
#import <ServiceManagement/ServiceManagement.h>
#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

// ------------------------------------------------------------------ child processes

static void prepare_read_end(int fd) {
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    fcntl(fd, F_SETFL, O_NONBLOCK);
}

/// Starts a program with stdin closed and stdout and stderr on pipes. `argv` holds
/// NUL-terminated words. Returns the pid, or a negative errno.
int32_t hl_spawn(const uint8_t *argv, size_t len, int32_t *out_fd, int32_t *err_fd) {
    char *words[64];
    size_t n = 0;
    if (len == 0 || argv[len - 1] != 0) return -EINVAL;
    for (size_t i = 0; i < len; i += strlen((const char *)argv + i) + 1) {
        if (n == 63) return -E2BIG;
        words[n++] = (char *)argv + i;
    }
    words[n] = NULL;

    int out[2], err[2];
    if (pipe(out) != 0) return -errno;
    if (pipe(err) != 0) {
        int e = errno;
        close(out[0]);
        close(out[1]);
        return -e;
    }
    posix_spawn_file_actions_t fa;
    posix_spawnattr_t at;
    posix_spawn_file_actions_init(&fa);
    posix_spawnattr_init(&at);
    posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_adddup2(&fa, out[1], 1);
    posix_spawn_file_actions_adddup2(&fa, err[1], 2);
    // No other descriptor of this process may leak into ssh's long-lived master.
    posix_spawnattr_setflags(&at, POSIX_SPAWN_CLOEXEC_DEFAULT);
    pid_t pid = 0;
    int rc = posix_spawnp(&pid, words[0], &fa, &at, words, environ);
    posix_spawn_file_actions_destroy(&fa);
    posix_spawnattr_destroy(&at);
    close(out[1]);
    close(err[1]);
    if (rc != 0) {
        close(out[0]);
        close(err[0]);
        return -rc;
    }
    prepare_read_end(out[0]);
    prepare_read_end(err[0]);
    *out_fd = out[0];
    *err_fd = err[0];
    return pid;
}

/// Bytes read, 0 at the end of the stream, -1 when nothing is waiting.
int64_t hl_read(int32_t fd, uint8_t *buf, size_t len) {
    ssize_t n;
    do n = read(fd, buf, len);
    while (n < 0 && errno == EINTR);
    if (n < 0) return errno == EAGAIN ? -1 : 0;
    return n;
}

/// Makes writes return at once when the other side isn't reading.
void hl_nonblock(int32_t fd) { fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK); }

void hl_close(int32_t fd) { close(fd); }

/// -1 while the child runs, else its exit code (128 + signal when killed). Reaps it.
int32_t hl_reap(int32_t pid) {
    int st = 0;
    pid_t r = waitpid(pid, &st, WNOHANG);
    if (r == 0) return -1;
    if (r < 0) return 127;
    return WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
}

void hl_kill(int32_t pid) {
    kill(pid, SIGKILL);
    int st = 0;
    while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
}

// ------------------------------------------------------------------ events

static NSMutableArray<NSString *> *g_events;
static int g_pipe[2] = {-1, -1};

static void post(NSString *event) {
    [g_events addObject:event];
    uint8_t b = 1;
    (void)write(g_pipe[1], &b, 1);
}

/// Copies the next event into `buf` and returns its length, or 0 when there is none.
uint64_t hl_next_event(uint8_t *buf, size_t len) {
    uint8_t drain[64];
    while (g_pipe[0] >= 0 && read(g_pipe[0], drain, sizeof drain) > 0) {}
    if (g_events.count == 0) return 0;
    NSData *d = [g_events[0] dataUsingEncoding:NSUTF8StringEncoding];
    [g_events removeObjectAtIndex:0];
    size_t n = d.length < len ? d.length : len;
    memcpy(buf, d.bytes, n);
    return n;
}

// ------------------------------------------------------------------ menu bar

@interface HlTray : NSObject <NSMenuDelegate>
@end

static NSStatusItem *g_item;
static HlTray *g_tray;

static bool login_enabled(void) { return SMAppService.mainAppService.status == SMAppServiceStatusEnabled; }

static void toggle_login(void) {
    SMAppService *app = SMAppService.mainAppService;
    NSError *err = nil;
    bool on = login_enabled();
    bool ok = on ? [app unregisterAndReturnError:&err] : [app registerAndReturnError:&err];
    if (app.status == SMAppServiceStatusRequiresApproval) {
        post(@"login:approve");
    } else if (ok) {
        post(on ? @"login:off" : @"login:on");
    } else {
        post([@"login:error " stringByAppendingString:err.localizedDescription ?: @"unknown error"]);
    }
}

@implementation HlTray
- (void)pick:(NSMenuItem *)sender {
    NSString *event = sender.representedObject;
    if ([event isEqualToString:@"login"]) {
        toggle_login();
    } else {
        post(event);
    }
}
- (void)quit:(id)sender {
    (void)sender;
    post(@"quit");
}
// The login item can change in System Settings, so its tick is read each time the menu opens.
- (void)menuWillOpen:(NSMenu *)menu {
    for (NSMenuItem *it in menu.itemArray) {
        if ([it.representedObject isEqual:@"login"]) it.state = login_enabled() ? NSControlStateValueOn : NSControlStateValueOff;
    }
}
- (void)reopen:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply {
    (void)event;
    (void)reply;
    post(@"open");
}
- (void)quitEvent:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply {
    (void)event;
    (void)reply;
    post(@"quit");
}
- (void)themeChanged:(NSNotification *)n {
    (void)n;
    post(@"theme");
}
@end

/// The app's mark: three rack units, the top one lit. A template image that macOS tints for the
/// bar when all is well (look 0); amber (1) or red (2) otherwise.
static NSImage *mark(uint32_t look) {
    NSColor *ink = look == 0 ? NSColor.blackColor
        : look == 1 ? [NSColor colorWithSRGBRed:232 / 255.0 green:160 / 255.0 blue:32 / 255.0 alpha:1]
                    : [NSColor colorWithSRGBRed:232 / 255.0 green:72 / 255.0 blue:64 / 255.0 alpha:1];
    NSImage *img = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:YES drawingHandler:^BOOL(NSRect r) {
        (void)r;
        [ink set];
        const CGFloat rows[3] = {4.25, 9, 13.75};
        for (int i = 0; i < 3; i++) {
            CGFloat cy = rows[i];
            NSBezierPath *unit = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(2.55, cy - 1.45, 12.9, 2.9) xRadius:0.8 yRadius:0.8];
            unit.lineWidth = 1.1;
            [unit stroke];
            if (i == 0) [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(3.4, cy - 1.1, 2.2, 2.2)] fill];
            for (int k = 0; k < 2; k++) {
                [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(10.55 + 2 * k, cy - 0.8, 0.9, 1.6) xRadius:0.45 yRadius:0.45] fill];
            }
        }
        return YES;
    }];
    img.template = look == 0;
    return img;
}

static void retarget_quit(NSMenu *menu) {
    for (NSMenuItem *it in menu.itemArray) {
        if (it.submenu) retarget_quit(it.submenu);
        if ([it.keyEquivalent isEqualToString:@"q"]) {
            it.target = g_tray;
            it.action = @selector(quit:);
        }
    }
}

/// Creates the menu-bar item and takes over quit and reopen, which the window host would
/// otherwise report as "window closed". Returns the descriptor that signals waiting events.
int32_t hl_start(void) {
    if (g_tray) return g_pipe[0];
    if (pipe(g_pipe) != 0) return -1;
    prepare_read_end(g_pipe[0]);
    prepare_read_end(g_pipe[1]);
    g_events = [NSMutableArray new];
    // A held key repeats in the terminal instead of offering accents.
    [NSUserDefaults.standardUserDefaults registerDefaults:@{@"ApplePressAndHoldEnabled" : @NO}];
    g_tray = [HlTray new];
    g_item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    g_item.autosaveName = @"local.homelab.app";
    g_item.button.image = mark(0);
    g_item.button.accessibilityLabel = @"Homelab";
    retarget_quit(NSApp.mainMenu);
    NSAppleEventManager *ae = NSAppleEventManager.sharedAppleEventManager;
    [ae setEventHandler:g_tray andSelector:@selector(reopen:reply:) forEventClass:kCoreEventClass andEventID:kAEReopenApplication];
    [ae setEventHandler:g_tray andSelector:@selector(quitEvent:reply:) forEventClass:kCoreEventClass andEventID:kAEQuitApplication];
    [NSDistributedNotificationCenter.defaultCenter addObserver:g_tray selector:@selector(themeChanged:) name:@"AppleInterfaceThemeChangedNotification" object:nil];
    return g_pipe[0];
}

static NSString *text(const uint8_t *p, size_t n) {
    return [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding] ?: @"";
}

/// `menu` has one item per line: `event<TAB>title`. An empty line is a separator, and an item
/// with no event is a disabled label.
void hl_tray_set(uint32_t look, const uint8_t *tip, size_t tip_len, const uint8_t *menu, size_t menu_len) {
    if (!g_item) return;
    static uint32_t shown = 0;
    if (look != shown) {
        g_item.button.image = mark(look);
        shown = look;
    }
    g_item.button.toolTip = text(tip, tip_len);
    NSMenu *m = g_item.menu ?: [NSMenu new];
    [m removeAllItems];
    m.autoenablesItems = NO;
    m.delegate = g_tray;
    for (NSString *line in [text(menu, menu_len) componentsSeparatedByString:@"\n"]) {
        NSRange tab = [line rangeOfString:@"\t"];
        if (tab.location == NSNotFound) {
            [m addItem:NSMenuItem.separatorItem];
            continue;
        }
        NSString *event = [line substringToIndex:tab.location];
        NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:[line substringFromIndex:tab.location + 1] action:@selector(pick:) keyEquivalent:@""];
        it.target = g_tray;
        it.representedObject = event;
        it.enabled = event.length > 0;
        [m addItem:it];
    }
    g_item.menu = m;
}

// ------------------------------------------------------------------ appearance and activation

uint32_t hl_dark(void) {
    NSString *style = [NSUserDefaults.standardUserDefaults stringForKey:@"AppleInterfaceStyle"];
    return [style isEqualToString:@"Dark"] ? 1 : 0;
}

void hl_activate(void) { [NSApp activateIgnoringOtherApps:YES]; }

// ------------------------------------------------------------------ this Mac

/// "80%, charging", or nil without a battery.
static NSString *battery(void) {
    CFTypeRef info = IOPSCopyPowerSourcesInfo();
    if (!info) return nil;
    NSArray *all = CFBridgingRelease(IOPSCopyPowerSourcesList(info));
    NSString *text = nil;
    for (id one in all) {
        NSDictionary *d = (__bridge NSDictionary *)IOPSGetPowerSourceDescription(info, (__bridge CFTypeRef)one);
        // A UPS is a power source too.
        if (![d[@kIOPSTypeKey] isEqual:@kIOPSInternalBatteryType]) continue;
        int most = [d[@kIOPSMaxCapacityKey] intValue];
        int pct = most > 0 ? [d[@kIOPSCurrentCapacityKey] intValue] * 100 / most : 0;
        bool plugged = [d[@kIOPSPowerSourceStateKey] isEqual:@kIOPSACPowerValue];
        text = [NSString stringWithFormat:@"%d%%%@", pct, [d[@kIOPSIsChargingKey] boolValue] ? @", charging" : plugged ? @", plugged in" : @""];
    }
    CFRelease(info);
    return text;
}

/// This Mac's readings as `key=value` lines, like the servers' poll script. No child process, so it costs
/// next to nothing. Returns the length, or 0 when they don't fit.
uint64_t hl_mac_stats(uint8_t *buf, size_t len) {
    // Called from the Blood loop, where no pool is drained.
    @autoreleasepool {
    static host_t host;
    if (!host) host = mach_host_self();
    NSMutableString *out = [NSMutableString string];

    char chip[128] = "";
    size_t n = sizeof chip;
    sysctlbyname("machdep.cpu.brand_string", chip, &n, NULL, 0);
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    [out appendFormat:@"model=%s\nos=macOS %ld.%ld\n", chip, (long)os.majorVersion, (long)os.minorVersion];

    struct timeval boot = {0}, now;
    n = sizeof boot;
    gettimeofday(&now, NULL);
    if (sysctlbyname("kern.boottime", &boot, &n, NULL, 0) == 0) [out appendFormat:@"uptime=%ld\n", (long)(now.tv_sec - boot.tv_sec)];

    host_cpu_load_info_data_t cpu;
    mach_msg_type_number_t c = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&cpu, &c) == KERN_SUCCESS)
        [out appendFormat:@"cpu=%u %u %u %u\n", cpu.cpu_ticks[CPU_STATE_USER], cpu.cpu_ticks[CPU_STATE_NICE], cpu.cpu_ticks[CPU_STATE_SYSTEM], cpu.cpu_ticks[CPU_STATE_IDLE]];

    // "Memory used" as Activity Monitor counts it: apps, wired and compressed.
    vm_statistics64_data_t vm;
    c = HOST_VM_INFO64_COUNT;
    if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &c) == KERN_SUCCESS) {
        uint64_t total = NSProcessInfo.processInfo.physicalMemory;
        uint64_t apps = vm.internal_page_count > vm.purgeable_count ? vm.internal_page_count - vm.purgeable_count : 0;
        uint64_t used = (apps + vm.wire_count + vm.compressor_page_count) * vm_kernel_page_size;
        [out appendFormat:@"mem=%llu %llu 0 0\n", total / 1024, (used < total ? total - used : 0) / 1024];
    }

    struct statfs fs;
    if (statfs("/System/Volumes/Data", &fs) == 0) {
        uint64_t size = (uint64_t)fs.f_blocks * fs.f_bsize;
        [out appendFormat:@"disk=/ %llu %llu\n", size, size - (uint64_t)fs.f_bavail * fs.f_bsize];
    }
    NSString *power = battery();
    if (power) [out appendFormat:@"battery=%@\n", power];

    NSData *d = [out dataUsingEncoding:NSUTF8StringEncoding];
    if (d.length > len) return 0;
    memcpy(buf, d.bytes, d.length);
    return d.length;
    }
}
