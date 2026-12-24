// 造一块 2 倍（HiDPI @2x）的 sRGB 虚拟显示器并设为主屏，一直留到进程被结束。
// 用法：
//   shion-vdisplay --probe          # 检查当前主屏是否已满足 >=1400pt 且 >=2x（满足返回 0，否则返回 1）
//   shion-vdisplay [宽 高]          # 默认 1512 982（3024x1964 像素 @2x）
// 仅用于 CI 与本地界面测试环境布置，绝不编入 ShionReborn.app。
#import <AppKit/AppKit.h>
#include <string.h>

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

static void fail(const char *why) {
    fprintf(stderr, "造不了虚拟显示器：%s\n", why);
    exit(1);
}

static id makeInstance(NSString *name) {
    Class kind = NSClassFromString(name);
    if (!kind) fail([[name stringByAppendingString:@" 不存在"] UTF8String]);
    return [kind alloc];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc > 1 && strcmp(argv[1], "--probe") == 0) {
            CGDirectDisplayID mainID = CGMainDisplayID();
            CGDisplayModeRef mode = CGDisplayCopyDisplayMode(mainID);
            size_t ptsW = mode ? CGDisplayModeGetWidth(mode) : CGDisplayPixelsWide(mainID);
            size_t ptsH = mode ? CGDisplayModeGetHeight(mode) : CGDisplayPixelsHigh(mainID);
            size_t pxW = mode ? CGDisplayModeGetPixelWidth(mode) : ptsW;
            size_t pxH = mode ? CGDisplayModeGetPixelHeight(mode) : ptsH;
            if (mode) CGDisplayModeRelease(mode);
            double scale = ptsW > 0 ? (double)pxW / (double)ptsW : 1.0;
            printf("当前主屏 %u：%zux%zu 点，%zux%zu 像素（%.2fx）\n", mainID, ptsW, ptsH, pxW, pxH, scale);
            fflush(stdout);
            return (scale >= 2.0 && ptsW >= 1400) ? 0 : 1;
        }

        [NSApplication sharedApplication];
        uint32_t width = argc > 2 ? (uint32_t)atoi(argv[1]) : 1512;
        uint32_t height = argc > 2 ? (uint32_t)atoi(argv[2]) : 982;
        if (width < 800 || height < 600) {
            fail("宽高参数过小");
        }

        CGVirtualDisplayDescriptor *descriptor = [makeInstance(@"CGVirtualDisplayDescriptor") init];
        descriptor.name = @"ShionShots";
        descriptor.maxPixelsWide = width * 2;
        descriptor.maxPixelsHigh = height * 2;
        descriptor.sizeInMillimeters = CGSizeMake(width * 2 / 220.0 * 25.4, height * 2 / 220.0 * 25.4);
        descriptor.vendorID = 505;
        descriptor.productID = 1;
        descriptor.serialNum = 1;
        descriptor.redPrimary = CGPointMake(0.640, 0.330);   // sRGB
        descriptor.greenPrimary = CGPointMake(0.300, 0.600);
        descriptor.bluePrimary = CGPointMake(0.150, 0.060);
        descriptor.whitePoint = CGPointMake(0.3127, 0.3290);
        descriptor.queue = dispatch_get_main_queue();

        CGVirtualDisplaySettings *settings = [makeInstance(@"CGVirtualDisplaySettings") init];
        settings.hiDPI = 1;
        settings.modes = @[[makeInstance(@"CGVirtualDisplayMode") initWithWidth:width height:height refreshRate:60]];

        static CGVirtualDisplay *display; // 进程存活期间一直持有，退出后系统自动回收
        display = [makeInstance(@"CGVirtualDisplay") initWithDescriptor:descriptor];
        if (!display) fail("initWithDescriptor 返回空");
        if (![display applySettings:settings]) fail("applySettings 不接受");

        CGDirectDisplayID mine = display.displayID;
        CGDirectDisplayID old = CGMainDisplayID();
        for (int i = 0; i < 50 && !CGDisplayIsOnline(mine); i++) {
            usleep(100000);
        }
        if (!CGDisplayIsOnline(mine)) fail("一直没上线");

        CGDisplayConfigRef change;
        CGBeginDisplayConfiguration(&change);
        CGConfigureDisplayOrigin(change, mine, 0, 0);
        if (old != mine) {
            CGConfigureDisplayOrigin(change, old, (int32_t)width, 0);
        }
        CGError result = CGCompleteDisplayConfiguration(change, kCGConfigureForSession);

        CGDisplayModeRef mode = CGDisplayCopyDisplayMode(mine);
        size_t ptsW = mode ? CGDisplayModeGetWidth(mode) : width;
        size_t ptsH = mode ? CGDisplayModeGetHeight(mode) : height;
        size_t pxW = mode ? CGDisplayModeGetPixelWidth(mode) : width * 2;
        size_t pxH = mode ? CGDisplayModeGetPixelHeight(mode) : height * 2;
        if (mode) CGDisplayModeRelease(mode);

        printf("虚拟显示器 %u 好了：%zux%zu 点，%zux%zu 像素，设为主屏 %d，现在的主屏 %u\n",
               mine, ptsW, ptsH, pxW, pxH, result, CGMainDisplayID());
        fflush(stdout);
        [[NSRunLoop mainRunLoop] run];
    }
}
