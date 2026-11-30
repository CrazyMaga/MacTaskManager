#import "TaskWindow.h"
#import "AppUsage.h"
#import "Mark.h"
#import "UsageCharts.h"

NSNotificationName const TaskMonitorDidUpdate = @"TaskMonitorDidUpdate";

static NSTextField *Label(NSString *text, NSFont *font, NSColor *color) {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = font;
    label.textColor = color;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.maximumNumberOfLines = 1;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return label;
}

static NSColor *Tint(void) {
    return [NSColor colorWithName:@"TaskGreen" dynamicProvider:^NSColor *(NSAppearance *appearance) {
        BOOL dark = [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] isEqual:NSAppearanceNameDarkAqua];
        return dark ? [NSColor colorWithSRGBRed:0.48 green:0.87 blue:0.70 alpha:1] :
                      [NSColor colorWithSRGBRed:0.12 green:0.46 blue:0.34 alpha:1];
    }];
}

static NSStackView *Stack(NSArray<NSView *> *views, BOOL vertical, CGFloat spacing) {
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.orientation = vertical ? NSUserInterfaceLayoutOrientationVertical : NSUserInterfaceLayoutOrientationHorizontal;
    stack.alignment = vertical ? NSLayoutAttributeLeading : NSLayoutAttributeCenterY;
    stack.spacing = spacing;
    stack.detachesHiddenViews = NO;
    for (NSView *view in views) [stack setVisibilityPriority:NSStackViewVisibilityPriorityMustHold forView:view];
    return stack;
}

@interface TaskCell : NSTableCellView
@property NSTextField *detail;
@end
@implementation TaskCell
@end

@interface TaskRow : NSTableRowView
@end
@implementation TaskRow
- (void)drawSelectionInRect:(NSRect)dirtyRect {
    NSRect rect = NSInsetRect(self.bounds, 3, 2);
    [[Tint() colorWithAlphaComponent:0.14] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:7 yRadius:7] fill];
    [Tint() setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(rect)+2, NSMidY(rect)-8, 3, 16) xRadius:1.5 yRadius:1.5] fill];
}
- (NSBackgroundStyle)interiorBackgroundStyle { return NSBackgroundStyleNormal; }
@end

@interface TaskWindow ()
@property NSTableView *table;
@property NSSearchField *search;
@property NSSegmentedControl *scope;
@property NSTextField *countLabel;
@property NSTextField *notice;
@property NSTextField *emptyLabel;
@property NSButton *stopButton;
@property NSArray<NSRunningApplication *> *apps;
@property NSArray<NSRunningApplication *> *visibleApps;
@property NSRunningApplication *pending;
@property NSTimer *refreshTimer;
@property NSTimer *completionTimer;
@property NSTimeInterval deadline;
@property NSString *feedback;
@property BOOL updating;
@property NSDateFormatter *timeFormatter;
@property NSDateFormatter *dateFormatter;
@property UsageSampler *sampler;
@property NSDictionary<NSNumber *, AppUsage *> *usageByPID;
@property NSArray<NSRunningApplication *> *regularApps;
@property NSArray<NSRunningApplication *> *backgroundApps;
@property BOOL mainNeedsRefresh;
@property NSArray<NSString *> *lastSortNames;
@property BOOL sampling;
@property UsageCharts *charts;
@end

@implementation TaskWindow
- (instancetype)init {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 948, 690)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    if (!(self = [super initWithWindow:window])) return nil;
    window.title = @"任务管理器";
    window.titlebarAppearsTransparent = YES;
    window.contentMinSize = NSMakeSize(802, 530);
    window.releasedWhenClosed = NO;
    [window center];
    [window setFrameAutosaveName:@"TaskManagerMain"];
    self.timeFormatter = [NSDateFormatter new];
    self.timeFormatter.dateFormat = @"HH:mm";
    self.dateFormatter = [NSDateFormatter new];
    self.dateFormatter.dateFormat = @"MM-dd  HH:mm";
    self.sampler = [UsageSampler new];
    [self buildInterface];
    self.mainNeedsRefresh = YES;
    [self sampleResources];
    NSNotificationCenter *uiEvents = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in @[NSWindowDidChangeOcclusionStateNotification, NSWindowDidDeminiaturizeNotification])
        [uiEvents addObserver:self selector:@selector(restorePresentation:) name:name object:window];
    [uiEvents addObserver:self selector:@selector(restorePresentation:) name:NSApplicationDidUnhideNotification object:NSApp];
    NSNotificationCenter *events = NSWorkspace.sharedWorkspace.notificationCenter;
    for (NSNotificationName name in @[NSWorkspaceDidLaunchApplicationNotification, NSWorkspaceDidTerminateApplicationNotification, NSWorkspaceDidWakeNotification])
        [events addObserver:self selector:@selector(workspaceChanged:) name:name object:nil];
    __weak TaskWindow *weakSelf = self;
    self.refreshTimer = [NSTimer timerWithTimeInterval:2 repeats:YES block:^(NSTimer *timer) {
        [weakSelf sampleResources];
    }];
    self.refreshTimer.tolerance = 0.35;
    [NSRunLoop.mainRunLoop addTimer:self.refreshTimer forMode:NSRunLoopCommonModes];
    return self;
}

- (void)buildInterface {
    NSView *root = self.window.contentView;
    NSImageView *mark = [NSImageView imageViewWithImage:TaskMark(52)];
    [mark.widthAnchor constraintEqualToConstant:52].active = YES;
    [mark.heightAnchor constraintEqualToConstant:52].active = YES;
    NSTextField *title = Label(@"运行中的应用", [NSFont systemFontOfSize:25 weight:NSFontWeightBold], NSColor.labelColor);
    self.countLabel = Label(@"", [NSFont systemFontOfSize:12], NSColor.secondaryLabelColor);
    NSStackView *heading = Stack(@[mark, Stack(@[title, self.countLabel], YES, 3)], NO, 12);
    NSImageView *liveDot = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"circle.fill" accessibilityDescription:nil]];
    liveDot.contentTintColor = Tint();
    [liveDot.widthAnchor constraintEqualToConstant:7].active = YES;
    [liveDot.heightAnchor constraintEqualToConstant:7].active = YES;
    NSStackView *live = Stack(@[liveDot, Label(@"实时更新", [NSFont systemFontOfSize:11 weight:NSFontWeightMedium], Tint())], NO, 6);
    NSButton *settings = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:@"设置"]
                                            target:NSApp.delegate action:@selector(showSettings:)];
    settings.bezelStyle = NSBezelStyleAccessoryBarAction;
    settings.toolTip = @"设置（⌘,）";
    self.scope = [NSSegmentedControl segmentedControlWithLabels:@[@"常规应用", @"后台应用"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(scopeChanged:)];
    self.scope.selectedSegment = 0;
    self.scope.segmentStyle = NSSegmentStyleRounded;
    [self.scope setWidth:82 forSegment:0];
    [self.scope setWidth:82 forSegment:1];
    self.scope.accessibilityLabel = @"应用类别";
    self.search = [NSSearchField new];
    self.search.delegate = self;
    self.search.placeholderString = @"搜索应用名称或 PID";
    self.search.accessibilityLabel = @"搜索应用名称或进程 ID";
    [self.search.widthAnchor constraintEqualToConstant:213].active = YES;

    self.table = [NSTableView new];
    self.table.style = NSTableViewStylePlain;
    self.table.delegate = self;
    self.table.dataSource = self;
    self.table.rowHeight = 50;
    self.table.intercellSpacing = NSMakeSize(0, 1);
    self.table.usesAlternatingRowBackgroundColors = NO;
    self.table.allowsColumnReordering = NO;
    self.table.allowsColumnResizing = NO;
    self.table.allowsMultipleSelection = NO;
    self.table.allowsEmptySelection = YES;
    self.table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    self.table.accessibilityLabel = @"运行中的应用列表";
    NSArray *ids = @[@"name", @"cpu", @"memory", @"read", @"write", @"launch", @"pid"];
    NSArray *titles = @[@"应用名称", TaskCPUColumnTitle, @"内存", @"磁盘读取", @"磁盘写入", @"启动时间", @"进程 ID"];
    NSArray *widths = @[@330, @88, @90, @100, @100, @108, @70];
    NSArray *hints = @[@"按应用名称排序", TaskCPUColumnHelp,
                       @"应用及子进程的物理内存占用", @"采样间隔内的平均磁盘读取速度",
                       @"采样间隔内的平均磁盘写入速度", @"主进程的启动时间", @"主进程的进程 ID"];
    for (NSUInteger i = 0; i < ids.count; ++i) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:ids[i]];
        column.title = titles[i];
        column.editable = NO;
        column.width = [widths[i] doubleValue];
        column.minWidth = i == 0 ? 165 : column.width;
        column.resizingMask = i == 0 ? NSTableColumnAutoresizingMask : NSTableColumnNoResizing;
        column.headerToolTip = hints[i];
        column.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:ids[i] ascending:i == 0 || i == 6];
        [self.table addTableColumn:column];
    }
    NSScrollView *scroll = [NSScrollView new];
    scroll.documentView = self.table;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    scroll.backgroundColor = NSColor.controlBackgroundColor;
    NSBox *card = [NSBox new];
    card.boxType = NSBoxCustom;
    card.titlePosition = NSNoTitle;
    card.borderWidth = 1;
    card.cornerRadius = 11;
    card.fillColor = NSColor.controlBackgroundColor;
    card.borderColor = NSColor.separatorColor;
    card.contentViewMargins = NSMakeSize(7, 5);
    NSView *inside = card.contentView;
    [inside addSubview:scroll];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:inside.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:inside.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:inside.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:inside.bottomAnchor]
    ]];
    self.emptyLabel = Label(@"", [NSFont systemFontOfSize:14 weight:NSFontWeightMedium], NSColor.secondaryLabelColor);
    [inside addSubview:self.emptyLabel];
    self.emptyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.emptyLabel.centerXAnchor constraintEqualToAnchor:inside.centerXAnchor].active = YES;
    [self.emptyLabel.centerYAnchor constraintEqualToAnchor:inside.centerYAnchor].active = YES;

    self.notice = Label(@"", [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], NSColor.labelColor);
    NSTextField *warning = Label(@"强制终止可能会丢失未保存的更改。", [NSFont systemFontOfSize:11], NSColor.secondaryLabelColor);
    NSStackView *status = Stack(@[self.notice, warning], YES, 4);
    self.stopButton = [NSButton buttonWithTitle:@"强制终止" target:self action:@selector(stopSelected:)];
    self.stopButton.bezelStyle = NSBezelStyleRounded;
    self.stopButton.controlSize = NSControlSizeLarge;
    self.stopButton.bezelColor = NSColor.systemRedColor;
    self.stopButton.image = [NSImage imageWithSystemSymbolName:@"stop.fill" accessibilityDescription:nil];
    self.stopButton.imagePosition = NSImageLeading;
    self.stopButton.accessibilityHelp = @"立即强制终止列表中选中的应用";
    [self.stopButton.widthAnchor constraintGreaterThanOrEqualToConstant:116].active = YES;

    self.charts = [[UsageCharts alloc] initWithFrame:NSZeroRect];
    for (NSView *section in @[heading, live, settings, self.scope, self.search, self.charts, card, status, self.stopButton]) {
        section.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:section];
    }
    [NSLayoutConstraint activateConstraints:@[
        [heading.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:22],
        [heading.topAnchor constraintEqualToAnchor:root.topAnchor constant:10],
        [settings.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-23],
        [settings.centerYAnchor constraintEqualToAnchor:heading.centerYAnchor],
        [live.trailingAnchor constraintEqualToAnchor:settings.leadingAnchor constant:-12],
        [live.centerYAnchor constraintEqualToAnchor:heading.centerYAnchor],
        [self.scope.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:24],
        [self.scope.topAnchor constraintEqualToAnchor:heading.bottomAnchor constant:21],
        [self.search.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-24],
        [self.search.centerYAnchor constraintEqualToAnchor:self.scope.centerYAnchor],
        [card.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:22],
        [card.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-22],
        [self.charts.topAnchor constraintEqualToAnchor:self.scope.bottomAnchor constant:13],
        [self.charts.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [self.charts.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [self.charts.heightAnchor constraintEqualToConstant:148],
        [card.topAnchor constraintEqualToAnchor:self.charts.bottomAnchor constant:12],
        [card.bottomAnchor constraintEqualToAnchor:status.topAnchor constant:-17],
        [status.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:26],
        [status.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-20],
        [status.trailingAnchor constraintLessThanOrEqualToAnchor:self.stopButton.leadingAnchor constant:-15],
        [self.stopButton.centerYAnchor constraintEqualToAnchor:status.centerYAnchor],
        [self.stopButton.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-23]
    ]];
    self.window.initialFirstResponder = self.table;
    self.table.sortDescriptors = @[self.table.tableColumns.firstObject.sortDescriptorPrototype];
}

- (NSRunningApplication *)selection {
    NSInteger row = self.table.selectedRow;
    return row >= 0 && row < (NSInteger)self.visibleApps.count ? self.visibleApps[row] : nil;
}

- (void)workspaceChanged:(NSNotification *)notification { [self refresh]; }
- (void)focusSearch:(id)sender { [self.window makeFirstResponder:self.search]; [self.search selectText:sender]; }
- (void)controlTextDidChange:(NSNotification *)notification { self.feedback = nil; [self filter]; }
- (void)scopeChanged:(id)sender { self.feedback = nil; [self refresh]; }

- (void)sampleResources {
    if (self.sampling) return;
    self.sampling = YES;
    [self readInventory];
    NSArray *apps = [self.regularApps arrayByAddingObjectsFromArray:self.backgroundApps];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSDictionary *usage;
        @autoreleasepool { usage = [self.sampler sample:apps]; }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.sampling = NO;
            self.usageByPID = usage;
            self.charts.defersUpdates = YES;
            [self.charts record:usage atTime:NSDate.timeIntervalSinceReferenceDate];
            [self refreshPresentation];
        });
    });
}

- (AppUsage *)usageForApp:(NSRunningApplication *)app {
    AppUsage *usage = self.usageByPID[@(app.processIdentifier)];
    return [usage.app isEqual:app] ? usage : nil;
}

- (void)tableView:(NSTableView *)table sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)oldDescriptors {
    [self filter];
}

- (NSComparisonResult)compareApp:(NSRunningApplication *)a withApp:(NSRunningApplication *)b sort:(NSSortDescriptor *)sort {
    NSString *key = sort.key ?: @"name";
    NSComparisonResult order;
    if ([key isEqual:@"name"]) order = [TaskAppName(a) localizedStandardCompare:TaskAppName(b)];
    else {
        id left, right;
        if ([key isEqual:@"pid"]) { left = @(a.processIdentifier); right = @(b.processIdentifier); }
        else if ([key isEqual:@"launch"]) { left = TaskAppLaunchDate(a); right = TaskAppLaunchDate(b); }
        else { left = [[self usageForApp:a] valueForColumn:key]; right = [[self usageForApp:b] valueForColumn:key]; }
        // Unavailable values always follow measured values, in both sort directions.
        if ((left == nil) != (right == nil)) return left ? NSOrderedAscending : NSOrderedDescending;
        order = left ? [left compare:right] : NSOrderedSame;
    }
    if (order != NSOrderedSame) return !sort || sort.ascending ? order : -order;
    order = [TaskAppName(a) localizedStandardCompare:TaskAppName(b)];
    return order != NSOrderedSame ? order : [@(a.processIdentifier) compare:@(b.processIdentifier)];
}

- (void)readInventory {
    NSMutableArray *regular = [NSMutableArray array], *background = [NSMutableArray array];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (app.terminated || app.processIdentifier <= 0) continue;
        NSApplicationActivationPolicy policy = app.activationPolicy;
        if (policy == NSApplicationActivationPolicyRegular) [regular addObject:app];
        else if (policy == NSApplicationActivationPolicyAccessory && [app.bundleURL.pathExtension.lowercaseString isEqual:@"app"])
            [background addObject:app];
    }
    self.regularApps = regular;
    self.backgroundApps = background;
}
- (NSArray<NSRunningApplication *> *)runningAppsWithPolicy:(NSApplicationActivationPolicy)wanted {
    if (wanted == NSApplicationActivationPolicyRegular) return self.regularApps;
    return wanted == NSApplicationActivationPolicyAccessory ? self.backgroundApps : @[];
}
- (BOOL)mainIsDisplayed {
    return self.window.visible && !self.window.miniaturized && !NSApp.hidden;
}
- (void)refreshPresentation {
    if (![self mainIsDisplayed]) {
        self.mainNeedsRefresh = YES;
        self.charts.defersUpdates = YES;
        [NSNotificationCenter.defaultCenter postNotificationName:TaskMonitorDidUpdate object:self];
        return;
    }
    NSArray *apps = self.scope.selectedSegment == 0 ? self.regularApps : self.backgroundApps;
    NSString *key = self.table.sortDescriptors.firstObject.key ?: @"name";
    BOOL unfiltered = !self.search.stringValue.length;
    NSMutableArray *names = nil;
    if (unfiltered && [key isEqual:@"name"]) {
        names = [NSMutableArray arrayWithCapacity:apps.count];
        for (NSRunningApplication *app in apps) [names addObject:TaskAppName(app)];
    }
    BOOL stableOrder = unfiltered && ([key isEqual:@"pid"] || (names && [names isEqualToArray:self.lastSortNames]));
    BOOL needsFilter = self.mainNeedsRefresh || !stableOrder || ![apps isEqualToArray:self.apps];
    self.mainNeedsRefresh = NO;
    self.lastSortNames = names;
    self.apps = apps;
    NSArray *oldRows = self.visibleApps;
    if (needsFilter) [self filter];
    else [NSNotificationCenter.defaultCenter postNotificationName:TaskMonitorDidUpdate object:self];
    self.charts.defersUpdates = NO;
    if (oldRows == self.visibleApps) [self updateVisibleReadings];
}
- (void)restorePresentation:(NSNotification *)note {
    if (self.mainNeedsRefresh && [self mainIsDisplayed]) [self refreshPresentation];
}
- (void)showWindow:(id)sender {
    [super showWindow:sender];
    [self restorePresentation:nil];
}
- (void)refresh {
    self.mainNeedsRefresh = YES;
    [self readInventory];
    [self refreshPresentation];
    [self checkTermination];
}

- (void)filter {
    NSString *query = [self.search.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableArray *matches = [NSMutableArray array];
    for (NSRunningApplication *app in self.apps) {
        if (!query.length || [TaskAppName(app) localizedCaseInsensitiveContainsString:query] ||
            [app.bundleIdentifier localizedCaseInsensitiveContainsString:query] ||
            [@(app.processIdentifier).stringValue containsString:query]) [matches addObject:app];
    }
    NSSortDescriptor *sort = self.table.sortDescriptors.firstObject;
    [matches sortUsingComparator:^NSComparisonResult(NSRunningApplication *a, NSRunningApplication *b) {
        return [self compareApp:a withApp:b sort:sort];
    }];
    if (![self.visibleApps isEqualToArray:matches]) {
        NSRunningApplication *selected = [self selection];
        self.updating = YES;
        self.visibleApps = matches;
        [self.table deselectAll:nil];
        [self.table reloadData];
        NSUInteger restored = selected ? [matches indexOfObject:selected] : NSNotFound;
        if (restored != NSNotFound)
            [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:restored] byExtendingSelection:NO];
        self.updating = NO;
    }
    NSString *kind = self.scope.selectedSegment == 0 ? @"常规应用" : @"后台应用";
    NSString *count = query.length ?
        [NSString stringWithFormat:@"匹配 %lu 个，共 %lu 个%@", (unsigned long)matches.count, (unsigned long)self.apps.count, kind] :
        [NSString stringWithFormat:@"%lu 个%@正在运行", (unsigned long)self.apps.count, kind];
    count = [count stringByAppendingString:@"  ·  占用含子进程"];
    if (![self.countLabel.stringValue isEqual:count]) self.countLabel.stringValue = count;
    self.countLabel.toolTip = @"约每 2 秒更新一次。按进程树统计可读取的进程，独立运行的共享服务无法归属。";
    self.emptyLabel.stringValue = query.length ? @"没有找到匹配的应用" : [@"当前没有" stringByAppendingString:kind];
    self.emptyLabel.hidden = matches.count > 0;
    [self updateActions];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (self.updating) return;
    self.feedback = nil;
    [self updateActions];
}

- (void)updateActions {
    NSRunningApplication *target = [self selection];
    [self.charts showApps:self.visibleApps selection:target];
    BOOL isSelf = [target isEqual:NSRunningApplication.currentApplication];
    self.stopButton.enabled = [self canStopApp:target];
    if (self.pending) self.notice.stringValue = [NSString stringWithFormat:@"正在终止“%@”…", TaskAppName(self.pending)];
    else if (self.feedback) self.notice.stringValue = self.feedback;
    else if (isSelf) self.notice.stringValue = @"按 ⌘Q 退出任务管理器";
    else if (target) self.notice.stringValue = [NSString stringWithFormat:@"已选中“%@”", TaskAppName(target)];
    else self.notice.stringValue = @"选择要终止的应用";
    self.notice.toolTip = self.notice.stringValue;
    [NSNotificationCenter.defaultCenter postNotificationName:TaskMonitorDidUpdate object:self];
}

- (void)stopSelected:(id)sender {
    [self stopApp:[self selection]];
}

- (BOOL)canStopApp:(NSRunningApplication *)target {
    return target && !target.terminated && !self.pending && ![target isEqual:NSRunningApplication.currentApplication];
}

- (void)stopApp:(NSRunningApplication *)target {
    if (!target || self.pending || [target isEqual:NSRunningApplication.currentApplication]) return;
    if (target.terminated || ![target isEqual:[NSRunningApplication runningApplicationWithProcessIdentifier:target.processIdentifier]]) {
        self.feedback = @"所选应用已退出";
        [self refresh];
        return;
    }
    self.pending = target;
    self.deadline = NSProcessInfo.processInfo.systemUptime + 6;
    [self updateActions];
    if (![target forceTerminate]) {
        BOOL exited = target.terminated;
        self.pending = nil;
        self.feedback = [NSString stringWithFormat:exited ? @"“%@”已退出" : @"系统未能终止“%@”", TaskAppName(target)];
        [self refresh];
        return;
    }
    __weak TaskWindow *weakSelf = self;
    self.completionTimer = [NSTimer timerWithTimeInterval:0.15 repeats:YES block:^(NSTimer *timer) { [weakSelf checkTermination]; }];
    [NSRunLoop.mainRunLoop addTimer:self.completionTimer forMode:NSRunLoopCommonModes];
    [self checkTermination];
}

- (void)checkTermination {
    if (!self.pending) return;
    BOOL exited = self.pending.terminated;
    if (!exited && NSProcessInfo.processInfo.systemUptime < self.deadline) return;
    NSString *name = TaskAppName(self.pending);
    self.pending = nil;
    [self.completionTimer invalidate];
    self.completionTimer = nil;
    self.feedback = [NSString stringWithFormat:exited ? @"“%@”已退出" : @"“%@”仍在运行，可以重试", name];
    [self refresh];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return self.visibleApps.count; }
- (NSTableRowView *)tableView:(NSTableView *)table rowViewForRow:(NSInteger)row {
    TaskRow *view = [table makeViewWithIdentifier:@"row" owner:nil];
    if (!view) { view = [TaskRow new]; view.identifier = @"row"; }
    return view;
}

- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSString *key = column.identifier;
    BOOL nameColumn = [key isEqual:@"name"];
    TaskCell *cell = [table makeViewWithIdentifier:key owner:nil];
    if (!cell) {
        cell = [TaskCell new];
        cell.identifier = key;
        NSView *content;
        if (nameColumn) {
            NSImageView *icon = [NSImageView new];
            icon.imageScaling = NSImageScaleProportionallyUpOrDown;
            [icon.widthAnchor constraintEqualToConstant:32].active = YES;
            [icon.heightAnchor constraintEqualToConstant:32].active = YES;
            cell.imageView = icon;
            NSTextField *name = Label(@"", [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], NSColor.labelColor);
            cell.textField = name;
            cell.detail = Label(@"", [NSFont systemFontOfSize:11], NSColor.secondaryLabelColor);
            content = Stack(@[icon, Stack(@[name, cell.detail], YES, 2)], NO, 10);
        } else {
            NSTextField *value = Label(@"", [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular], NSColor.secondaryLabelColor);
            cell.textField = value;
            content = value;
        }
        [cell addSubview:content];
        content.translatesAutoresizingMaskIntoConstraints = NO;
        [NSLayoutConstraint activateConstraints:@[
            [content.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:nameColumn ? 9 : 4],
            [content.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            [content.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-4]
        ]];
    }
    NSRunningApplication *app = self.visibleApps[row];
    if (nameColumn) {
        cell.imageView.image = app.icon ?: [NSImage imageWithSystemSymbolName:@"app" accessibilityDescription:nil];
        cell.textField.stringValue = TaskAppName(app);
        cell.detail.stringValue = app.bundleIdentifier ?: app.bundleURL.lastPathComponent ?: @"";
        cell.toolTip = app.bundleURL.path;
    } else if ([key isEqual:@"pid"]) {
        cell.textField.stringValue = @(app.processIdentifier).stringValue;
    } else {
        [self updateCell:cell column:column app:app];
    }
    return cell;
}

- (void)updateCell:(NSTableCellView *)cell column:(NSTableColumn *)column app:(NSRunningApplication *)app {
    if ([column.identifier isEqual:@"launch"]) {
        NSDate *date = TaskAppLaunchDate(app);
        BOOL today = date && [NSCalendar.currentCalendar isDateInToday:date];
        NSString *text = date ? [(today ? self.timeFormatter : self.dateFormatter) stringFromDate:date] : @"—";
        if (![cell.textField.stringValue isEqual:text]) cell.textField.stringValue = text;
    } else {
        TaskUpdateUsageCell(cell, column, [self usageForApp:app]);
    }
}
- (void)updateVisibleReadings {
    NSRange rows = [self.table rowsInRect:self.table.visibleRect];
    if (!rows.length || rows.location == NSNotFound) return;
    for (NSUInteger row = rows.location; row < MIN(NSMaxRange(rows), self.visibleApps.count); row++) {
        for (NSInteger col = 0; col < self.table.numberOfColumns; col++) {
            NSTableColumn *column = self.table.tableColumns[col];
            if ([column.identifier isEqual:@"name"] || [column.identifier isEqual:@"pid"]) continue;
            NSTableCellView *cell = [self.table viewAtColumn:col row:row makeIfNecessary:NO];
            if (cell) [self updateCell:cell column:column app:self.visibleApps[row]];
        }
    }
}

- (void)dealloc {
    [self.refreshTimer invalidate];
    [self.completionTimer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
}
@end
