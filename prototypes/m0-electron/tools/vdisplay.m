#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(double)refreshRate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property (nonatomic) unsigned int hiDPI;
@property (nonatomic, retain) NSArray *modes;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property (nonatomic, retain) dispatch_queue_t queue;
@property (nonatomic, retain) NSString *name;
@property (nonatomic) unsigned int maxPixelsWide;
@property (nonatomic) unsigned int maxPixelsHigh;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) unsigned int vendorID;
@property (nonatomic) unsigned int productID;
@property (nonatomic) unsigned int serialNum;
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@property (nonatomic, readonly) CGDirectDisplayID displayID;
@end

int main(int argc, char **argv) {
  @autoreleasepool {
    int w = argc > 1 ? atoi(argv[1]) : 1600;
    int h = argc > 2 ? atoi(argv[2]) : 1000;
    double seconds = argc > 3 ? atof(argv[3]) : 30;
    Class descCls = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class dispCls = NSClassFromString(@"CGVirtualDisplay");
    Class setCls = NSClassFromString(@"CGVirtualDisplaySettings");
    Class modeCls = NSClassFromString(@"CGVirtualDisplayMode");
    if (!descCls || !dispCls || !setCls || !modeCls) {
      printf("virtual display classes unavailable\n");
      return 2;
    }
    CGVirtualDisplayDescriptor *desc = [[descCls alloc] init];
    desc.queue = dispatch_get_main_queue();
    desc.name = @"M0 Virtual Display";
    desc.maxPixelsWide = w * 2;
    desc.maxPixelsHigh = h * 2;
    desc.sizeInMillimeters = CGSizeMake(600, 375);
    desc.vendorID = 0x1234;
    desc.productID = 0x5678;
    desc.serialNum = 1;
    CGVirtualDisplay *vd = [[dispCls alloc] initWithDescriptor:desc];
    if (!vd) { printf("display create failed\n"); return 3; }
    CGVirtualDisplaySettings *settings = [[setCls alloc] init];
    settings.hiDPI = 1;
    CGVirtualDisplayMode *mode = [[modeCls alloc] initWithWidth:w height:h refreshRate:60];
    settings.modes = @[mode];
    BOOL ok = [vd applySettings:settings];
    printf("applySettings=%d displayID=%u\n", ok, (unsigned)vd.displayID);
    fflush(stdout);
    // 打印 NSScreen
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      for (NSScreen *s in [NSScreen screens]) {
        NSRect f = s.frame;
        printf("screen id=%u frame=%d,%d %dx%d scale=%.1f\n", (unsigned)[[s deviceDescription][@"NSScreenNumber"] intValue], (int)f.origin.x, (int)f.origin.y, (int)f.size.width, (int)f.size.height, s.backingScaleFactor);
      }
      fflush(stdout);
    });
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
    return 0;
  }
}
