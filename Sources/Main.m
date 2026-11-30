#import "TaskWindow.h"
#import "MenuBarController.h"

@interface TaskDelegate : NSObject <NSApplicationDelegate>
@property TaskWindow *controller;
@property MenuBarController *menuBar;
@end
@implementation TaskDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    self.controller = [TaskWindow new];
    self.menuBar = [[MenuBarController alloc] initWithMonitor:self.controller defaults:NSUserDefaults.standardUserDefaults];
    NSMenu *bar = [NSMenu new];
    NSMenuItem *appItem = [bar addItemWithTitle:@"" action:nil keyEquivalent:@""];
    NSMenu *app = [[NSMenu alloc] initWithTitle:@"任务管理器"];
    appItem.submenu = app;
    [app addItemWithTitle:@"关于任务管理器" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [app addItemWithTitle:@"设置…" action:@selector(showSettings:) keyEquivalent:@","].target = self;
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:@"隐藏任务管理器" action:@selector(hide:) keyEquivalent:@"h"];
    [app addItemWithTitle:@"退出任务管理器" action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenuItem *editItem = [bar addItemWithTitle:@"编辑" action:nil keyEquivalent:@""];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"编辑"];
    editItem.submenu = edit;
    [edit addItemWithTitle:@"剪切" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"复制" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"粘贴" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"全选" action:@selector(selectAll:) keyEquivalent:@"a"];
    [edit addItem:NSMenuItem.separatorItem];
    [edit addItemWithTitle:@"搜索应用" action:@selector(focusSearch:) keyEquivalent:@"f"].target = self.controller;
    NSMenuItem *windowItem = [bar addItemWithTitle:@"窗口" action:nil keyEquivalent:@""];
    NSMenu *windowMenu = [[NSMenu alloc] initWithTitle:@"窗口"];
    windowItem.submenu = windowMenu;
    [windowMenu addItemWithTitle:@"打开任务管理器" action:@selector(showMainWindow:) keyEquivalent:@""].target = self.menuBar;
    [windowMenu addItemWithTitle:@"最小化" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [windowMenu addItemWithTitle:@"关闭窗口" action:@selector(performClose:) keyEquivalent:@"w"];
    NSApp.mainMenu = bar;
    NSApp.windowsMenu = windowMenu;
    [self.controller showWindow:nil];
    [NSApp activateIgnoringOtherApps:YES];
}
- (void)showSettings:(id)sender { [self.menuBar showSettings:sender]; }
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return !self.menuBar.enabled; }
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    [self.menuBar showMainWindow:sender];
    return NO;
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        TaskDelegate *delegate = [TaskDelegate new];
        app.delegate = delegate;
        [app run];
        (void)delegate.controller;
    }
    return 0;
}
