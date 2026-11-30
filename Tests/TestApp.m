#import <AppKit/AppKit.h>
#import <fcntl.h>
#import <unistd.h>

// A bounded child workload gives the UI verifiable CPU, memory and disk activity.
static int RunWorker(void) {
    pid_t parent = getppid();
    size_t bytes = 24 * 1024 * 1024;
    unsigned char *memory = malloc(bytes);
    if (!memory) return 1;
    arc4random_buf(memory, bytes);
    char temp[] = "/tmp/task-manager-check.XXXXXX";
    int fd = mkstemp(temp);
    if (fd >= 0) { unlink(temp); fcntl(fd, F_NOCACHE, 1); fcntl(fd, F_RDAHEAD, 0); }
    uint64_t end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 25 * NSEC_PER_SEC;
    while (getppid() == parent && clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < end) {
        uint64_t busyUntil = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 90 * NSEC_PER_MSEC;
        while (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < busyUntil) memory[0]++;
        if (fd >= 0) { pwrite(fd, memory, 128 * 1024, 0); fsync(fd); pread(fd, memory, 32 * 1024, 0); }
        usleep(110000);
    }
    if (fd >= 0) close(fd);
    free(memory);
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "-test-worker")) return RunWorker();
        NSApplication *app = NSApplication.sharedApplication;
        BOOL accessory = [NSProcessInfo.processInfo.arguments containsObject:@"-test-accessory"];
        [app setActivationPolicy:accessory ? NSApplicationActivationPolicyAccessory : NSApplicationActivationPolicyRegular];
        if ([NSProcessInfo.processInfo.arguments containsObject:@"-test-multicore"]) {
            // Stay busy through app discovery, menu presentation and two sampling intervals.
            uint64_t stop = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 25 * NSEC_PER_SEC;
            for (int i = 0; i < 3; i++) {
                [NSThread detachNewThreadWithBlock:^{
                    while (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < stop) { }
                }];
            }
        }
        if ([NSProcessInfo.processInfo.arguments containsObject:@"-test-load"]) {
            NSTask *worker = [NSTask new];
            worker.executableURL = NSBundle.mainBundle.executableURL;
            worker.arguments = @[@"-test-worker"];
            [worker launchAndReturnError:NULL];
        }
        [NSTimer scheduledTimerWithTimeInterval:60 repeats:NO block:^(NSTimer *timer) { [NSApp terminate:nil]; }];
        [app run];
    }
    return 0;
}
