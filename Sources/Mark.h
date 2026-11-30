#import <AppKit/AppKit.h>

static inline NSColor *MarkRGB(CGFloat r, CGFloat g, CGFloat b) {
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1];
}

static inline void DrawResourceColumn(CGFloat x, CGFloat height, NSColor *base, NSColor *top) {
    const CGFloat bottom = 31, width = 17, depth = 5, rise = 3.5;
    CGFloat right = x + width, y = bottom + height;
    NSBezierPath *side = [NSBezierPath bezierPath];
    [side moveToPoint:NSMakePoint(right - 1, bottom)];
    [side curveToPoint:NSMakePoint(right + depth, bottom + rise + 1)
         controlPoint1:NSMakePoint(right + 1, bottom) controlPoint2:NSMakePoint(right + depth, bottom + rise - 1)];
    [side lineToPoint:NSMakePoint(right + depth, y + rise - 1)];
    [side lineToPoint:NSMakePoint(right - 1, y)];
    [side closePath];
    [[[NSGradient alloc] initWithStartingColor:[base blendedColorWithFraction:0.28 ofColor:MarkRGB(0.12,0.10,0.33)]
                                    endingColor:base] drawInBezierPath:side angle:90];
    NSBezierPath *cap = [NSBezierPath bezierPath];
    [cap moveToPoint:NSMakePoint(x + 0.3, y - 1.5)];
    [cap curveToPoint:NSMakePoint(x + depth + 1, y + rise) controlPoint1:NSMakePoint(x + 0.4, y) controlPoint2:NSMakePoint(x + depth - 0.2, y + rise)];
    [cap lineToPoint:NSMakePoint(right + depth - 1.5, y + rise)];
    [cap curveToPoint:NSMakePoint(right + depth, y + rise - 1) controlPoint1:NSMakePoint(right + depth - 0.6, y + rise) controlPoint2:NSMakePoint(right + depth, y + rise - 0.3)];
    [cap lineToPoint:NSMakePoint(right - 0.6, y - 1.2)];
    [cap closePath];
    [[top blendedColorWithFraction:0.38 ofColor:NSColor.whiteColor] setFill];
    [cap fill];
    NSBezierPath *face = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x,bottom,width,height) xRadius:1.75 yRadius:1.75];
    [[[NSGradient alloc] initWithStartingColor:base endingColor:top] drawInBezierPath:face angle:105];
}

static inline NSImage *TaskMark(CGFloat size) {
    return [NSImage imageWithSize:NSMakeSize(size,size) flipped:NO drawingHandler:^BOOL(NSRect bounds) {
        [NSGraphicsContext saveGraphicsState];
        NSAffineTransform *scale = [NSAffineTransform transform];
        [scale scaleXBy:bounds.size.width / 128.0 yBy:bounds.size.height / 128.0];
        [scale concat];
        NSBezierPath *tile = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(7,7,114,114) xRadius:26 yRadius:26];
        [[[NSGradient alloc] initWithStartingColor:MarkRGB(0.10,0.09,0.27) endingColor:MarkRGB(0.35,0.36,0.74)] drawInBezierPath:tile angle:122];
        [[NSColor colorWithWhite:1 alpha:0.14] setStroke];
        tile.lineWidth = 0.75;
        [tile stroke];
        DrawResourceColumn(27, 35, MarkRGB(0.49,0.58,0.94), MarkRGB(0.73,0.82,1.0));
        DrawResourceColumn(53, 63, MarkRGB(0.78,0.80,0.98), MarkRGB(0.98,0.97,1.0));
        DrawResourceColumn(79, 48, MarkRGB(0.62,0.46,0.89), MarkRGB(0.86,0.73,1.0));
        [NSGraphicsContext restoreGraphicsState];
        return YES;
    }];
}

static inline NSImage *TaskMenuMark(void) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(18,18) flipped:NO drawingHandler:^BOOL(NSRect bounds) {
        const CGFloat heights[] = {7.5, 14, 10.5};
        [NSColor.blackColor setFill];
        for (NSUInteger i = 0; i < 3; i++) {
            NSRect bar = NSMakeRect(1 + 5.75 * i, 2, 4.5, heights[i]);
            [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:1 yRadius:1] fill];
        }
        return YES;
    }];
    image.template = YES;
    image.accessibilityDescription = @"任务管理器";
    return image;
}
