#import "AppUsage.h"

@interface UsageCharts : NSView
- (void)record:(NSDictionary<NSNumber *, AppUsage *> *)readings atTime:(NSTimeInterval)time;
- (void)showApps:(NSArray<NSRunningApplication *> *)apps selection:(NSRunningApplication *)app;
@end
