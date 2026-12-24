// 造一块 2 倍的虚拟显示器，设成主屏，一直留到进程被结束。用法：vdisplay 1440 900
// 用的是 CoreGraphics 里没公开的类，只放在 CI 里用，不进应用。
#import <AppKit/AppKit.h>

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height refreshRate:(double)rate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property (nonatomic) uint32_t hiDPI;
@property (nonatomic, retain) NSArray *modes;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property (nonatomic, retain) NSString *name;
@property (nonatomic) uint32_t maxPixelsWide, maxPixelsHigh, vendorID, productID, serialNum;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) CGPoint redPrimary, greenPrimary, bluePrimary, whitePoint;
@property (nonatomic, retain) dispatch_queue_t queue;
@end
@interface CGVirtualDisplay : NSObject
@property (nonatomic, readonly) uint32_t displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

static void fail(const char *why) { fprintf(stderr, "造不了虚拟显示器：%s\n", why); exit(1); }

static id make(NSString *name) {
    Class kind = NSClassFromString(name);
    if (!kind) fail([[name stringByAppendingString:@" 不存在"] UTF8String]);
    return [kind alloc];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        uint32_t width = argc > 2 ? atoi(argv[1]) : 1440, height = argc > 2 ? atoi(argv[2]) : 900;

        CGVirtualDisplayDescriptor *descriptor = [make(@"CGVirtualDisplayDescriptor") init];
        descriptor.name = @"Shots";
        descriptor.maxPixelsWide = width * 2;
        descriptor.maxPixelsHigh = height * 2;
        descriptor.sizeInMillimeters = CGSizeMake(width * 2 / 220.0 * 25.4, height * 2 / 220.0 * 25.4);
        descriptor.vendorID = 505; descriptor.productID = 1; descriptor.serialNum = 1;
        descriptor.redPrimary = CGPointMake(0.640, 0.330);                 // sRGB
        descriptor.greenPrimary = CGPointMake(0.300, 0.600);
        descriptor.bluePrimary = CGPointMake(0.150, 0.060);
        descriptor.whitePoint = CGPointMake(0.3127, 0.3290);
        descriptor.queue = dispatch_get_main_queue();

        CGVirtualDisplaySettings *settings = [make(@"CGVirtualDisplaySettings") init];
        settings.hiDPI = 1;
        settings.modes = @[[make(@"CGVirtualDisplayMode") initWithWidth:width height:height refreshRate:60]];

        static CGVirtualDisplay *display;                                  // 一放手显示器就没了
        display = [make(@"CGVirtualDisplay") initWithDescriptor:descriptor];
        if (!display) fail("initWithDescriptor 返回空");
        if (![display applySettings:settings]) fail("applySettings 不接受");

        CGDirectDisplayID mine = display.displayID, old = CGMainDisplayID();
        for (int i = 0; i < 50 && !CGDisplayIsOnline(mine); i++) usleep(100000);
        if (!CGDisplayIsOnline(mine)) fail("一直没上线");

        CGDisplayConfigRef change;
        CGBeginDisplayConfiguration(&change);
        CGConfigureDisplayOrigin(change, mine, 0, 0);
        if (old != mine) CGConfigureDisplayOrigin(change, old, width, 0);
        CGError result = CGCompleteDisplayConfiguration(change, kCGConfigureForSession);

        CGDisplayModeRef mode = CGDisplayCopyDisplayMode(mine);
        printf("虚拟显示器 %u 好了：%zux%zu 点，%zux%zu 像素，设为主屏 %d，现在的主屏 %u\n", mine,
               CGDisplayModeGetWidth(mode), CGDisplayModeGetHeight(mode), CGDisplayModeGetPixelWidth(mode), CGDisplayModeGetPixelHeight(mode),
               result, CGMainDisplayID());
        fflush(stdout);
        [[NSRunLoop mainRunLoop] run];
    }
}
