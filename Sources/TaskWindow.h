#import <AppKit/AppKit.h>
@class AppUsage;
extern NSNotificationName const TaskMonitorDidUpdate;

@interface TaskWindow : NSWindowController <NSTableViewDelegate, NSTableViewDataSource, NSSearchFieldDelegate>
- (void)focusSearch:(id)sender;
- (void)refresh;
@property(readonly) NSRunningApplication *pending;
@property(readonly) NSString *feedback;
- (NSArray<NSRunningApplication *> *)runningAppsWithPolicy:(NSApplicationActivationPolicy)policy;
- (AppUsage *)usageForApp:(NSRunningApplication *)app;
- (NSComparisonResult)compareApp:(NSRunningApplication *)a withApp:(NSRunningApplication *)b sort:(NSSortDescriptor *)sort;
- (BOOL)canStopApp:(NSRunningApplication *)app;
- (void)stopApp:(NSRunningApplication *)app;
@end
