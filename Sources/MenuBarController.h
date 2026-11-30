#import <AppKit/AppKit.h>
@class TaskWindow;

@interface MenuBarController : NSObject
- (instancetype)initWithMonitor:(TaskWindow *)monitor defaults:(NSUserDefaults *)defaults;
@property(readonly) BOOL enabled;
- (void)showSettings:(id)sender;
- (void)showMainWindow:(id)sender;
@end
