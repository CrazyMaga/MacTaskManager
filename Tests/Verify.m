#import "TaskWindow.h"
#import "AppUsage.h"
#import "UsageCharts.h"
#import "MenuBarController.h"
#import <libproc.h>
#import <sys/sysctl.h>

@interface TaskWindow (Testing)
@property(readonly) NSTableView *table;
@property(readonly) NSSearchField *search;
@property(readonly) NSSegmentedControl *scope;
@property(readonly) NSButton *stopButton;
@property(readonly) NSArray<NSRunningApplication *> *visibleApps;
@property(readonly) NSTextField *notice;
@property(readonly) UsageCharts *charts;
- (void)scopeChanged:(id)sender;
- (NSRunningApplication *)selection;
- (AppUsage *)usageForApp:(NSRunningApplication *)app;
@end

static void Check(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "FAIL %s\n", message.UTF8String); exit(1); }
    printf("PASS %s\n", message.UTF8String);
    fflush(stdout);
}
static BOOL Until(NSTimeInterval seconds, BOOL (^condition)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!condition() && end.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.06]];
    return condition();
}
static BOOL IsFixture(NSRunningApplication *app, NSURL *url) {
    return [app.bundleURL.path.stringByStandardizingPath isEqualToString:url.path.stringByStandardizingPath];
}
static NSRunningApplication *Launch(NSURL *url, NSArray *arguments) {
    NSWorkspaceOpenConfiguration *cfg = NSWorkspaceOpenConfiguration.configuration;
    cfg.activates = NO;
    cfg.createsNewApplicationInstance = YES;
    cfg.arguments = arguments;
    __block NSRunningApplication *app;
    __block NSError *error;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:cfg completionHandler:^(NSRunningApplication *opened, NSError *err) {
        app = opened; error = err;
    }];
    Until(10, ^BOOL{ return app || error; });
    if (error) NSLog(@"Open error: %@", error);
    Check(IsFixture(app, url), @"started only the dedicated test fixture");
    Check(Until(5, ^BOOL{ return app.finishedLaunching; }), @"test application finished launching");
    return app;
}
static void Search(TaskWindow *ui, NSString *text) {
    ui.search.stringValue = text;
    [ui controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:ui.search]];
}
static void Choose(TaskWindow *ui, NSRunningApplication *app) {
    NSUInteger row = [ui.visibleApps indexOfObject:app];
    Check(row != NSNotFound, @"target application is listed");
    [ui.table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
}
static void SaveView(NSView *view, NSString *path) {
    [view layoutSubtreeIfNeeded];
    [view displayIfNeeded];
    NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    Check([[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES], @"rendered actual app content for visual verification");
}
static void SetMetric(UsageCharts *charts, NSInteger index) {
    NSSegmentedControl *picker = [charts valueForKey:@"picker"];
    picker.selectedSegment = index;
    [picker sendAction:picker.action to:picker.target];
}

typedef struct {
    uint64_t memory, reads, writes;
    double before, after;
} KernelTotals;

static KernelTotals ReadKernelTotals(pid_t parent, pid_t child) {
    KernelTotals total = {};
    total.before = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
    pid_t pids[] = {parent, child};
    for (int i = 0; i < 2; i++) {
        struct rusage_info_v4 raw = {};
        if (proc_pid_rusage(pids[i], RUSAGE_INFO_V4, (rusage_info_t *)&raw) != 0)
            Check(NO, @"read kernel counters directly for both fixture PIDs");
        total.memory += raw.ri_phys_footprint;
        total.reads += raw.ri_diskio_bytesread;
        total.writes += raw.ri_diskio_byteswritten;
    }
    total.after = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
    return total;
}

static void VerifyOtherMetrics(TaskWindow *ui, NSRunningApplication *app, NSRunningApplication *idle) {
    pid_t pid = app.processIdentifier, children[8] = {};
    int nbytes = proc_listpids(PROC_PPID_ONLY, (uint32_t)pid, children, sizeof(children));
    Check(nbytes == sizeof(pid_t) && children[0] > 0, @"kernel lists precisely one child for the workload");
    // Bracket the production sampler on both ends. This accommodates counter changes during a read.
    UsageSampler *sampler = [UsageSampler new];
    NSArray *apps = @[app, idle];
    KernelTotals beforeStart = ReadKernelTotals(pid, children[0]);
    AppUsage *first = [sampler sample:apps][@(pid)];
    KernelTotals afterStart = ReadKernelTotals(pid, children[0]);
    Check(first.processes == 2 && first.readable == 2 && ![first valueForColumn:@"read"] && ![first valueForColumn:@"write"],
          @"each process is counted once and first-sample disk speeds remain unknown");
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.5]];
    KernelTotals beforeEnd = ReadKernelTotals(pid, children[0]);
    NSDictionary *last = [sampler sample:apps];
    KernelTotals afterEnd = ReadKernelTotals(pid, children[0]);
    AppUsage *measured = last[@(pid)], *separate = last[@(idle.processIdentifier)];
    Check(measured.processes == 2 && measured.comparable == 2 && separate.processes == 1,
          @"same-name instances and child-process totals remain separate");
    double loMemory = MIN(beforeEnd.memory, afterEnd.memory), hiMemory = MAX(beforeEnd.memory, afterEnd.memory);
    Check(measured.memoryBytes + 65536.0 >= loMemory && measured.memoryBytes <= hiMemory + 65536.0,
          @"physical footprint matches the sum of individual kernel readings within 64 KB");
    double longest = afterEnd.after - beforeStart.before, shortest = beforeEnd.before - afterStart.after;
    double readLo = (beforeEnd.reads - afterStart.reads) / longest;
    double readHi = (afterEnd.reads - beforeStart.reads) / shortest;
    double writeLo = (beforeEnd.writes - afterStart.writes) / longest;
    double writeHi = (afterEnd.writes - beforeStart.writes) / shortest;
    Check(readLo > 0 && writeLo > readHi &&
          measured.readBytesPerSecond >= readLo - 1 && measured.readBytesPerSecond <= readHi + 1 &&
          measured.writeBytesPerSecond >= writeLo - 1 && measured.writeBytesPerSecond <= writeHi + 1,
          @"unequal disk read and write rates agree with independent kernel byte deltas and elapsed time");
    printf("Kernel cross-check: %s memory (%llu kernel bytes), read %.0f B/s [%.0f, %.0f], write %.0f B/s [%.0f, %.0f]\n",
           [measured displayForColumn:@"memory"].UTF8String, afterEnd.memory,
           measured.readBytesPerSecond, readLo, readHi, measured.writeBytesPerSecond, writeLo, writeHi);

    int mib[] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, pid};
    struct kinfo_proc info = {}; size_t length = sizeof(info);
    Check(sysctl(mib, 4, &info, &length, NULL, 0) == 0 && length == sizeof(info), @"kernel supplies process identity and start timestamp");
    double started = info.kp_proc.p_starttime.tv_sec + info.kp_proc.p_starttime.tv_usec / 1e6;
    NSDate *date = TaskAppLaunchDate(app);
    Check(date && fabs(date.timeIntervalSince1970 - started) < 5, @"launch timestamp agrees with the OS process start");
    NSInteger row = [ui.visibleApps indexOfObject:app];
    NSTableCellView *pidCell = [ui.table viewAtColumn:[ui.table columnWithIdentifier:@"pid"] row:row makeIfNecessary:YES];
    NSTableCellView *dateCell = [ui.table viewAtColumn:[ui.table columnWithIdentifier:@"launch"] row:row makeIfNecessary:YES];
    NSDateFormatter *clock = [NSDateFormatter new];
    clock.dateFormat = @"HH:mm";
    Check(pidCell.textField.stringValue.intValue == info.kp_proc.p_pid &&
          [dateCell.textField.stringValue isEqual:[clock stringFromDate:date]], @"visible PID and launch time identify the correct instance");
    for (NSNumber *policy in @[@(NSApplicationActivationPolicyRegular), @(NSApplicationActivationPolicyAccessory)]) {
        NSMutableSet *expected = [NSMutableSet set];
        for (NSRunningApplication *candidate in NSWorkspace.sharedWorkspace.runningApplications) {
            if (candidate.activationPolicy == policy.integerValue && !candidate.terminated && candidate.processIdentifier > 0 &&
                (candidate.activationPolicy == NSApplicationActivationPolicyRegular || [candidate.bundleURL.pathExtension.lowercaseString isEqual:@"app"]))
                [expected addObject:candidate];
        }
        NSArray *list = [ui runningAppsWithPolicy:policy.integerValue];
        Check(list.count == expected.count && [[NSSet setWithArray:list] isEqual:expected],
              @"application inventory and count match macOS registration for the active category");
    }
    Check(ui.visibleApps.count == 2 && [[[ui valueForKey:@"countLabel"] stringValue] hasPrefix:@"匹配 2 个"],
          @"search shows two matching instances in the list and the displayed count");
    NSUInteger recovered = 0;
    for (NSRunningApplication *candidate in [ui runningAppsWithPolicy:NSApplicationActivationPolicyRegular]) {
        if (candidate.launchDate) continue;
        int processMIB[] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, candidate.processIdentifier};
        struct kinfo_proc observed = {}; size_t size = sizeof(observed);
        if (sysctl(processMIB, 4, &observed, &size, NULL, 0) || size != sizeof(observed)) continue;
        NSDate *fallback = TaskAppLaunchDate(candidate);
        Check(fallback && fabs(fallback.timeIntervalSince1970 - observed.kp_proc.p_starttime.tv_sec) < 1,
              @"kernel-backed fallback fills a live application's missing launch timestamp");
        recovered++;
    }
    printf("Live apps with recovered start time: %lu\n", recovered);

    UsageCharts *chart = [[UsageCharts alloc] initWithFrame:NSMakeRect(0, 0, 880, 148)];
    [chart showApps:@[app] selection:app];
    SetMetric(chart, 2);
    [chart record:@{@(pid): measured} atTime:10];
    [chart record:@{} atTime:12];
    NSValue *gap = [[chart valueForKeyPath:@"trend.points"] lastObject];
    Check(isnan(gap.pointValue.y) && [[chart valueForKeyPath:@"trend.currentText"] isEqual:@"—"] &&
          ![[chart valueForKeyPath:@"ranking.leaders"] count], @"unavailable data leaves a gap in the trend and is excluded from ranking");
    AppUsage *zero = [AppUsage new]; zero.app = app; zero.readable = zero.comparable = zero.processes = 1;
    [chart record:@{@(pid):zero} atTime:14];
    Check([[chart valueForKeyPath:@"trend.currentText"] isEqual:@"0 B/s"], @"measured zero is distinct from missing data");
    [chart record:@{@(pid):zero} atTime:75];
    Check([[chart valueForKeyPath:@"trend.points"] count] == 1, @"old samples leave the 60-second chart window");
    zero.processes = 2;
    Check([[zero displayForColumn:@"memory"] hasSuffix:@"*"] && [[zero coverageForColumn:@"memory"] containsString:@"1 / 2"],
          @"partial process totals carry a coverage marker");
    zero.processTreeUnavailable = YES;
    Check([[zero coverageForColumn:@"memory"] containsString:@"仅计入主进程"], @"unavailable child inventory is reported");
    Check([FormatUsageNumber(@"memory", 1000000000) isEqual:@"1.0 GB"] &&
          [FormatUsageNumber(@"read", 1000000) isEqual:@"1.0 MB/s"] &&
          [FormatUsageNumber(@"write", 1000) isEqual:@"1.0 KB/s"], @"memory and throughput labels use consistent decimal units");
}

static void VerifyMenuBar(TaskWindow *monitor, NSURL *fixture, NSString *workDirectory) {
    NSString *suite = [@"local.jojo.task-manager-check." stringByAppendingString:NSUUID.UUID.UUIDString];
    NSUserDefaults *prefs = [[NSUserDefaults alloc] initWithSuiteName:suite];
    MenuBarController *bar = [[MenuBarController alloc] initWithMonitor:monitor defaults:prefs];
    Check(bar.enabled, @"menu bar item appears by default");
    [bar showSettings:nil];
    NSButton *checkbox = [bar valueForKey:@"showCheckbox"];
    [checkbox performClick:nil];
    Check(!bar.enabled && ![bar valueForKey:@"statusItem"], @"settings switch removes the actual status item");
    [prefs synchronize];
    MenuBarController *restored = [[MenuBarController alloc] initWithMonitor:monitor defaults:[[NSUserDefaults alloc] initWithSuiteName:suite]];
    Check(!restored.enabled, @"disabled setting is restored by a new controller");
    [checkbox performClick:nil];
    Check(bar.enabled && [prefs boolForKey:@"ShowTaskManagerInMenuBar"], @"status item can be enabled again");
    [[bar valueForKey:@"settings"] close];
    [monitor.window performClose:nil];
    Check(Until(3, ^BOOL{ return !monitor.window.visible; }), @"main window closes before opening the menu panel");
    double displayedTime = [[monitor.charts valueForKeyPath:@"trend.now"] doubleValue];
    Check(Until(6, ^BOOL{
        id frame = [[monitor.charts valueForKey:@"history"] lastObject];
        return [[frame valueForKey:@"time"] doubleValue] > displayedTime;
    }) && [[monitor.charts valueForKeyPath:@"trend.now"] doubleValue] == displayedTime,
          @"background sampling preserves history without rebuilding the hidden chart");
    NSStatusItem *item = [bar valueForKey:@"statusItem"];
    Check(item.button && item.button.image.isTemplate, @"native template icon is present");
    Check(Until(4, ^BOOL{ return item.button.window != nil; }), @"status item has a window in the system menu bar");
    [item.button performClick:nil];
    Check(Until(3, ^BOOL{ return [bar valueForKey:@"quickWindow"] != nil; }), @"native status button dispatches its configured action");
    NSPanel *quickWindow = [bar valueForKey:@"quickWindow"];
    NSViewController *panel = [bar valueForKey:@"panel"];
    BOOL presented = Until(4, ^BOOL{ return quickWindow.visible && panel.view.window.visible; });
    if (!presented) NSLog(@"Status visible=%d window=%d bounds=%@ visibleRect=%@ popover=%d contentWindow=%@ content=%@",
                          item.visible, item.button.window.visible, NSStringFromRect(item.button.bounds), NSStringFromRect(item.button.visibleRect),
                          quickWindow.visible, panel.view.window, NSStringFromRect(panel.view.frame));
    Check(presented && !monitor.window.visible, @"status button opens a compact popover with the main window closed");
    NSTableView *table = [panel valueForKey:@"table"];
    Check(table.numberOfRows > 0 && table.numberOfColumns == 3, @"compact application list has name, CPU and memory columns");
    SaveView(panel.view, [workDirectory stringByAppendingPathComponent:@"compact-panel-check.png"]);
    [item.button performClick:nil];
    Check(Until(4, ^BOOL{ return !quickWindow.visible; }), @"clicking the status item again dismisses the panel");
    NSRunningApplication *b = Launch(fixture, @[]);
    NSRunningApplication *a = Launch(fixture, @[@"-test-multicore"]);
    [item.button performClick:nil];
    Check(Until(8, ^BOOL{ return quickWindow.visible && [[panel valueForKey:@"apps"] containsObject:a] && [monitor usageForApp:a].comparable; }), @"popover shows fresh samples for a newly started application");
    NSUInteger cores = NSProcessInfo.processInfo.activeProcessorCount;
    Check(Until(7, ^BOOL{ return [monitor usageForApp:a].cpuCoresUsed > (cores > 1 ? 1.0 : 0.5); }), @"busy fixture exercises concurrent CPU use");
    AppUsage *busy = [monitor usageForApp:a];
    double singleCorePercent = busy.cpuCoresUsed * 100;
    Check(busy.cpuPercent <= 100 && fabs(busy.cpuPercent - MIN(100.0, singleCorePercent / cores)) < 0.00001,
          @"CPU reporting uses the whole machine denominator");
    printf("CPU sample: %lu active logical CPUs, %.2f%% single-core scale, %s of machine\n",
           cores, singleCorePercent, [busy displayForColumn:@"cpu"].UTF8String);
    NSInteger row = [[panel valueForKey:@"apps"] indexOfObject:a];
    [table scrollRowToVisible:row];
    for (NSString *key in @[@"cpu", @"memory"]) {
        NSTableCellView *cell = [table viewAtColumn:[table columnWithIdentifier:key] row:row makeIfNecessary:YES];
        Check([cell.textField.stringValue isEqual:[[monitor usageForApp:a] displayForColumn:key]], @"compact and full windows use the same resource values");
    }
    NSSegmentedControl *scope = [panel valueForKey:@"scope"];
    scope.selectedSegment = 1;
    [scope sendAction:scope.action to:scope.target];
    Check(![[panel valueForKey:@"apps"] containsObject:a], @"compact background scope excludes regular apps");
    scope.selectedSegment = 0;
    [scope sendAction:scope.action to:scope.target];
    row = [[panel valueForKey:@"apps"] indexOfObject:a];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    table.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"memory" ascending:YES]];
    NSButton *stop = [panel valueForKey:@"stopButton"];
    Check([[panel valueForKey:@"selectedApp"] isEqual:a] && stop.enabled && IsFixture(a, fixture), @"compact selection remains attached to the exact test instance after sorting");
    [stop performClick:nil];
    Check(Until(7, ^BOOL{ return a.terminated && ![[panel valueForKey:@"apps"] containsObject:a] && !stop.enabled; }) && !b.terminated, @"compact termination removes only the selected test instance");
    [b terminate];
    Check(Until(6, ^BOOL{ return b.terminated; }), @"compact test fixture cleanup");
    NSButton *openFull = [panel valueForKey:@"fullButton"];
    [openFull performClick:nil];
    Check(Until(4, ^BOOL{ return !quickWindow.visible && monitor.window.visible; }), @"full window reopens from the compact panel");
    id newestFrame = [[monitor.charts valueForKey:@"history"] lastObject];
    Check([[monitor.charts valueForKeyPath:@"trend.now"] doubleValue] == [[newestFrame valueForKey:@"time"] doubleValue] &&
          [[monitor.charts valueForKeyPath:@"trend.now"] doubleValue] > displayedTime,
          @"reopening immediately displays samples collected while the main window was closed");
    [prefs removePersistentDomainForName:suite];
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3 && argc != 4) return 2;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        TaskWindow *ui = [TaskWindow new];
        [ui.window orderBack:nil];
        if (argc == 4 && !strcmp(argv[3], "--menu-only")) {
            VerifyMenuBar(ui, [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES], [@(argv[2]) stringByDeletingLastPathComponent]);
            return 0;
        }
        if (!strcmp(argv[1], "--live-preview")) {
            // Capture the same production charts using current Mac readings, with a full time window.
            NSDate *start = [NSDate date];
            Check(Until(72, ^BOOL{
                return -start.timeIntervalSinceNow >= 61 && [[ui.charts valueForKeyPath:@"ranking.leaders"] count] > 0;
            }), @"one minute of live chart samples available");
            SaveView(ui.charts, @(argv[2]));
            return 0;
        }
        Check(!ui.stopButton.enabled, @"no termination action without a selection");
        NSURL *fixture = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        NSRunningApplication *a = Launch(fixture, @[@"-test-load"]);
        NSRunningApplication *b = Launch(fixture, @[]);
        Check(![a isEqual:b], @"two same-name instances have distinct identities");
        Check(Until(6, ^BOOL{ return [ui.visibleApps containsObject:a] && [ui.visibleApps containsObject:b]; }), @"both new applications appeared automatically");
        Search(ui, @"local.jojo.task-manager-test-fixture");
        Check(ui.visibleApps.count == 2, @"search by bundle identifier");
        Choose(ui, a);
        Check(Until(12, ^BOOL{
            AppUsage *loaded = [ui usageForApp:a], *idle = [ui usageForApp:b];
            return loaded.comparable >= 2 && idle.readable >= 1 && loaded.cpuCoresUsed > 0.1 && loaded.cpuCoresUsed < 1.2 &&
                loaded.memoryBytes > idle.memoryBytes + 15 * 1024 * 1024 && loaded.writeBytesPerSecond > 0;
        }), @"live sampling attributes the busy child's CPU, memory and disk writes to the selected app");
        VerifyOtherMetrics(ui, a, b);
        AppUsage *sample = [ui usageForApp:a];
        NSArray *metrics = @[@"cpu", @"memory", @"read", @"write"];
        for (NSInteger index = 0; index < (NSInteger)metrics.count; index++) {
            SetMetric(ui.charts, index);
            NSString *key = metrics[index];
            NSArray<AppUsage *> *ranked = [ui.charts valueForKeyPath:@"ranking.leaders"];
            Check([ranked.firstObject.app isEqual:a] &&
                  [[ui.charts valueForKeyPath:@"trend.app"] isEqual:a] &&
                  [[ui.charts valueForKeyPath:@"trend.currentText"] isEqual:[sample displayForColumn:key]],
                  [@"chart rank and selected value agree with live sampler for " stringByAppendingString:key]);
            NSValue *last = [[ui.charts valueForKeyPath:@"trend.points"] lastObject];
            Check(last && last.pointValue.y == [sample valueForColumn:key].doubleValue, @"trend endpoint matches the current reading");
        }
        Choose(ui, b);
        Check([[ui.charts valueForKeyPath:@"trend.app"] isEqual:b], @"trend switches between same-name instances");
        Choose(ui, a);
        SetMetric(ui.charts, 0);
        Check(Until(6, ^BOOL{
            NSUInteger finite = 0;
            for (NSValue *v in [ui.charts valueForKeyPath:@"trend.points"])
                if (isfinite(v.pointValue.y)) finite++;
            return finite >= 3;
        }), @"successive live samples accumulate in the trend");
        printf("Workload: %lu processes, %.1f%% CPU, %.1f MB, %.0f B/s read, %.0f B/s write\n",
               sample.readable, sample.cpuPercent, sample.memoryBytes / 1e6, sample.readBytesPerSecond, sample.writeBytesPerSecond);
        for (NSString *key in @[@"cpu", @"memory", @"read", @"write"]) {
            NSInteger col = [ui.table columnWithIdentifier:key];
            Check(col >= 0, [@"column exists " stringByAppendingString:key]);
            NSTableCellView *cell = [ui.table viewAtColumn:col row:[ui.visibleApps indexOfObject:a] makeIfNecessary:YES];
            Check(cell.textField.stringValue.length && ![cell.textField.stringValue isEqual:@"—"],
                  [@"measured value visible in " stringByAppendingString:key]);
        }
        ui.table.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"memory" ascending:NO]];
        Check([ui.visibleApps.firstObject isEqual:a] && [[ui selection] isEqual:a], @"descending memory sort keeps the selected app");
        ui.table.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"memory" ascending:YES]];
        Check([ui.visibleApps.firstObject isEqual:b] && [[ui selection] isEqual:a], @"reversing sort changes row order while keeping the same termination target");
        Search(ui, @(a.processIdentifier).stringValue);
        Check(ui.visibleApps.count == 1 && [[ui selection] isEqual:a], @"PID search preserves the right instance");
        Search(ui, @"--unmatched--");
        Check(ui.visibleApps.count == 0 && !ui.stopButton.enabled && ![ui selection], @"empty results disable termination and clear hidden selection");
        Check(![[ui.charts valueForKeyPath:@"ranking.leaders"] count] && ![ui.charts valueForKeyPath:@"trend.app"], @"empty search clears both charts");
        Search(ui, @"");
        Choose(ui, a);
        SaveView(ui.window.contentView, @(argv[2]));
        Check(ui.stopButton.enabled && [[ui selection] isEqual:a] && IsFixture(a, fixture), @"button targets the selected fixture only");
        [ui.stopButton performClick:nil];
        Check(Until(8, ^BOOL{ return a.terminated && ![ui.visibleApps containsObject:a] && [ui.notice.stringValue containsString:@"已退出"]; }), @"button really terminates the selected process, updates the list and reports exit");
        Check(!b.terminated && [ui.visibleApps containsObject:b] && !ui.stopButton.enabled, @"other instance survived and did not inherit the selection");
        Check(![[ui.charts valueForKeyPath:@"trend.app"] isEqual:a], @"exited app is removed from the trend");
        Choose(ui, b);
        [b terminate];
        Check(Until(6, ^BOOL{ return b.terminated && ![ui selection] && !ui.stopButton.enabled; }), @"external exit clears the selected row and disables termination");
        NSRunningApplication *accessory = Launch(fixture, @[@"-test-accessory"]);
        ui.scope.selectedSegment = 1;
        [ui scopeChanged:ui.scope];
        Check(Until(5, ^BOOL{ return [ui.visibleApps containsObject:accessory]; }), @"background app category discovers an accessory application");
        Check(Until(8, ^BOOL{ return [ui usageForApp:accessory].comparable && [ui usageForApp:accessory].memoryBytes > 0; }), @"background apps also receive live CPU, memory and disk rates");
        Choose(ui, accessory);
        Check([[ui.charts valueForKeyPath:@"trend.app"] isEqual:accessory], @"charts follow the background scope");
        ui.scope.selectedSegment = 0;
        [ui scopeChanged:ui.scope];
        Check(![ui selection] && !ui.stopButton.enabled, @"changing category clears a hidden target");
        [accessory terminate];
        Check(Until(5, ^BOOL{ return accessory.terminated; }), @"test fixture cleanup");
        VerifyMenuBar(ui, fixture, [@(argv[2]) stringByDeletingLastPathComponent]);
        [ui.window orderOut:nil];
    }
    return 0;
}
