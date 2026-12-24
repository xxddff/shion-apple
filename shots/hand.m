// 代替手：移动、点、拖、按键。用法：hand move x y | click x y | triple x y | rclick x y | drag x1 y1 x2 y2 [松手前停几毫秒] | scrollx x y 每次几点 几次 | key 键码 [cmd shift alt ctrl]
#import <ApplicationServices/ApplicationServices.h>
static void post(CGEventType type, CGPoint p, CGMouseButton b, int clicks) {
    CGEventRef e = CGEventCreateMouseEvent(NULL, type, p, b);
    if (clicks) CGEventSetIntegerValueField(e, kCGMouseEventClickState, clicks);
    CGEventPost(kCGHIDEventTap, e); CFRelease(e); usleep(15000);
}
static CGPoint where(void) { CGEventRef e = CGEventCreate(NULL); CGPoint p = CGEventGetLocation(e); CFRelease(e); return p; }
static void glide(CGPoint to, CGEventType type) {
    CGPoint from = where();
    for (int i = 1; i <= 20; i++) post(type, CGPointMake(from.x + (to.x - from.x) * i / 20, from.y + (to.y - from.y) * i / 20), kCGMouseButtonLeft, 0);
}
int main(int argc, char **argv) {
    NSString *verb = @(argv[1]);
    if ([verb isEqual:@"key"]) {
        CGKeyCode code = atoi(argv[2]); CGEventFlags flags = 0;
        for (int i = 3; i < argc; i++) {
            NSString *m = @(argv[i]);
            if ([m isEqual:@"cmd"]) flags |= kCGEventFlagMaskCommand; if ([m isEqual:@"shift"]) flags |= kCGEventFlagMaskShift;
            if ([m isEqual:@"alt"]) flags |= kCGEventFlagMaskAlternate; if ([m isEqual:@"ctrl"]) flags |= kCGEventFlagMaskControl;
        }
        for (int down = 1; down >= 0; down--) { CGEventRef e = CGEventCreateKeyboardEvent(NULL, code, down); CGEventSetFlags(e, flags); CGEventPost(kCGHIDEventTap, e); CFRelease(e); usleep(40000); }
        return 0;
    }
    CGPoint p = CGPointMake(atof(argv[2]), atof(argv[3]));
    glide(p, kCGEventMouseMoved);
    if ([verb isEqual:@"click"]) { usleep(300000); post(kCGEventLeftMouseDown, p, kCGMouseButtonLeft, 1); usleep(60000); post(kCGEventLeftMouseUp, p, kCGMouseButtonLeft, 1); }
    if ([verb isEqual:@"triple"]) { usleep(300000); for (int n = 1; n <= 3; n++) { post(kCGEventLeftMouseDown, p, kCGMouseButtonLeft, n); post(kCGEventLeftMouseUp, p, kCGMouseButtonLeft, n); } }
    if ([verb isEqual:@"rclick"]) { usleep(300000); post(kCGEventRightMouseDown, p, kCGMouseButtonRight, 1); usleep(60000); post(kCGEventRightMouseUp, p, kCGMouseButtonRight, 1); }
    if ([verb isEqual:@"scrollx"]) for (int i = 0; i < atoi(argv[5]); i++) {
        CGEventRef e = CGEventCreateScrollWheelEvent2(NULL, kCGScrollEventUnitPixel, 2, 0, atoi(argv[4]), 0);
        CGEventSetLocation(e, p); CGEventPost(kCGHIDEventTap, e); CFRelease(e); usleep(20000);
    }
    if ([verb isEqual:@"drag"]) {
        CGPoint q = CGPointMake(atof(argv[4]), atof(argv[5]));
        usleep(300000); post(kCGEventLeftMouseDown, p, kCGMouseButtonLeft, 1); usleep(200000);
        glide(q, kCGEventLeftMouseDragged); usleep(argc > 6 ? atoi(argv[6]) * 1000 : 300000); post(kCGEventLeftMouseUp, q, kCGMouseButtonLeft, 1);
    }
    return 0;
}
