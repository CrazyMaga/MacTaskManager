#import "UsageCharts.h"
#import <math.h>

static const NSTimeInterval HistorySeconds = 60;

static void Text(NSString *text, NSRect rect, CGFloat size, NSFontWeight weight,
                 NSColor *color, NSTextAlignment alignment, BOOL numeric) {
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = alignment;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSFont *font = numeric ? [NSFont monospacedDigitSystemFontOfSize:size weight:weight] :
                             [NSFont systemFontOfSize:size weight:weight];
    [text drawInRect:rect withAttributes:@{NSFontAttributeName:font, NSForegroundColorAttributeName:color,
                                           NSParagraphStyleAttributeName:style}];
}

static void RoundFill(NSRect rect, CGFloat radius, NSColor *color) {
    [color setFill];
    [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius] fill];
}

@interface ChartCard : NSView
@property NSString *metric;
@property NSColor *ink;
@end
@implementation ChartCard
- (BOOL)isFlipped { return YES; }
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityRole { return NSAccessibilityImageRole; }
- (void)drawRect:(NSRect)dirtyRect {
    NSBezierPath *border = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5) xRadius:11 yRadius:11];
    [NSColor.controlBackgroundColor setFill];
    [border fill];
    [NSColor.separatorColor setStroke];
    [border stroke];
}
@end

@interface RankingChart : ChartCard
@property NSArray<AppUsage *> *leaders;
@property NSString *emptyMessage;
@end
@implementation RankingChart
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    CGFloat w = NSWidth(self.bounds);
    Text(@"占用排行", NSMakeRect(16, 13, 88, 21), 14, NSFontWeightSemibold, NSColor.labelColor, NSTextAlignmentLeft, NO);
    if (!self.leaders.count) {
        Text(self.emptyMessage, NSMakeRect(14, 79, w - 28, 20), 12, NSFontWeightRegular, NSColor.secondaryLabelColor, NSTextAlignmentCenter, NO);
        return;
    }
    double maximum = [[self.leaders.firstObject valueForColumn:self.metric] doubleValue];
    CGFloat barLeft = MIN(170, floor(w * 0.40));
    CGFloat barWidth = w - barLeft - 99;
    [self.leaders enumerateObjectsUsingBlock:^(AppUsage *entry, NSUInteger i, BOOL *stop) {
        CGFloat y = 49 + 29 * i;
        NSImage *icon = entry.app.icon;
        [icon drawInRect:NSMakeRect(15, y - 1, 21, 21) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
        Text(TaskAppName(entry.app), NSMakeRect(43, y + 1, barLeft - 49, 17), 12, NSFontWeightMedium, NSColor.labelColor, NSTextAlignmentLeft, NO);
        NSRect track = NSMakeRect(barLeft, y + 8, barWidth, 5);
        RoundFill(track, 2.5, [NSColor.secondaryLabelColor colorWithAlphaComponent:0.12]);
        double value = [entry valueForColumn:self.metric].doubleValue;
        if (maximum > 0 && value > 0) {
            track.size.width *= value / maximum;
            RoundFill(track, MIN(2.5, track.size.width / 2), [self.ink colorWithAlphaComponent:1.0 - 0.16 * i]);
        }
        Text([entry displayForColumn:self.metric], NSMakeRect(w - 99, y, 82, 18), 12, NSFontWeightMedium, NSColor.labelColor, NSTextAlignmentRight, YES);
    }];
}
@end

@interface TrendChart : ChartCard
@property NSRunningApplication *app;
@property NSString *metricTitle;
@property NSString *currentText;
@property BOOL followsSelection;
@property NSArray<NSValue *> *points; // x is the sample time, y is NaN for a missing reading.
@property NSTimeInterval now;
@end
@implementation TrendChart
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    CGFloat w = NSWidth(self.bounds), h = NSHeight(self.bounds);
    NSString *title = self.app ? [NSString stringWithFormat:@"%@ · %@", TaskAppName(self.app), self.metricTitle] : @"占用趋势";
    Text(title, NSMakeRect(16, 10, w - 156, 21), 14, NSFontWeightSemibold, NSColor.labelColor, NSTextAlignmentLeft, NO);
    NSString *subtitle = self.app ? (self.followsSelection ? @"已选应用 · 最近 60 秒" : @"排行首位 · 最近 60 秒") : @"最近 60 秒";
    Text(subtitle, NSMakeRect(16, 31, w - 145, 16), 10, NSFontWeightRegular, NSColor.secondaryLabelColor, NSTextAlignmentLeft, NO);
    Text(self.currentText, NSMakeRect(w - 155, 12, 139, 27), 19, NSFontWeightSemibold, self.ink, NSTextAlignmentRight, YES);

    BOOL hasValue = NO;
    double maximum = 0;
    for (NSValue *v in self.points) {
        double y = v.pointValue.y;
        if (isfinite(y)) { hasValue = YES; maximum = MAX(maximum, y); }
    }
    if (!hasValue) {
        Text(self.app ? @"等待有效读数" : @"暂无可显示的趋势", NSMakeRect(14, 79, w - 28, 18), 12, NSFontWeightRegular, NSColor.secondaryLabelColor, NSTextAlignmentCenter, NO);
        return;
    }
    double power = pow(10, floor(log10(MAX(maximum, [self.metric isEqual:@"cpu"] ? 1 : 1000))));
    double scaled = maximum / power;
    double ceiling = power * (scaled <= 1 ? 1 : scaled <= 2 ? 2 : scaled <= 5 ? 5 : 10);
    NSRect plot = NSMakeRect(72, 58, w - 92, h - 87);
    for (int i = 0; i < 3; i++) {
        CGFloat y = round(NSMinY(plot) + i * NSHeight(plot) / 2) + 0.5;
        NSBezierPath *line = [NSBezierPath bezierPath];
        [line moveToPoint:NSMakePoint(NSMinX(plot), y)];
        [line lineToPoint:NSMakePoint(NSMaxX(plot), y)];
        CGFloat dashes[] = {2, 3};
        if (i != 2) [line setLineDash:dashes count:2 phase:0];
        [[NSColor.secondaryLabelColor colorWithAlphaComponent:0.20] setStroke];
        [line stroke];
    }
    Text(FormatUsageNumber(self.metric, ceiling), NSMakeRect(5, NSMinY(plot)-7, 61, 16), 10, NSFontWeightRegular, NSColor.secondaryLabelColor, NSTextAlignmentRight, YES);
    Text(@"0", NSMakeRect(6, NSMaxY(plot)-7, 60, 16), 10, NSFontWeightRegular, NSColor.secondaryLabelColor, NSTextAlignmentRight, YES);
    Text(@"60 秒前", NSMakeRect(NSMinX(plot), h - 20, 60, 14), 10, NSFontWeightRegular, NSColor.secondaryLabelColor, NSTextAlignmentLeft, NO);
    Text(@"现在", NSMakeRect(w - 70, h - 20, 51, 14), 10, NSFontWeightRegular, NSColor.secondaryLabelColor, NSTextAlignmentRight, NO);
    NSBezierPath *stroke = [NSBezierPath bezierPath];
    NSBezierPath *area = [NSBezierPath bezierPath];
    BOOL connected = NO;
    NSPoint last = NSZeroPoint;
    NSTimeInterval lastTime = 0;
    for (NSValue *v in self.points) {
        NSPoint p = v.pointValue;
        if (connected && (!isfinite(p.y) || p.x - lastTime > 6)) {
            [area lineToPoint:NSMakePoint(last.x, NSMaxY(plot))];
            [area closePath];
            // A segment containing only one sample would otherwise be invisible.
            [stroke appendBezierPathWithOvalInRect:NSMakeRect(last.x-0.8, last.y-0.8, 1.6, 1.6)];
            connected = NO;
        }
        if (!isfinite(p.y)) continue;
        CGFloat x = NSMaxX(plot) - (self.now - p.x) / HistorySeconds * NSWidth(plot);
        CGFloat y = NSMaxY(plot) - p.y / ceiling * NSHeight(plot);
        last = NSMakePoint(x, y);
        if (connected) [stroke lineToPoint:last];
        else { [stroke moveToPoint:last]; [area moveToPoint:NSMakePoint(x, NSMaxY(plot))]; }
        [area lineToPoint:last];
        connected = YES;
        lastTime = p.x;
    }
    if (connected) { [area lineToPoint:NSMakePoint(last.x, NSMaxY(plot))]; [area closePath]; }
    NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[self.ink colorWithAlphaComponent:0.23]
                                                        endingColor:[self.ink colorWithAlphaComponent:0.025]];
    if (area.elementCount) [gradient drawInBezierPath:area angle:90];
    [self.ink setStroke];
    stroke.lineWidth = 2;
    stroke.lineJoinStyle = NSLineJoinStyleRound;
    [stroke stroke];
    if (connected) {
        RoundFill(NSMakeRect(last.x-4.5, last.y-4.5, 9, 9), 4.5, NSColor.controlBackgroundColor);
        RoundFill(NSMakeRect(last.x-3, last.y-3, 6, 6), 3, self.ink);
    }
}
@end

@interface UsageFrame : NSObject
@property NSTimeInterval time;
@property NSDictionary<NSNumber *, AppUsage *> *readings;
@end
@implementation UsageFrame
@end

@interface UsageCharts ()
@property NSSegmentedControl *picker;
@property RankingChart *ranking;
@property TrendChart *trend;
@property NSMutableArray<UsageFrame *> *history;
@property NSArray<NSRunningApplication *> *apps;
@property NSRunningApplication *selection;
@end
@implementation UsageCharts
- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.history = [NSMutableArray array];
    self.ranking = [RankingChart new];
    self.trend = [TrendChart new];
    self.picker = [NSSegmentedControl segmentedControlWithLabels:@[@"CPU", @"内存", @"读取", @"写入"]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(metricChanged:)];
    self.picker.controlSize = NSControlSizeSmall;
    self.picker.selectedSegment = 0;
    self.picker.accessibilityLabel = @"选择排行与趋势的指标";
    [self.picker setToolTip:TaskCPUColumnHelp forSegment:0];
    [self.picker setToolTip:@"磁盘读取速度" forSegment:2];
    [self.picker setToolTip:@"磁盘写入速度" forSegment:3];
    for (NSInteger i = 0; i < 4; i++) [self.picker setWidth:38 forSegment:i];
    for (NSView *view in @[self.ranking, self.trend, self.picker]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [self.ranking.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [self.ranking.topAnchor constraintEqualToAnchor:self.topAnchor],
        [self.ranking.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [self.ranking.widthAnchor constraintEqualToAnchor:self.widthAnchor multiplier:0.46],
        [self.trend.leadingAnchor constraintEqualToAnchor:self.ranking.trailingAnchor constant:10],
        [self.trend.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [self.trend.topAnchor constraintEqualToAnchor:self.topAnchor],
        [self.trend.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [self.picker.trailingAnchor constraintEqualToAnchor:self.ranking.trailingAnchor constant:-13],
        [self.picker.topAnchor constraintEqualToAnchor:self.topAnchor constant:11]
    ]];
    [self updateCharts];
    return self;
}
- (void)record:(NSDictionary<NSNumber *, AppUsage *> *)readings atTime:(NSTimeInterval)time {
    if (self.history.lastObject && time < self.history.lastObject.time) [self.history removeAllObjects];
    while (self.history.count && self.history.firstObject.time < time - HistorySeconds) [self.history removeObjectAtIndex:0];
    UsageFrame *frame = [UsageFrame new];
    frame.time = time;
    frame.readings = readings;
    [self.history addObject:frame];
    [self updateCharts];
}
- (void)showApps:(NSArray<NSRunningApplication *> *)apps selection:(NSRunningApplication *)app {
    if ([self.apps isEqualToArray:apps] && (self.selection == app || [self.selection isEqual:app])) return;
    self.apps = apps;
    self.selection = app;
    [self updateCharts];
}
- (void)metricChanged:(id)sender { [self updateCharts]; }
- (void)setDefersUpdates:(BOOL)defer {
    if (_defersUpdates == defer) return;
    _defersUpdates = defer;
    if (!defer) [self updateCharts];
}
- (void)updateCharts {
    if (self.defersUpdates) return;
    NSArray *keys = @[@"cpu", @"memory", @"read", @"write"];
    NSArray *titles = @[TaskCPUColumnTitle, @"内存", @"磁盘读取", @"磁盘写入"];
    NSArray *inks = @[NSColor.systemTealColor, NSColor.systemIndigoColor, NSColor.systemBlueColor, NSColor.systemOrangeColor];
    NSInteger i = self.picker.selectedSegment;
    NSString *key = keys[i], *title = titles[i];
    self.ranking.metric = self.trend.metric = key;
    self.ranking.ink = self.trend.ink = inks[i];
    UsageFrame *latest = self.history.lastObject;
    NSComparator compare = ^NSComparisonResult(AppUsage *a, AppUsage *b) {
        NSComparisonResult cmp = [[b valueForColumn:key] compare:[a valueForColumn:key]];
        if (cmp != NSOrderedSame) return cmp;
        cmp = [TaskAppName(a.app) localizedStandardCompare:TaskAppName(b.app)];
        return cmp == NSOrderedSame ? [@(a.app.processIdentifier) compare:@(b.app.processIdentifier)] : cmp;
    };
    NSMutableArray<AppUsage *> *leaders = [NSMutableArray arrayWithCapacity:3];
    for (NSRunningApplication *app in self.apps) {
        AppUsage *u = latest.readings[@(app.processIdentifier)];
        if (![app isEqual:u.app] || ![u valueForColumn:key]) continue;
        NSUInteger pos = [leaders indexOfObject:u inSortedRange:NSMakeRange(0, leaders.count)
                                        options:NSBinarySearchingInsertionIndex usingComparator:compare];
        if (pos < 3) {
            [leaders insertObject:u atIndex:pos];
            if (leaders.count > 3) [leaders removeLastObject];
        }
    }
    self.ranking.leaders = leaders;
    self.ranking.emptyMessage = self.apps.count ? @"暂无可用读数" : @"没有匹配的应用";
    NSMutableArray *labels = [NSMutableArray array];
    for (AppUsage *u in self.ranking.leaders)
        [labels addObject:[NSString stringWithFormat:@"%@ %@", TaskAppName(u.app), [u displayForColumn:key]]];
    self.ranking.accessibilityLabel = [NSString stringWithFormat:@"%@占用排行，%@", title,
        labels.count ? [labels componentsJoinedByString:@"，"] : self.ranking.emptyMessage];
    self.ranking.toolTip = @"显示当前列表中该指标最高的三个应用，条长以首位应用为基准。";

    NSRunningApplication *app = self.selection ?: leaders.firstObject.app;
    self.trend.app = app;
    self.trend.metricTitle = title;
    self.trend.followsSelection = self.selection != nil;
    self.trend.now = latest.time;
    self.trend.currentText = @"—";
    NSMutableArray *points = [NSMutableArray array];
    for (UsageFrame *frame in self.history) {
        if (!app) break;
        AppUsage *u = frame.readings[@(app.processIdentifier)];
        if (![app isEqual:u.app]) u = nil;
        NSNumber *value = [u valueForColumn:key];
        [points addObject:[NSValue valueWithPoint:NSMakePoint(frame.time, value ? value.doubleValue : NAN)]];
        if (frame == latest && value) self.trend.currentText = [u displayForColumn:key];
    }
    self.trend.points = points;
    self.trend.toolTip = @"选中列表中的应用即可查看它的趋势。缺少读数的时段留空。";
    self.trend.accessibilityLabel = app ? [NSString stringWithFormat:@"%@，%@，最近 60 秒，当前 %@", TaskAppName(app), title, self.trend.currentText] : @"暂无可显示的趋势";
    self.ranking.needsDisplay = YES;
    self.trend.needsDisplay = YES;
}
@end
