#import <AppKit/AppKit.h>

static const CGFloat kSize = 18;

@interface Corner : NSView
@property NSPoint center;
@end

@implementation Corner
- (void)drawRect:(NSRect)rect {
  NSBezierPath *path = [NSBezierPath bezierPathWithRect:self.bounds];
  [path appendBezierPathWithOvalInRect:NSMakeRect(self.center.x - kSize, self.center.y - kSize, 2 * kSize, 2 * kSize)];
  path.windingRule = NSWindingRuleEvenOdd;
  [NSBezierPath clipRect:self.bounds];
  [NSColor.blackColor setFill];
  [path fill];
}
@end

static NSMutableArray<NSWindow *> *windows;

static void drawCorners(void) {
  for (NSWindow *window in windows) [window close];
  [windows removeAllObjects];
  for (NSScreen *screen in NSScreen.screens) {
    for (int i = 0; i < 4; i++) {
      BOOL right = i & 1, top = i & 2;
      NSRect frame = NSMakeRect(right ? NSMaxX(screen.frame) - kSize : NSMinX(screen.frame),
                                top ? NSMaxY(screen.frame) - kSize : NSMinY(screen.frame), kSize, kSize);
      NSWindow *window = [[NSWindow alloc] initWithContentRect:frame
                                                     styleMask:NSWindowStyleMaskBorderless
                                                       backing:NSBackingStoreBuffered
                                                         defer:NO];
      Corner *corner = [[Corner alloc] initWithFrame:NSMakeRect(0, 0, kSize, kSize)];
      corner.center = NSMakePoint(right ? 0 : kSize, top ? 0 : kSize);
      window.releasedWhenClosed = NO;
      window.contentView = corner;
      window.opaque = NO;
      window.backgroundColor = NSColor.clearColor;
      window.hasShadow = NO;
      window.ignoresMouseEvents = YES;
      window.level = NSScreenSaverWindowLevel;
      window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary |
                                  NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle;
      [window orderFrontRegardless];
      [windows addObject:window];
    }
  }
}

int main(void) {
  @autoreleasepool {
    windows = [NSMutableArray array];
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidChangeScreenParametersNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) { drawCorners(); }];
    drawCorners();
    [NSApp run];
  }
}
