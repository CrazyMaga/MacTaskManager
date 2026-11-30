#import "Mark.h"
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return 1;
        NSString *directory = @(argv[1]);
        for (NSNumber *pointSize in @[@16, @32, @128, @256, @512]) {
            for (int density = 1; density <= 2; density++) {
                NSInteger px = pointSize.integerValue * density;
                NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                    pixelsWide:px pixelsHigh:px bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
                    isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
                [NSGraphicsContext saveGraphicsState];
                [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
                [TaskMark(px) drawInRect:NSMakeRect(0, 0, px, px)];
                [NSGraphicsContext restoreGraphicsState];
                NSString *name = [NSString stringWithFormat:@"icon_%@x%@%@.png", pointSize, pointSize, density == 2 ? @"@2x" : @""];
                NSData *data = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                if (![data writeToFile:[directory stringByAppendingPathComponent:name] atomically:YES]) return 1;
            }
        }
        return 0;
    }
}
