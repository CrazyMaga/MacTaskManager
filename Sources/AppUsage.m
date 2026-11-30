#import "AppUsage.h"
#import <libproc.h>
#import <mach/mach_time.h>
#import <sys/sysctl.h>
#import <unistd.h>

NSString *const TaskCPUColumnTitle = @"占整机 CPU";
NSString *const TaskCPUColumnHelp = @"该应用及其子进程占整机 CPU 的比例。全部可用逻辑核心满载合计为 100%。";

NSString *TaskAppName(NSRunningApplication *app) {
    NSString *name = app.localizedName;
    if (name.length) return name;
    NSString *file = app.bundleURL.lastPathComponent;
    if (file.length) return file.stringByDeletingPathExtension;
    return app.executableURL.lastPathComponent ?: @"未命名应用";
}

NSDate *TaskAppLaunchDate(NSRunningApplication *app) {
    NSDate *date = app.launchDate;
    if (date || !app || app.terminated) return date;
    struct proc_bsdinfo info = {};
    pid_t pid = app.processIdentifier;
    if (pid <= 0 || proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) != sizeof(info) ||
        !info.pbi_start_tvsec || ![app isEqual:[NSRunningApplication runningApplicationWithProcessIdentifier:pid]]) return nil;
    return [NSDate dateWithTimeIntervalSince1970:info.pbi_start_tvsec + info.pbi_start_tvusec / 1e6];
}

static NSString *ByteAmount(double bytes, BOOL rate) {
    NSArray *units = @[@"B", @"KB", @"MB", @"GB", @"TB"];
    NSUInteger unit = 0;
    while (bytes >= 1000 && unit + 1 < units.count) { bytes /= 1000; unit++; }
    return [NSString stringWithFormat:@"%.*f %@%@", (unit && bytes < 100) ? 1 : 0,
            bytes, units[unit], rate ? @"/s" : @""];
}

NSString *FormatUsageNumber(NSString *metric, double value) {
    return [metric isEqual:@"cpu"] ? [NSString stringWithFormat:@"%.1f%%", value] :
        ByteAmount(value, ![metric isEqual:@"memory"]);
}

void TaskUpdateUsageCell(NSTableCellView *cell, NSTableColumn *column, AppUsage *usage) {
    NSString *text = [usage displayForColumn:column.identifier] ?: @"—";
    if (![cell.textField.stringValue isEqual:text]) cell.textField.stringValue = text;
    NSString *coverage = [usage coverageForColumn:column.identifier] ?: @"正在等待采样";
    NSString *tip = [NSString stringWithFormat:@"%@ · %@", column.headerToolTip, coverage];
    if (![cell.toolTip isEqual:tip]) cell.toolTip = tip;
}

@implementation AppUsage
- (double)cpuPercent {
    return MIN(100.0, 100.0 * self.cpuCoresUsed / MAX((NSUInteger)1, self.activeProcessorCount));
}
- (NSString *)displayForColumn:(NSString *)column {
    NSNumber *value = [self valueForColumn:column];
    if (!value) return @"—";
    NSString *text = FormatUsageNumber(column, value.doubleValue);
    NSUInteger measured = [column isEqual:@"memory"] ? self.readable : self.comparable;
    return measured < self.processes || self.processTreeUnavailable ? [text stringByAppendingString:@"*"] : text;
}
- (NSString *)coverageForColumn:(NSString *)column {
    NSUInteger measured = [column isEqual:@"memory"] ? self.readable : self.comparable;
    if (!measured) return self.readable ? @"正在等待下一次采样" : @"系统未提供读数";
    if (self.processTreeUnavailable) return @"仅计入主进程，系统未提供子进程列表";
    return [NSString stringWithFormat:@"已计入 %lu / %lu 个进程", measured, self.processes];
}
- (NSNumber *)valueForColumn:(NSString *)column {
    if ([column isEqual:@"memory"]) return self.readable ? @(self.memoryBytes) : nil;
    if (!self.comparable) return nil;
    if ([column isEqual:@"cpu"]) return @(self.cpuPercent);
    if ([column isEqual:@"read"]) return @(self.readBytesPerSecond);
    if ([column isEqual:@"write"]) return @(self.writeBytesPerSecond);
    return nil;
}
@end

typedef struct {
    uint64_t timestamp;
    uint64_t startTime;
    uint64_t userTime;
    uint64_t systemTime;
    uint64_t readBytes;
    uint64_t writtenBytes;
} ProcessSample;

// A single snapshot of parent IDs avoids spawning ps or scanning the system for each app.
static NSDictionary<NSNumber *, NSNumber *> *ParentPIDs(void) {
    int mib[] = {CTL_KERN, KERN_PROC, KERN_PROC_UID, (int)geteuid()};
    for (int attempt = 0; attempt < 3; attempt++) {
        size_t size = 0;
        if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0) break;
        size += 64 * sizeof(struct kinfo_proc);
        NSMutableData *storage = [NSMutableData dataWithLength:size];
        if (sysctl(mib, 4, storage.mutableBytes, &size, NULL, 0) != 0) {
            if (errno == ENOMEM) continue;
            break;
        }
        const struct kinfo_proc *rows = storage.bytes;
        NSMutableDictionary *parents = [NSMutableDictionary dictionary];
        for (size_t i = 0; i < size / sizeof(*rows); i++)
            parents[@(rows[i].kp_proc.p_pid)] = @(rows[i].kp_eproc.e_ppid);
        return parents;
    }
    return nil;
}

@implementation UsageSampler {
    NSDictionary<NSNumber *, NSData *> *_previous;
}
- (NSDictionary<NSNumber *, AppUsage *> *)sample:(NSArray<NSRunningApplication *> *)apps {
    NSDictionary<NSNumber *, NSNumber *> *parents = ParentPIDs();
    NSMutableDictionary<NSNumber *, AppUsage *> *regular = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, AppUsage *> *background = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, AppUsage *> *result = [NSMutableDictionary dictionary];
    NSUInteger activeProcessorCount = MAX((NSUInteger)1, NSProcessInfo.processInfo.activeProcessorCount);
    for (NSRunningApplication *app in apps) {
        if (app.terminated || app.processIdentifier <= 0) continue;
        AppUsage *usage = [AppUsage new];
        usage.app = app;
        usage.processTreeUnavailable = parents == nil;
        usage.activeProcessorCount = activeProcessorCount;
        NSNumber *pid = @(app.processIdentifier);
        result[pid] = usage;
        if (app.activationPolicy == NSApplicationActivationPolicyRegular) regular[pid] = usage;
        else background[pid] = usage;
    }
    NSMutableSet *pids = [NSMutableSet setWithArray:result.allKeys];
    if (parents) [pids addObjectsFromArray:parents.allKeys];
    NSMutableDictionary *current = [NSMutableDictionary dictionary];
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    for (NSNumber *pid in pids) {
        // A helper may also have its own background row. Within each tab count it only once.
        AppUsage *foregroundOwner = nil, *backgroundOwner = nil;
        NSNumber *ancestor = pid;
        NSUInteger hops = 0;
        while (ancestor.intValue > 1 && hops++ <= parents.count) {
            foregroundOwner = regular[ancestor];
            if (foregroundOwner) break;
            if (!backgroundOwner) backgroundOwner = background[ancestor];
            ancestor = parents[ancestor];
        }
        if (!foregroundOwner && !backgroundOwner) continue;
        struct rusage_info_v2 raw = {};
        BOOL success = proc_pid_rusage(pid.intValue, RUSAGE_INFO_V2, (rusage_info_t *)&raw) == 0;
        ProcessSample sample = {
            .timestamp = mach_absolute_time(), .startTime = raw.ri_proc_start_abstime,
            .userTime = raw.ri_user_time, .systemTime = raw.ri_system_time,
            .readBytes = raw.ri_diskio_bytesread, .writtenBytes = raw.ri_diskio_byteswritten
        };
        const ProcessSample *old = _previous[pid].bytes;
        BOOL comparable = success && old && old->startTime == sample.startTime &&
            sample.timestamp > old->timestamp && sample.userTime >= old->userTime &&
            sample.systemTime >= old->systemTime && sample.readBytes >= old->readBytes &&
            sample.writtenBytes >= old->writtenBytes;
        if (success) current[pid] = [NSData dataWithBytes:&sample length:sizeof(sample)];
        AppUsage *owners[2] = {foregroundOwner, backgroundOwner};
        for (int i = 0; i < 2; i++) {
            AppUsage *group = owners[i];
            if (!group) continue;
            group.processes++;
            if (!success) continue;
            group.readable++;
            group.memoryBytes += raw.ri_phys_footprint;
            if (!comparable) continue;
            group.comparable++;
            double ticks = sample.timestamp - old->timestamp;
            double seconds = ticks * timebase.numer / timebase.denom / 1e9;
            uint64_t cpuTicks = (sample.userTime - old->userTime) +
                                (sample.systemTime - old->systemTime);
            group.cpuCoresUsed += (double)cpuTicks / ticks;
            group.readBytesPerSecond += (sample.readBytes - old->readBytes) / seconds;
            group.writeBytesPerSecond += (sample.writtenBytes - old->writtenBytes) / seconds;
        }
    }
    _previous = current;
    return result;
}
@end
