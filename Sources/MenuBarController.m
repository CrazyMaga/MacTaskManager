#import "MenuBarController.h"
#import "TaskWindow.h"
#import "AppUsage.h"
#import "Mark.h"
#import <QuartzCore/CALayer.h>

#define HAS_STATUS_ITEM_SESSIONS __has_include(<AppKit/NSStatusItemExpandedInterfaceSession.h>)

static NSString *const ShowMenuBarItem = @"ShowTaskManagerInMenuBar";

static NSTextField *SmallLabel(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *field = [NSTextField labelWithString:text];
    field.font = [NSFont systemFontOfSize:size weight:weight];
    field.textColor = color;
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    field.maximumNumberOfLines = 1;
    [field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return field;
}

@interface QuickPanel : NSViewController <NSTableViewDataSource, NSTableViewDelegate>
@property TaskWindow *monitor;
@property(weak) MenuBarController *owner;
@property NSSegmentedControl *scope;
@property NSTableView *table;
@property NSTextField *count;
@property NSTextField *notice;
@property NSButton *stopButton;
@property NSButton *fullButton;
@property NSArray<NSRunningApplication *> *apps;
@property BOOL reloading;
@property BOOL tracksTermination;
- (void)startDisplaying;
- (void)stopDisplaying;
@end

@implementation QuickPanel
- (void)loadView {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 382, 373)];
    self.view = root;
    NSImageView *mark = [NSImageView imageViewWithImage:TaskMark(34)];
    NSTextField *title = SmallLabel(@"任务管理器", 17, NSFontWeightBold, NSColor.labelColor);
    self.count = SmallLabel(@"", 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
    NSButton *gear = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:@"设置"] target:self.owner action:@selector(showSettings:)];
    gear.bezelStyle = NSBezelStyleAccessoryBarAction;
    gear.toolTip = @"设置";
    self.scope = [NSSegmentedControl segmentedControlWithLabels:@[@"常规应用", @"后台应用"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(scopeChanged:)];
    self.scope.controlSize = NSControlSizeSmall;
    self.scope.selectedSegment = 0;
    self.scope.accessibilityLabel = @"简洁面板应用类别";
    self.table = [NSTableView new];
    self.table.style = NSTableViewStylePlain;
    self.table.rowHeight = 28;
    self.table.intercellSpacing = NSMakeSize(0, 1);
    self.table.allowsColumnReordering = NO;
    self.table.allowsColumnResizing = NO;
    self.table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    self.table.delegate = self;
    self.table.dataSource = self;
    self.table.accessibilityLabel = @"应用占用列表";
    NSArray *keys = @[@"name", @"cpu", @"memory"];
    NSArray *titles = @[@"应用", TaskCPUColumnTitle, @"内存"];
    NSArray *widths = @[@181, @88, @82];
    for (NSUInteger i = 0; i < keys.count; i++) {
        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:keys[i]];
        col.title = titles[i];
        if ([keys[i] isEqual:@"cpu"]) col.headerToolTip = TaskCPUColumnHelp;
        if ([keys[i] isEqual:@"memory"]) col.headerToolTip = @"应用及子进程的物理内存占用";
        col.width = [widths[i] doubleValue];
        col.minWidth = i == 0 ? 100 : col.width;
        col.editable = NO;
        col.resizingMask = i == 0 ? NSTableColumnAutoresizingMask : NSTableColumnNoResizing;
        col.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:keys[i] ascending:i == 0];
        [self.table addTableColumn:col];
    }
    NSScrollView *scroll = [NSScrollView new];
    scroll.documentView = self.table;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    self.notice = SmallLabel(@"", 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
    self.stopButton = [NSButton buttonWithTitle:@"强制终止" target:self action:@selector(stopSelected:)];
    self.stopButton.bezelStyle = NSBezelStyleRounded;
    self.stopButton.bezelColor = NSColor.systemRedColor;
    self.stopButton.toolTip = @"立即终止选中的应用，可能丢失未保存的更改";
    self.fullButton = [NSButton buttonWithTitle:@"打开完整窗口" target:self.owner action:@selector(showMainWindow:)];
    self.fullButton.bezelStyle = NSBezelStyleRounded;
    for (NSView *v in @[mark, title, self.count, gear, self.scope, scroll, self.notice, self.stopButton, self.fullButton]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:v];
    }
    [NSLayoutConstraint activateConstraints:@[
        [mark.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:13],
        [mark.topAnchor constraintEqualToAnchor:root.topAnchor constant:13],
        [mark.widthAnchor constraintEqualToConstant:34], [mark.heightAnchor constraintEqualToConstant:34],
        [title.leadingAnchor constraintEqualToAnchor:mark.trailingAnchor constant:7],
        [title.centerYAnchor constraintEqualToAnchor:mark.centerYAnchor],
        [gear.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-14],
        [gear.centerYAnchor constraintEqualToAnchor:mark.centerYAnchor],
        [self.scope.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:16],
        [self.scope.topAnchor constraintEqualToAnchor:mark.bottomAnchor constant:9],
        [self.count.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-17],
        [self.count.centerYAnchor constraintEqualToAnchor:self.scope.centerYAnchor],
        [scroll.topAnchor constraintEqualToAnchor:self.scope.bottomAnchor constant:9],
        [scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:13],
        [scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-13],
        [scroll.bottomAnchor constraintEqualToAnchor:self.notice.topAnchor constant:-9],
        [self.notice.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:16],
        [self.notice.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-16],
        [self.notice.bottomAnchor constraintEqualToAnchor:self.fullButton.topAnchor constant:-7],
        [self.fullButton.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:14],
        [self.fullButton.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-12],
        [self.stopButton.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-14],
        [self.stopButton.centerYAnchor constraintEqualToAnchor:self.fullButton.centerYAnchor]
    ]];
    self.table.sortDescriptors = @[self.table.tableColumns[1].sortDescriptorPrototype];
    self.preferredContentSize = root.frame.size;
}
- (NSRunningApplication *)selectedApp {
    NSInteger row = self.table.selectedRow;
    return row >= 0 && row < (NSInteger)self.apps.count ? self.apps[row] : nil;
}
- (void)startDisplaying {
    (void)self.view;
    [self stopDisplaying];
    [self.table deselectAll:nil];
    self.tracksTermination = NO;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh:) name:TaskMonitorDidUpdate object:self.monitor];
    [self refresh:nil];
}
- (void)stopDisplaying {
    [NSNotificationCenter.defaultCenter removeObserver:self name:TaskMonitorDidUpdate object:self.monitor];
}
- (void)scopeChanged:(id)sender {
    self.tracksTermination = NO;
    [self refresh:nil];
}
- (void)refresh:(id)sender {
    NSSortDescriptor *sort = self.table.sortDescriptors.firstObject;
    NSArray *list = [self.monitor runningAppsWithPolicy:self.scope.selectedSegment == 0 ? NSApplicationActivationPolicyRegular : NSApplicationActivationPolicyAccessory];
    NSArray *sorted = [list sortedArrayUsingComparator:^NSComparisonResult(NSRunningApplication *a, NSRunningApplication *b) {
        return [self.monitor compareApp:a withApp:b sort:sort];
    }];
    if (![sorted isEqualToArray:self.apps]) {
        NSRunningApplication *selected = [self selectedApp];
        self.reloading = YES;
        [self.table deselectAll:nil];
        self.apps = sorted;
        [self.table reloadData];
        NSUInteger row = selected ? [sorted indexOfObject:selected] : NSNotFound;
        if (row != NSNotFound) [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
        self.reloading = NO;
    } else {
        NSRange rows = [self.table rowsInRect:self.table.visibleRect];
        if (rows.length && rows.location != NSNotFound) {
            for (NSUInteger row = rows.location; row < MIN(NSMaxRange(rows), self.apps.count); row++) {
                AppUsage *usage = [self.monitor usageForApp:self.apps[row]];
                for (NSInteger col = 0; col < self.table.numberOfColumns; col++) {
                    NSTableColumn *column = self.table.tableColumns[col];
                    if ([column.identifier isEqual:@"name"]) continue;
                    NSTableCellView *cell = [self.table viewAtColumn:col row:row makeIfNecessary:NO];
                    if (cell) TaskUpdateUsageCell(cell, column, usage);
                }
            }
        }
    }
    self.count.stringValue = [NSString stringWithFormat:@"%lu 个应用", self.apps.count];
    [self updateActions];
}
- (void)updateActions {
    NSRunningApplication *app = [self selectedApp];
    self.stopButton.enabled = [self.monitor canStopApp:app];
    if (self.monitor.pending) self.notice.stringValue = [NSString stringWithFormat:@"正在终止“%@”…", TaskAppName(self.monitor.pending)];
    else if (self.tracksTermination && self.monitor.feedback.length) self.notice.stringValue = self.monitor.feedback;
    else if ([app isEqual:NSRunningApplication.currentApplication]) self.notice.stringValue = @"按 ⌘Q 退出任务管理器";
    else if (app) self.notice.stringValue = [NSString stringWithFormat:@"%@ · PID %d · 强制终止可能丢失未保存的更改", TaskAppName(app), app.processIdentifier];
    else self.notice.stringValue = self.apps.count ? @"选择要查看或终止的应用" : @"当前类别没有运行中的应用";
    self.notice.toolTip = self.notice.stringValue;
}
- (void)stopSelected:(id)sender {
    NSRunningApplication *target = [self selectedApp];
    if (![self.monitor canStopApp:target]) return;
    self.tracksTermination = YES;
    [self.monitor stopApp:target];
}
- (void)tableViewSelectionDidChange:(NSNotification *)note {
    if (!self.reloading) { self.tracksTermination = NO; [self updateActions]; }
}
- (void)tableView:(NSTableView *)table sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)old {
    [self refresh:nil];
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return self.apps.count; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSString *key = column.identifier;
    BOOL name = [key isEqual:@"name"];
    NSTableCellView *cell = [table makeViewWithIdentifier:key owner:nil];
    if (!cell) {
        cell = [NSTableCellView new];
        cell.identifier = key;
        NSTextField *label = SmallLabel(@"", 12, name ? NSFontWeightMedium : NSFontWeightRegular, NSColor.labelColor);
        if (!name) label.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        [cell addSubview:label];
        cell.textField = label;
        [label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:name ? 32 : 4].active = YES;
        [label.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-3].active = YES;
        [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor].active = YES;
        if (name) {
            NSImageView *icon = [NSImageView new];
            icon.translatesAutoresizingMaskIntoConstraints = NO;
            [cell addSubview:icon];
            cell.imageView = icon;
            [icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:6].active = YES;
            [icon.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor].active = YES;
            [icon.widthAnchor constraintEqualToConstant:20].active = YES;
            [icon.heightAnchor constraintEqualToConstant:20].active = YES;
        }
    }
    NSRunningApplication *app = self.apps[row];
    if (name) {
        cell.imageView.image = app.icon;
        cell.textField.stringValue = TaskAppName(app);
        cell.toolTip = [NSString stringWithFormat:@"%@ · PID %d", TaskAppName(app), app.processIdentifier];
    } else {
        TaskUpdateUsageCell(cell, column, [self.monitor usageForApp:app]);
    }
    return cell;
}
@end

@interface QuickWindow : NSPanel
@property(copy) void (^dismiss)(void);
@end
@implementation QuickWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (void)cancelOperation:(id)sender { if (self.dismiss) self.dismiss(); }
@end

@interface MenuBarController ()
#if HAS_STATUS_ITEM_SESSIONS
<NSStatusItemExpandedInterfaceDelegate>
#endif
@property TaskWindow *monitor;
@property NSUserDefaults *defaults;
@property NSStatusItem *statusItem;
@property QuickWindow *quickWindow;
@property QuickPanel *panel;
@property id localMouseMonitor;
@property id globalMouseMonitor;
@property NSWindow *settings;
@property NSButton *showCheckbox;
@end

@implementation MenuBarController
- (instancetype)initWithMonitor:(TaskWindow *)monitor defaults:(NSUserDefaults *)defaults {
    if (!(self = [super init])) return nil;
    self.monitor = monitor;
    self.defaults = defaults;
    [defaults registerDefaults:@{ShowMenuBarItem:@YES}];
    [self applyPreference];
    return self;
}
- (BOOL)enabled { return self.statusItem != nil; }
- (void)applyPreference {
    BOOL show = [self.defaults boolForKey:ShowMenuBarItem];
    self.showCheckbox.state = show ? NSControlStateValueOn : NSControlStateValueOff;
    if (show == self.enabled) return;
    if (show) {
        self.statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        NSStatusBarButton *button = self.statusItem.button;
        button.image = TaskMenuMark();
        button.toolTip = @"任务管理器";
        button.accessibilityLabel = @"任务管理器简洁面板";
        button.target = self;
        button.action = @selector(togglePanel:);
#if HAS_STATUS_ITEM_SESSIONS
        if (@available(macOS 27.0, *)) self.statusItem.expandedInterfaceDelegate = self;
#endif
    } else {
        [self dismissPanel];
        [NSStatusBar.systemStatusBar removeStatusItem:self.statusItem];
        self.statusItem = nil;
    }
}
- (void)togglePanel:(id)sender {
#if HAS_STATUS_ITEM_SESSIONS
    if (@available(macOS 27.0, *)) {
        if (self.statusItem.expandedInterfaceSession) return;
    }
#endif
    if (self.quickWindow.visible) [self dismissPanel]; else [self presentPanel];
}
#if HAS_STATUS_ITEM_SESSIONS
- (void)statusItem:(NSStatusItem *)item didBeginExpandedInterfaceSession:(NSStatusItemExpandedInterfaceSession *)session API_AVAILABLE(macos(27.0)) {
    [self presentPanel];
}
- (void)statusItemDidEndExpandedInterfaceSession:(NSStatusItem *)item animated:(BOOL)animated API_AVAILABLE(macos(27.0)) {
    [self dismissPanel];
}
#endif
- (void)presentPanel {
    if (!self.enabled) return;
    if (!self.quickWindow) {
        self.panel = [QuickPanel new];
        self.panel.owner = self;
        self.panel.monitor = self.monitor;
        self.quickWindow = [[QuickWindow alloc] initWithContentRect:self.panel.view.bounds
            styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:NO];
        self.quickWindow.releasedWhenClosed = NO;
        self.quickWindow.hidesOnDeactivate = NO;
        self.quickWindow.opaque = NO;
        self.quickWindow.backgroundColor = NSColor.clearColor;
        self.quickWindow.hasShadow = YES;
        self.quickWindow.level = NSPopUpMenuWindowLevel;
        self.quickWindow.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace|NSWindowCollectionBehaviorFullScreenAuxiliary|NSWindowCollectionBehaviorTransient;
        self.quickWindow.accessibilityLabel = @"任务管理器简洁面板";
        NSVisualEffectView *surface = [[NSVisualEffectView alloc] initWithFrame:self.panel.view.bounds];
        surface.material = NSVisualEffectMaterialPopover;
        surface.state = NSVisualEffectStateActive;
        surface.wantsLayer = YES;
        surface.layer.cornerRadius = 13;
        surface.layer.masksToBounds = YES;
        self.quickWindow.contentView = surface;
        self.panel.view.frame = surface.bounds;
        self.panel.view.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
        [surface addSubview:self.panel.view];
        __weak MenuBarController *weakSelf = self;
        self.quickWindow.dismiss = ^{ [weakSelf dismissPanel]; };
    }
    if (self.quickWindow.visible) return;
    NSStatusBarButton *button = self.statusItem.button;
    NSRect anchor = [button.window convertRectToScreen:[button convertRect:button.bounds toView:nil]];
    NSScreen *screen = button.window.screen ?: NSScreen.mainScreen;
    NSRect usable = NSInsetRect(screen.visibleFrame, 4, 4);
    NSSize size = self.quickWindow.frame.size;
    CGFloat left = MIN(MAX(NSMidX(anchor) - size.width/2, NSMinX(usable)), NSMaxX(usable) - size.width);
    CGFloat top = MIN(NSMinY(anchor) - 3, NSMaxY(usable));
    [self.quickWindow setFrameTopLeftPoint:NSMakePoint(left, MAX(top, NSMinY(usable) + size.height))];
    [self.panel startDisplaying];
    [self.quickWindow makeKeyAndOrderFront:nil];
    __weak MenuBarController *weakSelf = self;
    NSEventMask clicks = NSEventMaskLeftMouseDown|NSEventMaskRightMouseDown|NSEventMaskOtherMouseDown;
    self.localMouseMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:clicks handler:^NSEvent *(NSEvent *event) {
        MenuBarController *owner = weakSelf;
        if (event.window != owner.quickWindow && event.window != owner.statusItem.button.window) [owner dismissPanel];
        return event;
    }];
    self.globalMouseMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:clicks handler:^(NSEvent *event) {
        MenuBarController *owner = weakSelf;
        NSStatusBarButton *icon = owner.statusItem.button;
        NSRect iconFrame = [icon.window convertRectToScreen:[icon convertRect:icon.bounds toView:nil]];
        if (!NSPointInRect(NSEvent.mouseLocation, iconFrame)) [owner dismissPanel];
    }];
}
- (void)dismissPanel {
    if (self.localMouseMonitor) { [NSEvent removeMonitor:self.localMouseMonitor]; self.localMouseMonitor = nil; }
    if (self.globalMouseMonitor) { [NSEvent removeMonitor:self.globalMouseMonitor]; self.globalMouseMonitor = nil; }
    [self.panel stopDisplaying];
    [self.quickWindow orderOut:nil];
#if HAS_STATUS_ITEM_SESSIONS
    if (@available(macOS 27.0, *)) [self.statusItem.expandedInterfaceSession cancel];
#endif
}
- (void)showMainWindow:(id)sender {
    [self dismissPanel];
    NSWindow *window = self.monitor.window;
    if (window.miniaturized) [window deminiaturize:nil];
    [self.monitor showWindow:sender];
    [window makeKeyAndOrderFront:sender];
    [NSApp activateIgnoringOtherApps:YES];
}
- (void)showSettings:(id)sender {
    [self dismissPanel];
    if (!self.settings) {
        self.settings = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 365, 102) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        self.settings.title = @"任务管理器设置";
        self.settings.releasedWhenClosed = NO;
        [self.settings center];
        NSView *content = self.settings.contentView;
        self.showCheckbox = [NSButton checkboxWithTitle:@"在菜单栏显示任务管理器" target:self action:@selector(changePreference:)];
        self.showCheckbox.state = self.enabled ? NSControlStateValueOn : NSControlStateValueOff;
        NSTextField *hint = SmallLabel(@"关闭主窗口后，仍可点菜单栏图标查看应用占用。", 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
        for (NSView *v in @[self.showCheckbox, hint]) {
            v.translatesAutoresizingMaskIntoConstraints = NO;
            [content addSubview:v];
        }
        [NSLayoutConstraint activateConstraints:@[
            [self.showCheckbox.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:24],
            [self.showCheckbox.topAnchor constraintEqualToAnchor:content.topAnchor constant:24],
            [hint.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:44],
            [hint.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-14],
            [hint.topAnchor constraintEqualToAnchor:self.showCheckbox.bottomAnchor constant:5]
        ]];
    }
    [self.settings makeKeyAndOrderFront:sender];
    [NSApp activateIgnoringOtherApps:YES];
}
- (void)changePreference:(NSButton *)sender {
    [self.defaults setBool:sender.state == NSControlStateValueOn forKey:ShowMenuBarItem];
    [self applyPreference];
}
- (void)dealloc {
    [self dismissPanel];
    if (_statusItem) [NSStatusBar.systemStatusBar removeStatusItem:_statusItem];
}
@end
