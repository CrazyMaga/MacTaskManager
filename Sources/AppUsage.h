#import <AppKit/AppKit.h>

NSString *TaskAppName(NSRunningApplication *app);
NSDate *TaskAppLaunchDate(NSRunningApplication *app);
NSString *FormatUsageNumber(NSString *metric, double value);
extern NSString *const TaskCPUColumnTitle;
extern NSString *const TaskCPUColumnHelp;

@interface AppUsage : NSObject
@property NSRunningApplication *app;
@property NSUInteger processes;
@property NSUInteger readable;
@property NSUInteger comparable;
@property BOOL processTreeUnavailable;
@property uint64_t memoryBytes;
@property double cpuCoresUsed;
@property NSUInteger activeProcessorCount;
@property(readonly) double cpuPercent;
@property double readBytesPerSecond;
@property double writeBytesPerSecond;
- (NSString *)displayForColumn:(NSString *)column;
- (NSString *)coverageForColumn:(NSString *)column;
- (NSNumber *)valueForColumn:(NSString *)column;
@end

void TaskUpdateUsageCell(NSTableCellView *cell, NSTableColumn *column, AppUsage *usage);

@interface UsageSampler : NSObject
// Call serially so each rate uses the preceding sample.
- (NSDictionary<NSNumber *, AppUsage *> *)sample:(NSArray<NSRunningApplication *> *)apps;
@end
