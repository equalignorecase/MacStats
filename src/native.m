#import <AppKit/AppKit.h>
#import <ServiceManagement/ServiceManagement.h>
#import <libproc.h>
#import <math.h>
#import "bridge.h"

static const NSInteger kTopProcessCount = 8;
static const CGFloat kPopoverWidth = 304.0;
static const CGFloat kPopoverContentWidth = 280.0;
static const CGFloat kCardInnerWidth = 256.0;

static NSArray<NSString *> *Intervals(void) { return @[@"1", @"2", @"3", @"5", @"10"]; }
static NSArray<NSString *> *Durations(void) { return @[@"1 minute", @"5 minutes", @"15 minutes"]; }

static NSString *GiB(uint64_t bytes) {
    return [NSString localizedStringWithFormat:@"%.1f GiB", (double)bytes / 1073741824.0];
}

static NSString *TrimDecimal(double value, int decimals) {
    NSString *fmt = [NSString stringWithFormat:@"%%.%df", decimals];
    NSString *s = [NSString stringWithFormat:fmt, value];
    if ([s containsString:@"."]) {
        while ([s hasSuffix:@"0"]) s = [s substringToIndex:s.length - 1];
        if ([s hasSuffix:@"."]) s = [s substringToIndex:s.length - 1];
    }
    return s;
}

static NSString *FormatBytes(uint64_t bytes) {
    if (bytes >= 1073741824ULL) {
        return [NSString stringWithFormat:@"%@ GB", TrimDecimal((double)bytes / 1073741824.0, 2)];
    }
    if (bytes >= 1048576ULL) {
        return [NSString stringWithFormat:@"%@ MB", TrimDecimal((double)bytes / 1048576.0, 1)];
    }
    return [NSString stringWithFormat:@"%.0f KB", (double)bytes / 1024.0];
}

// MARK: - Design Tokens

static NSColor *ColorApp(void) {
    return [NSColor colorWithSRGBRed:0.06 green:0.53 blue:1.00 alpha:1.0];
}
static NSColor *ColorCyan(void) {
    return [NSColor colorWithSRGBRed:0.22 green:0.74 blue:0.97 alpha:1.0];
}
static NSColor *ColorWired(void) {
    return [NSColor colorWithSRGBRed:1.00 green:0.58 blue:0.15 alpha:1.0];
}
static NSColor *ColorCompressed(void) {
    return [NSColor colorWithSRGBRed:0.98 green:0.22 blue:0.39 alpha:1.0];
}
static NSColor *ColorGreen(void) {
    return [NSColor colorWithSRGBRed:0.19 green:0.82 blue:0.35 alpha:1.0];
}
static NSColor *ColorYellow(void) {
    return [NSColor colorWithSRGBRed:1.00 green:0.84 blue:0.04 alpha:1.0];
}
static NSColor *ColorFree(void) {
    return [NSColor colorWithWhite:1.0 alpha:0.16];
}
static NSColor *ColorCardFill(void) {
    return [NSColor colorWithWhite:1.0 alpha:0.055];
}
static NSColor *ColorCardBorder(void) {
    return [NSColor colorWithWhite:1.0 alpha:0.11];
}
static NSColor *ColorDivider(void) {
    return [NSColor colorWithWhite:1.0 alpha:0.08];
}
static NSColor *ColorMutedText(void) {
    return [NSColor colorWithWhite:1.0 alpha:0.54];
}
static NSColor *ColorSecondaryText(void) {
    return [NSColor colorWithWhite:1.0 alpha:0.82];
}

// MARK: - Glass Card Container

@interface MSGlassCard : NSView
@property CGFloat cornerRadius;
@end

@implementation MSGlassCard
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) _cornerRadius = 10.0;
    return self;
}
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:self.cornerRadius yRadius:self.cornerRadius];
    [ColorCardFill() setFill];
    [p fill];
    [ColorCardBorder() setStroke];
    p.lineWidth = 1.0;
    [p stroke];
}
@end

// MARK: - Hover Icon Button

@interface MSHoverButton : NSButton
@property BOOL hovered;
@end

@implementation MSHoverButton
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                      options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                        owner:self
                                                     userInfo:nil];
    [self addTrackingArea:ta];
}
- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    self.hovered = YES;
    self.contentTintColor = NSColor.whiteColor;
    self.needsDisplay = YES;
}
- (void)mouseExited:(NSEvent *)event {
    (void)event;
    self.hovered = NO;
    self.contentTintColor = ColorMutedText();
    self.needsDisplay = YES;
}
- (void)resetCursorRects {
    [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}
- (void)drawRect:(NSRect)dirty {
    if (self.hovered) {
        NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:6 yRadius:6];
        [[NSColor colorWithWhite:1.0 alpha:0.12] setFill];
        [bg fill];
    }
    [super drawRect:dirty];
}
@end

// MARK: - Interactive Process Row View

@interface MSProcessRowView : NSView
@property int32_t pid;
@property (copy) NSString *processName;
@property (weak) id clickTarget;
@property SEL clickAction;
@property BOOL hovered;
@end

@implementation MSProcessRowView
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                      options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                        owner:self
                                                     userInfo:nil];
    [self addTrackingArea:ta];
}
- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    self.hovered = YES;
    self.needsDisplay = YES;
}
- (void)mouseExited:(NSEvent *)event {
    (void)event;
    self.hovered = NO;
    self.needsDisplay = YES;
}
- (void)resetCursorRects {
    [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}
- (void)mouseUp:(NSEvent *)event {
    NSPoint loc = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(loc, self.bounds) && self.clickTarget && self.clickAction) {
        [NSApp sendAction:self.clickAction to:self.clickTarget from:self];
    }
}
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    if (self.hovered) {
        NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:5 yRadius:5];
        [[NSColor colorWithWhite:1.0 alpha:0.09] setFill];
        [bg fill];
    }
}
@end

// MARK: - Gradient Area History Graph (Shared by CPU & RAM)

@interface MSAreaGraph : NSView
@property void *engine;
@property BOOL cpu;
@property double duration;
@end

@implementation MSAreaGraph
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    NSRect bounds = self.bounds;
    NSBezierPath *clip = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:7 yRadius:7];
    [NSGraphicsContext saveGraphicsState];
    [clip addClip];

    [[NSColor colorWithWhite:0.0 alpha:0.24] setFill];
    NSRectFill(bounds);

    // Subtle dashed horizontal gridlines at 25%, 50%, 75%
    CGFloat dash[2] = {2.0, 3.0};
    [[NSColor colorWithWhite:1.0 alpha:0.08] setStroke];
    for (int g = 1; g <= 3; g++) {
        CGFloat y = floor(NSHeight(bounds) * (CGFloat)g / 4.0) + 0.5;
        NSBezierPath *grid = [NSBezierPath bezierPath];
        [grid setLineDash:dash count:2 phase:0];
        grid.lineWidth = 1.0;
        [grid moveToPoint:NSMakePoint(0, y)];
        [grid lineToPoint:NSMakePoint(NSWidth(bounds), y)];
        [grid stroke];
    }

    MSPoint points[902];
    size_t count = ms_history(self.engine, self.cpu, points, 902);
    double now = NSProcessInfo.processInfo.systemUptime;
    double start = now - self.duration;

    NSColor *accent = self.cpu ? ColorCyan() : ColorApp();
    NSGradient *grad = [[NSGradient alloc] initWithStartingColor:[accent colorWithAlphaComponent:0.52]
                                                     endingColor:[accent colorWithAlphaComponent:0.04]];

    size_t i = 0;
    while (i < count) {
        while (i < count && (points[i].time < start || !isfinite(points[i].value))) i++;
        if (i >= count) break;

        NSBezierPath *area = [NSBezierPath bezierPath];
        NSBezierPath *line = [NSBezierPath bezierPath];
        CGFloat firstX = 0;
        CGFloat lastX = 0;
        BOOL started = NO;

        while (i < count && points[i].time >= start && isfinite(points[i].value)) {
            double frac = (points[i].time - start) / MAX(self.duration, 1.0);
            if (frac < 0.0) frac = 0.0;
            if (frac > 1.0) frac = 1.0;
            double pct = points[i].value;
            if (pct < 0.0) pct = 0.0;
            if (pct > 100.0) pct = 100.0;
            CGFloat x = (CGFloat)(frac * NSWidth(bounds));
            CGFloat y = (CGFloat)(pct / 100.0 * (NSHeight(bounds) - 2.0)) + 1.0;
            NSPoint p = NSMakePoint(x, y);
            if (!started) {
                firstX = x;
                [area moveToPoint:NSMakePoint(x, 0)];
                [area lineToPoint:p];
                [line moveToPoint:p];
                started = YES;
            } else {
                [area lineToPoint:p];
                [line lineToPoint:p];
            }
            lastX = x;
            i++;
        }

        if (started) {
            if (lastX <= firstX + 0.5) {
                CGFloat rightX = NSWidth(bounds);
                NSPoint p = line.currentPoint;
                [area lineToPoint:NSMakePoint(rightX, p.y)];
                [area lineToPoint:NSMakePoint(rightX, 0)];
            } else {
                [area lineToPoint:NSMakePoint(lastX, 0)];
            }
            [area closePath];
            [grad drawInBezierPath:area angle:-90.0];
            [accent setStroke];
            line.lineWidth = 1.5;
            line.lineJoinStyle = NSLineJoinStyleRound;
            [line stroke];
        }
    }

    // Inner subtle border
    [[NSColor colorWithWhite:1.0 alpha:0.08] setStroke];
    NSBezierPath *border = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 0.5, 0.5) xRadius:7 yRadius:7];
    border.lineWidth = 1.0;
    [border stroke];

    [NSGraphicsContext restoreGraphicsState];
}
@end

// MARK: - Memory Pressure Semicircle Gauge

@interface MSPressureGauge : NSView
@property unsigned long pressureState;
@end

@implementation MSPressureGauge
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    NSRect b = self.bounds;
    CGFloat radius = 32.0;
    CGFloat lineWidth = 7.0;
    NSPoint center = NSMakePoint(NSMidX(b), 28.0);

    NSBezierPath *gArc = [NSBezierPath bezierPath];
    [gArc appendBezierPathWithArcWithCenter:center radius:radius startAngle:180.0 endAngle:120.0 clockwise:YES];
    gArc.lineWidth = lineWidth;
    gArc.lineCapStyle = NSLineCapStyleRound;
    [ColorGreen() setStroke];
    [gArc stroke];

    NSBezierPath *rArc = [NSBezierPath bezierPath];
    [rArc appendBezierPathWithArcWithCenter:center radius:radius startAngle:60.0 endAngle:0.0 clockwise:YES];
    rArc.lineWidth = lineWidth;
    rArc.lineCapStyle = NSLineCapStyleRound;
    [ColorCompressed() setStroke];
    [rArc stroke];

    NSBezierPath *yArc = [NSBezierPath bezierPath];
    [yArc appendBezierPathWithArcWithCenter:center radius:radius startAngle:122.0 endAngle:58.0 clockwise:YES];
    yArc.lineWidth = lineWidth;
    yArc.lineCapStyle = NSLineCapStyleButt;
    [ColorYellow() setStroke];
    [yArc stroke];

    CGFloat angleDeg = 150.0;
    NSString *label = @"Normal";
    NSColor *labelColor = ColorGreen();
    switch (self.pressureState) {
        case DISPATCH_MEMORYPRESSURE_WARN:
            angleDeg = 90.0;
            label = @"Warning";
            labelColor = ColorYellow();
            break;
        case DISPATCH_MEMORYPRESSURE_CRITICAL:
            angleDeg = 30.0;
            label = @"Critical";
            labelColor = ColorCompressed();
            break;
        default:
            break;
    }

    CGFloat rad = angleDeg * (CGFloat)M_PI / 180.0;
    CGFloat perp = rad + (CGFloat)M_PI_2;
    CGFloat needleLen = radius - 5.5;
    CGFloat baseHalf = 2.6;
    NSPoint tip = NSMakePoint(center.x + cos(rad) * needleLen, center.y + sin(rad) * needleLen);
    NSPoint baseL = NSMakePoint(center.x + cos(perp) * baseHalf, center.y + sin(perp) * baseHalf);
    NSPoint baseR = NSMakePoint(center.x - cos(perp) * baseHalf, center.y - sin(perp) * baseHalf);

    NSBezierPath *needle = [NSBezierPath bezierPath];
    [needle moveToPoint:tip];
    [needle lineToPoint:baseL];
    [needle lineToPoint:baseR];
    [needle closePath];
    [ColorApp() setFill];
    [needle fill];

    NSBezierPath *hub = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(center.x - baseHalf, center.y - baseHalf, baseHalf * 2.0, baseHalf * 2.0)];
    [hub fill];

    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: labelColor,
    };
    NSSize textSize = [label sizeWithAttributes:attrs];
    [label drawAtPoint:NSMakePoint(NSMidX(b) - textSize.width / 2.0, 4.0) withAttributes:attrs];
}
@end

// MARK: - Segmented Donut Ring Gauge (Shared by CPU & RAM)

@interface MSDonutGauge : NSView
@property double seg1Ratio;
@property double seg2Ratio;
@property double seg3Ratio;
@property NSColor *seg1Color;
@property NSColor *seg2Color;
@property NSColor *seg3Color;
@property NSString *centerText;
@property NSString *subText;
@end

@implementation MSDonutGauge
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    NSRect b = self.bounds;
    CGFloat lineWidth = 7.5;
    CGFloat radius = MIN(NSWidth(b), NSHeight(b)) / 2.0 - lineWidth / 2.0 - 2.0;
    NSPoint center = NSMakePoint(NSMidX(b), NSMidY(b));

    NSBezierPath *track = [NSBezierPath bezierPath];
    [track appendBezierPathWithArcWithCenter:center radius:radius startAngle:0 endAngle:360 clockwise:NO];
    track.lineWidth = lineWidth;
    [ColorFree() setStroke];
    [track stroke];

    double ratios[3] = {self.seg1Ratio, self.seg2Ratio, self.seg3Ratio};
    NSColor *colors[3] = {
        self.seg1Color ?: ColorApp(),
        self.seg2Color ?: ColorWired(),
        self.seg3Color ?: ColorCompressed(),
    };
    CGFloat angle = 90.0;
    for (int i = 0; i < 3; i++) {
        double r = ratios[i];
        if (r <= 0.0005) continue;
        CGFloat sweep = (CGFloat)(r * 360.0);
        CGFloat endAngle = angle - sweep;
        NSBezierPath *seg = [NSBezierPath bezierPath];
        [seg appendBezierPathWithArcWithCenter:center radius:radius startAngle:angle endAngle:endAngle clockwise:YES];
        seg.lineWidth = lineWidth;
        seg.lineCapStyle = NSLineCapStyleButt;
        [colors[i] setStroke];
        [seg stroke];
        angle = endAngle;
    }

    NSString *text = self.centerText ?: @"—";
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:16 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: NSColor.whiteColor,
    };
    NSSize textSize = [text sizeWithAttributes:attrs];
    CGFloat yOffset = self.subText.length ? 5.0 : 0.0;
    [text drawAtPoint:NSMakePoint(center.x - textSize.width / 2.0, center.y - textSize.height / 2.0 + yOffset) withAttributes:attrs];

    if (self.subText.length) {
        NSDictionary *subAttrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:9.5 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: ColorMutedText(),
        };
        NSSize subSize = [self.subText sizeWithAttributes:subAttrs];
        [self.subText drawAtPoint:NSMakePoint(center.x - subSize.width / 2.0, center.y - textSize.height / 2.0 - 7.0) withAttributes:subAttrs];
    }
}
@end

// MARK: - Horizontal Segmented Bar

@interface MSSegmentedBar : NSView
@property double appRatio;
@property double wiredRatio;
@property double compressedRatio;
@end

@implementation MSSegmentedBar
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    NSRect b = self.bounds;
    CGFloat r = NSHeight(b) / 2.0;
    NSBezierPath *clip = [NSBezierPath bezierPathWithRoundedRect:b xRadius:r yRadius:r];
    [NSGraphicsContext saveGraphicsState];
    [clip addClip];

    [ColorFree() setFill];
    NSRectFill(b);

    CGFloat x = 0.0;
    CGFloat w = NSWidth(b);
    double ratios[3] = {self.appRatio, self.wiredRatio, self.compressedRatio};
    NSColor *colors[3] = {ColorApp(), ColorWired(), ColorCompressed()};
    for (int i = 0; i < 3; i++) {
        CGFloat segW = (CGFloat)(MAX(0.0, ratios[i]) * w);
        if (segW > 0.0) {
            [colors[i] setFill];
            NSRectFill(NSMakeRect(x, 0, segW, NSHeight(b)));
            x += segW;
        }
    }

    [NSGraphicsContext restoreGraphicsState];
}
@end

// MARK: - Core Mini Progress Bar

@interface MSCoreBar : NSView
@property double percent; // 0..100
@end

@implementation MSCoreBar
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    NSRect b = self.bounds;
    CGFloat r = NSHeight(b) / 2.0;
    NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:b xRadius:r yRadius:r];
    [ColorFree() setFill];
    [track fill];

    double clamped = fmax(0.0, fmin(100.0, isfinite(self.percent) ? self.percent : 0.0));
    CGFloat fillW = (CGFloat)(clamped / 100.0 * NSWidth(b));
    if (fillW > 1.0) {
        NSColor *fillColor = clamped >= 80.0 ? ColorCompressed() : (clamped >= 50.0 ? ColorWired() : ColorCyan());
        NSBezierPath *fill = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0, 0, fillW, NSHeight(b)) xRadius:r yRadius:r];
        [fillColor setFill];
        [fill fill];
    }
}
@end

// MARK: - Color Dot View

@interface MSColorDot : NSView
@property NSColor *dotColor;
@end

@implementation MSColorDot
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:2.5 yRadius:2.5];
    [self.dotColor setFill];
    [p fill];
}
@end

// MARK: - Main Delegate

@interface Macstats : NSObject <NSApplicationDelegate, NSPopoverDelegate>
@end

@implementation Macstats {
    void *_engine;
    NSStatusItem *_cpuStatus;
    NSStatusItem *_ramStatus;
    NSStatusItem *_fallbackStatus;
    NSPopover *_cpuPopover;
    NSPopover *_ramPopover;
    NSTimer *_timer;
    NSWindow *_settings;
    NSUserDefaults *_prefs;

    // CPU popover views
    MSDonutGauge *_cpuDonut;
    NSTextField *_cpuUserValue;
    NSTextField *_cpuSystemValue;
    NSTextField *_cpuIdleValue;
    NSTextField *_cpuCoresMeta;
    NSView *_cpuHistorySection;
    MSAreaGraph *_cpuHistoryGraph;
    NSView *_coresSection;
    NSStackView *_coreGridRows;
    NSScrollView *_coreScroll;
    NSMutableArray<MSCoreBar *> *_coreBars;
    NSMutableArray<NSTextField *> *_corePcts;

    // RAM popover views
    MSPressureGauge *_pressureGauge;
    MSDonutGauge *_ramDonut;
    NSView *_ramHistorySection;
    MSAreaGraph *_ramHistoryGraph;
    NSTextField *_usedValue;
    MSSegmentedBar *_usageBar;
    NSTextField *_appValue;
    NSTextField *_wiredValue;
    NSTextField *_compressedValue;
    NSTextField *_freeValue;
    NSView *_swapRow;
    NSTextField *_swapValue;
    NSMutableArray<MSProcessRowView *> *_processRowViews;
    NSMutableArray<NSImageView *> *_processIcons;
    NSMutableArray<NSTextField *> *_processNames;
    NSMutableArray<NSTextField *> *_processUsages;
    NSMutableDictionary<NSNumber *, NSImage *> *_iconCache;
    NSImage *_genericIcon;
    NSImage *_cpuSymbol;
    NSImage *_ramSymbol;
    const MSProcessMemory *_processRows;
    NSInteger _processCount;

    // Settings views
    NSSwitch *_login;
    NSTextField *_loginMessage;
    NSMutableDictionary<NSString *, NSControl *> *_controls;

    dispatch_source_t _pressureSource;
    id _globalClickMonitor;
    id _localKeyMonitor;
    unsigned long _pressureState;
    BOOL _sleeping, _inactive;
    double _interval;
    double _nextSwap;
    Snapshot _snapshot;
    NSInteger _lastCpu, _lastMemory;
    NSInteger _lastOrder;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    _engine = ms_create();
    _prefs = NSUserDefaults.standardUserDefaults;
    [_prefs registerDefaults:@{@"cpu":@0, @"memory":@0, @"interval":@1, @"adaptive":@YES,
      @"cores":@YES, @"pressure":@YES, @"swap":@YES, @"cpuHistory":@YES, @"memoryHistory":@YES,
      @"style":@0, @"precision":@0, @"order":@0, @"memoryFormat":@0, @"separator":@YES,
      @"duration":@1, @"cpuLabel":@"CPU", @"memoryLabel":@"RAM"}];
    _lastCpu = _lastMemory = NSIntegerMin;
    _lastOrder = -1;
    _iconCache = [NSMutableDictionary dictionary];
    _genericIcon = [NSImage imageWithSystemSymbolName:@"cube.fill" accessibilityDescription:nil];
    _genericIcon.size = NSMakeSize(15, 15);
    NSImageSymbolConfiguration *barSymCfg = [NSImageSymbolConfiguration configurationWithPointSize:13.0 weight:NSFontWeightMedium];
    _cpuSymbol = [[NSImage imageWithSystemSymbolName:@"cpu" accessibilityDescription:@"CPU"] imageWithSymbolConfiguration:barSymCfg];
    _cpuSymbol.template = YES;
    _ramSymbol = [[NSImage imageWithSystemSymbolName:@"memorychip" accessibilityDescription:@"RAM"] imageWithSymbolConfiguration:barSymCfg];
    _ramSymbol.template = YES;

    [self syncStatusItems];

    NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
    [workspace addObserver:self selector:@selector(sleep:) name:NSWorkspaceWillSleepNotification object:nil];
    [workspace addObserver:self selector:@selector(wake:) name:NSWorkspaceDidWakeNotification object:nil];
    [workspace addObserver:self selector:@selector(inactive:) name:NSWorkspaceSessionDidResignActiveNotification object:nil];
    [workspace addObserver:self selector:@selector(active:) name:NSWorkspaceSessionDidBecomeActiveNotification object:nil];
    [workspace addObserver:self selector:@selector(appActivated:) name:NSWorkspaceDidActivateApplicationNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(power:) name:NSProcessInfoPowerStateDidChangeNotification object:nil];
    [self schedule];
}

- (NSInteger)choice:(NSString *)key maximum:(NSInteger)max fallback:(NSInteger)fallback {
    id value = [_prefs objectForKey:key];
    if (![value isKindOfClass:NSNumber.class]) return fallback;
    NSInteger n = [value integerValue];
    return n >= 0 && n <= max ? n : fallback;
}

- (BOOL)flag:(NSString *)key { return [self choice:key maximum:1 fallback:1] != 0; }
- (BOOL)option:(NSString *)key { return [self choice:key maximum:1 fallback:0] != 0; }
- (NSInteger)module:(NSString *)key { return [self choice:key maximum:2 fallback:0]; }

- (NSStatusItem *)createStatusItemWithAction:(SEL)action label:(NSString *)label {
    NSStatusItem *item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    item.button.font = [NSFont monospacedDigitSystemFontOfSize:12.5 weight:NSFontWeightMedium];
    item.button.imagePosition = NSImageLeft;
    item.button.target = self;
    item.button.action = action;
    [item.button setAccessibilityLabel:label];
    return item;
}

- (void)removeStatusItem:(NSStatusItem * __strong *)slot {
    if (*slot) {
        [NSStatusBar.systemStatusBar removeStatusItem:*slot];
        *slot = nil;
    }
}

- (void)syncStatusItems {
    BOOL showCpu = [self module:@"cpu"] == 0;
    BOOL showRam = [self module:@"memory"] == 0;
    NSInteger order = [self option:@"order"] ? 1 : 0;

    if (showCpu && showRam && _lastOrder != order) {
        [self removeStatusItem:&_cpuStatus];
        [self removeStatusItem:&_ramStatus];
    }
    _lastOrder = order;

    if (!showCpu) [self removeStatusItem:&_cpuStatus];
    if (!showRam) [self removeStatusItem:&_ramStatus];

    if (showCpu && showRam) {
        if (order == 0) {
            if (!_ramStatus) _ramStatus = [self createStatusItemWithAction:@selector(toggleRamPopover:) label:@"Macstats RAM"];
            if (!_cpuStatus) _cpuStatus = [self createStatusItemWithAction:@selector(toggleCpuPopover:) label:@"Macstats CPU"];
        } else {
            if (!_cpuStatus) _cpuStatus = [self createStatusItemWithAction:@selector(toggleCpuPopover:) label:@"Macstats CPU"];
            if (!_ramStatus) _ramStatus = [self createStatusItemWithAction:@selector(toggleRamPopover:) label:@"Macstats RAM"];
        }
    } else {
        if (showCpu && !_cpuStatus) {
            _cpuStatus = [self createStatusItemWithAction:@selector(toggleCpuPopover:) label:@"Macstats CPU"];
        }
        if (showRam && !_ramStatus) {
            _ramStatus = [self createStatusItemWithAction:@selector(toggleRamPopover:) label:@"Macstats RAM"];
        }
    }

    if (!showCpu && !showRam) {
        if (!_fallbackStatus) {
            _fallbackStatus = [self createStatusItemWithAction:@selector(toggleFallback:) label:@"Macstats"];
            _fallbackStatus.button.title = @"Macstats";
        }
    } else {
        [self removeStatusItem:&_fallbackStatus];
    }
}

- (void)power:(NSNotification *)note {
    (void)note;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self schedule]; });
        return;
    }
    [self schedule];
}
- (void)sleep:(NSNotification *)note {
    (void)note;
    _sleeping = YES;
    ms_reset(_engine);
    [self schedule];
}
- (void)wake:(NSNotification *)note {
    (void)note;
    _sleeping = NO;
    _nextSwap = 0;
    [self schedule];
}
- (void)inactive:(NSNotification *)note { (void)note; _inactive = YES; [self schedule]; }
- (void)active:(NSNotification *)note { (void)note; _inactive = NO; [self schedule]; }

- (void)monitorPressure:(BOOL)enabled {
    if (enabled == (_pressureSource != nil)) return;
    if (!enabled) {
        dispatch_source_cancel(_pressureSource);
        _pressureSource = nil;
        _pressureState = 0;
        return;
    }
    _pressureSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
        DISPATCH_MEMORYPRESSURE_NORMAL | DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL,
        dispatch_get_main_queue());
    if (!_pressureSource) return;
    __weak Macstats *weakSelf = self;
    dispatch_source_set_event_handler(_pressureSource, ^{ [weakSelf pressureChanged]; });
    dispatch_resume(_pressureSource);
}

- (void)pressureChanged {
    if (!_pressureSource) return;
    unsigned long flags = dispatch_source_get_data(_pressureSource);
    _pressureState = flags & DISPATCH_MEMORYPRESSURE_CRITICAL ? DISPATCH_MEMORYPRESSURE_CRITICAL :
        flags & DISPATCH_MEMORYPRESSURE_WARN ? DISPATCH_MEMORYPRESSURE_WARN :
        flags & DISPATCH_MEMORYPRESSURE_NORMAL ? DISPATCH_MEMORYPRESSURE_NORMAL : 0;
    if (_ramPopover.shown) [self updatePressure];
    else if (_pressureState == DISPATCH_MEMORYPRESSURE_CRITICAL) [self discardPopovers];
}

- (void)schedule {
    [_timer invalidate];
    _timer = nil;
    [self syncStatusItems];
    BOOL cpuOpen = _cpuPopover.shown;
    BOOL ramOpen = _ramPopover.shown;
    BOOL open = cpuOpen || ramOpen;
    NSInteger cpu = [self module:@"cpu"], memory = [self module:@"memory"];
    [self monitorPressure:!_sleeping && memory != 2 && [self flag:@"pressure"] && (ramOpen || memory == 0)];
    _interval = ms_interval((size_t)[self choice:@"interval" maximum:4 fallback:1], [self flag:@"adaptive"],
        open, NSProcessInfo.processInfo.lowPowerModeEnabled, _inactive);
    if (_sleeping || !_engine) return;
    [self tick:nil];
    BOOL needsSamples = cpu == 0 || memory == 0 || (cpuOpen && cpu == 1) || (ramOpen && memory == 1) ||
        (cpu == 1 && [self flag:@"cpuHistory"]) || (memory == 1 && [self flag:@"memoryHistory"]);
    if (!needsSamples) return;
    _timer = [NSTimer timerWithTimeInterval:_interval target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    _timer.tolerance = _interval * 0.15;
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (NSString *)percent:(double)value {
    if (!isfinite(value)) return @"—";
    return [self option:@"precision"] ? [NSString localizedStringWithFormat:@"%.1f%%", value] :
                                     [NSString localizedStringWithFormat:@"%.0f%%", value];
}

- (NSString *)label:(NSString *)key fallback:(NSString *)fallback {
    NSString *value = [_prefs stringForKey:key] ?: fallback;
    return value.length > 16 ? [value substringWithRange:[value rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 16)]] : value;
}

- (void)updateStatus {
    BOOL showCpu = [self module:@"cpu"] == 0;
    BOOL showMemory = [self module:@"memory"] == 0;
    BOOL used = [self option:@"memoryFormat"];
    double factor = [self option:@"precision"] ? 10 : 1;
    double memory = used ? (double)_snapshot.memory.used / 1073741824.0 :
        100.0 * _snapshot.memory.used / MAX(_snapshot.memory.total, 1);
    NSInteger cpuKey = showCpu && _snapshot.cpuValid ? (NSInteger)llround(_snapshot.cpu.busy * factor) : -1;
    NSInteger memoryKey = showMemory && _snapshot.memoryValid ? (NSInteger)llround(memory * (used ? 10 : factor)) : -1;
    if (_lastCpu == cpuKey && _lastMemory == memoryKey) return;
    _lastCpu = cpuKey;
    _lastMemory = memoryKey;

    NSInteger style = [self choice:@"style" maximum:4 fallback:0];
    BOOL useIcon = (style == 0);
    NSString *cpuLabel = @[@"", @"CPU", @"C", @"", [self label:@"cpuLabel" fallback:@"CPU"]][style];
    NSString *memoryLabel = @[@"", @"RAM", @"M", @"", [self label:@"memoryLabel" fallback:@"RAM"]][style];

    if (showCpu && _cpuStatus) {
        NSString *cpuText = [self percent:_snapshot.cpuValid ? _snapshot.cpu.busy : NAN];
        if (cpuLabel.length) cpuText = [NSString stringWithFormat:@"%@ %@", cpuLabel, cpuText];
        NSImage *img = useIcon ? _cpuSymbol : nil;
        if (_cpuStatus.button.image != img) _cpuStatus.button.image = img;
        if (![_cpuStatus.button.title isEqualToString:cpuText]) {
            _cpuStatus.button.title = cpuText;
            [_cpuStatus.button setAccessibilityLabel:[@"Macstats CPU " stringByAppendingString:cpuText]];
        }
    }
    if (showMemory && _ramStatus) {
        NSString *memoryText = !_snapshot.memoryValid ? @"—" : used ? GiB(_snapshot.memory.used) : [self percent:memory];
        if (memoryLabel.length) memoryText = [NSString stringWithFormat:@"%@ %@", memoryLabel, memoryText];
        NSImage *img = useIcon ? _ramSymbol : nil;
        if (_ramStatus.button.image != img) _ramStatus.button.image = img;
        if (![_ramStatus.button.title isEqualToString:memoryText]) {
            _ramStatus.button.title = memoryText;
            [_ramStatus.button setAccessibilityLabel:[@"Macstats RAM " stringByAppendingString:memoryText]];
        }
    }
}

- (void)tick:(NSTimer *)timer {
    (void)timer;
    BOOL cpuOpen = _cpuPopover.shown;
    BOOL ramOpen = _ramPopover.shown;
    NSInteger cpu = [self module:@"cpu"], memory = [self module:@"memory"];
    BOOL cpuHistory = [self flag:@"cpuHistory"], memoryHistory = [self flag:@"memoryHistory"];
    double time = NSProcessInfo.processInfo.systemUptime;
    BOOL swap = ramOpen && memory != 2 && [self flag:@"swap"] && time >= _nextSwap;
    Swap previousSwap = _snapshot.swap;
    BOOL previousValid = _snapshot.swapValid;
    ms_sample(_engine,
              cpu == 0 || (cpu == 1 && (cpuOpen || cpuHistory)),
              memory == 0 || (memory == 1 && (ramOpen || memoryHistory)),
              cpuOpen && [self flag:@"cores"],
              swap, cpuHistory, memoryHistory, time, _interval * 1.8, &_snapshot);
    if (swap) _nextSwap = time + 10;
    else { _snapshot.swap = previousSwap; _snapshot.swapValid = previousValid; }
    [self updateStatus];
    if (cpuOpen) [self updateCpuPopover];
    if (ramOpen) {
        _processCount = memory != 2 ? (NSInteger)ms_processes(_engine, &_processRows) : 0;
        [self updateRamPopover];
    }
}

// MARK: - Shared Glass UI Builders

- (NSStackView *)stackWithSpacing:(CGFloat)spacing {
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = spacing;
    return stack;
}

- (NSVisualEffectView *)makeGlassCanvasWithMaterial:(NSVisualEffectMaterial)material {
    NSVisualEffectView *fx = [[NSVisualEffectView alloc] initWithFrame:NSZeroRect];
    fx.material = material;
    fx.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    fx.state = NSVisualEffectStateActive;
    fx.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    fx.translatesAutoresizingMaskIntoConstraints = NO;
    return fx;
}

- (MSGlassCard *)wrapInCard:(NSView *)content padding:(NSEdgeInsets)insets width:(CGFloat)width {
    MSGlassCard *card = [[MSGlassCard alloc] initWithFrame:NSZeroRect];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [card.widthAnchor constraintEqualToConstant:width],
        [content.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:insets.left],
        [content.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-insets.right],
        [content.topAnchor constraintEqualToAnchor:card.topAnchor constant:insets.top],
        [content.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-insets.bottom],
    ]];
    return card;
}

- (NSButton *)headerIconButton:(NSString *)symbol tooltip:(NSString *)tooltip action:(SEL)action {
    NSImage *img = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tooltip];
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:13.5 weight:NSFontWeightMedium];
    img = [img imageWithSymbolConfiguration:cfg];
    MSHoverButton *btn = [[MSHoverButton alloc] initWithFrame:NSZeroRect];
    btn.image = img;
    btn.target = self;
    btn.action = action;
    btn.bordered = NO;
    btn.bezelStyle = NSBezelStyleInline;
    btn.toolTip = tooltip;
    btn.contentTintColor = ColorMutedText();
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [btn.widthAnchor constraintEqualToConstant:26],
        [btn.heightAnchor constraintEqualToConstant:26]]];
    return btn;
}

- (NSView *)makeHeaderWithTitle:(NSString *)title width:(CGFloat)width {
    NSView *bar = [[NSView alloc] initWithFrame:NSZeroRect];
    bar.translatesAutoresizingMaskIntoConstraints = NO;

    NSButton *left = [self headerIconButton:@"chart.bar.fill" tooltip:@"Open Activity Monitor" action:@selector(openActivityMonitor:)];
    NSTextField *label = [NSTextField labelWithString:title];
    label.font = [NSFont systemFontOfSize:14.5 weight:NSFontWeightSemibold];
    label.textColor = NSColor.whiteColor;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    NSButton *right = [self headerIconButton:@"command" tooltip:@"Menu" action:@selector(showHeaderMenu:)];

    [bar addSubview:left];
    [bar addSubview:label];
    [bar addSubview:right];

    [NSLayoutConstraint activateConstraints:@[
        [bar.widthAnchor constraintEqualToConstant:width],
        [bar.heightAnchor constraintEqualToConstant:26],
        [left.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor],
        [left.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [label.centerXAnchor constraintEqualToAnchor:bar.centerXAnchor],
        [label.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [right.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor],
        [right.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
    ]];
    return bar;
}

- (NSTextField *)makeSectionLabel:(NSString *)title {
    NSTextField *label = [NSTextField labelWithString:title];
    label.font = [NSFont systemFontOfSize:10.0 weight:NSFontWeightSemibold];
    label.textColor = ColorMutedText();
    return label;
}

- (NSView *)makeHairlineWidth:(CGFloat)width {
    NSBox *line = [[NSBox alloc] initWithFrame:NSZeroRect];
    line.boxType = NSBoxCustom;
    line.borderWidth = 0;
    line.fillColor = ColorDivider();
    line.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [line.widthAnchor constraintEqualToConstant:width],
        [line.heightAnchor constraintEqualToConstant:1]]];
    return line;
}

- (NSView *)makeKeyValueRow:(NSString *)title dotColor:(NSColor *)dotColor width:(CGFloat)width outValue:(NSTextField * __strong *)outValue {
    NSView *row = [[NSView alloc] initWithFrame:NSZeroRect];
    row.translatesAutoresizingMaskIntoConstraints = NO;

    NSTextField *name = [NSTextField labelWithString:title];
    name.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];
    name.textColor = ColorSecondaryText();
    name.translatesAutoresizingMaskIntoConstraints = NO;

    NSTextField *val = [NSTextField labelWithString:@"—"];
    val.font = [NSFont monospacedDigitSystemFontOfSize:12.0 weight:NSFontWeightSemibold];
    val.textColor = NSColor.whiteColor;
    val.alignment = NSTextAlignmentRight;
    val.translatesAutoresizingMaskIntoConstraints = NO;
    *outValue = val;

    [row addSubview:name];
    [row addSubview:val];

    NSMutableArray<NSLayoutConstraint *> *c = [NSMutableArray arrayWithArray:@[
        [row.widthAnchor constraintEqualToConstant:width],
        [row.heightAnchor constraintEqualToConstant:17],
        [name.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [val.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [val.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
    ]];

    if (dotColor) {
        MSColorDot *dot = [[MSColorDot alloc] initWithFrame:NSZeroRect];
        dot.dotColor = dotColor;
        dot.translatesAutoresizingMaskIntoConstraints = NO;
        [row addSubview:dot];
        [c addObjectsFromArray:@[
            [dot.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
            [dot.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [dot.widthAnchor constraintEqualToConstant:9],
            [dot.heightAnchor constraintEqualToConstant:9],
            [name.leadingAnchor constraintEqualToAnchor:dot.trailingAnchor constant:7],
        ]];
    } else {
        [c addObject:[name.leadingAnchor constraintEqualToAnchor:row.leadingAnchor]];
    }

    [NSLayoutConstraint activateConstraints:c];
    return row;
}

- (void)openActivityMonitor:(id)sender {
    (void)sender;
    [_cpuPopover close];
    [_ramPopover close];
    NSURL *url = [NSURL fileURLWithPath:@"/System/Applications/Utilities/Activity Monitor.app"];
    [NSWorkspace.sharedWorkspace openApplicationAtURL:url
                                        configuration:[NSWorkspaceOpenConfiguration configuration]
                                    completionHandler:nil];
}

- (void)showHeaderMenu:(NSButton *)sender {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *settings = [[NSMenuItem alloc] initWithTitle:@"Settings…" action:@selector(showSettings:) keyEquivalent:@","];
    settings.target = self;
    [menu addItem:settings];
    NSMenuItem *about = [[NSMenuItem alloc] initWithTitle:@"About Macstats" action:@selector(about:) keyEquivalent:@""];
    about.target = self;
    [menu addItem:about];
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"Quit Macstats" action:@selector(terminate:) keyEquivalent:@"q"];
    quit.target = NSApp;
    [menu addItem:quit];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 4) inView:sender];
}

// MARK: - Process Icon & Actions

- (NSImage *)iconForPid:(int32_t)pid {
    NSNumber *key = @(pid);
    NSImage *cached = _iconCache[key];
    if (cached) return cached;

    NSImage *icon = nil;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (app && app.icon) {
        icon = app.icon;
    } else {
        char pathBuf[PROC_PIDPATHINFO_MAXSIZE];
        if (proc_pidpath(pid, pathBuf, sizeof(pathBuf)) > 0) {
            NSString *path = [NSString stringWithUTF8String:pathBuf];
            if (path.length > 0) {
                NSRange appRange = [path rangeOfString:@".app/"];
                NSString *target = appRange.location != NSNotFound
                    ? [path substringToIndex:appRange.location + 4]
                    : path;
                icon = [NSWorkspace.sharedWorkspace iconForFile:target];
            }
        }
    }
    if (!icon) icon = _genericIcon;
    _iconCache[key] = icon;
    return icon;
}

- (void)processRowClicked:(MSProcessRowView *)row {
    int32_t pid = row.pid;
    NSString *name = row.processName ?: @"Unknown";
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];

    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (app && app.activationPolicy == NSApplicationActivationPolicyRegular) {
        NSMenuItem *activate = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"Switch to %@", name]
                                                          action:@selector(activateProcessItem:)
                                                   keyEquivalent:@""];
        activate.target = self;
        activate.tag = pid;
        [menu addItem:activate];
    }

    char pathBuf[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(pid, pathBuf, sizeof(pathBuf)) > 0) {
        NSString *path = [NSString stringWithUTF8String:pathBuf];
        if (path.length > 0) {
            NSRange appRange = [path rangeOfString:@".app/"];
            NSString *target = appRange.location != NSNotFound
                ? [path substringToIndex:appRange.location + 4]
                : path;
            NSMenuItem *reveal = [[NSMenuItem alloc] initWithTitle:@"Reveal in Finder"
                                                            action:@selector(revealProcessItem:)
                                                     keyEquivalent:@""];
            reveal.target = self;
            reveal.representedObject = target;
            [menu addItem:reveal];
        }
    }

    NSMenuItem *copy = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"Copy \"%@\" (PID %d)", name, pid]
                                                  action:@selector(copyProcessItem:)
                                           keyEquivalent:@""];
    copy.target = self;
    copy.representedObject = [NSString stringWithFormat:@"%@ (PID %d)", name, pid];
    [menu addItem:copy];

    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(18, 0) inView:row];
}

- (void)activateProcessItem:(NSMenuItem *)item {
    [_ramPopover close];
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:(pid_t)item.tag];
    if (app) [app activateWithOptions:NSApplicationActivateAllWindows];
}

- (void)revealProcessItem:(NSMenuItem *)item {
    NSString *path = item.representedObject;
    if (!path.length) return;
    [_ramPopover close];
    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:path]]];
}

- (void)copyProcessItem:(NSMenuItem *)item {
    NSString *text = item.representedObject;
    if (!text.length) return;
    NSPasteboard *pb = NSPasteboard.generalPasteboard;
    [pb clearContents];
    [pb setString:text forType:NSPasteboardTypeString];
}

// MARK: - CPU Popover (Dark Frosted Glass)

- (void)makeCpuPopover {
    _cpuPopover = [[NSPopover alloc] init];
    _cpuPopover.behavior = NSPopoverBehaviorTransient;
    _cpuPopover.animates = NO;
    _cpuPopover.delegate = self;
    _cpuPopover.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];

    NSVisualEffectView *canvas = [self makeGlassCanvasWithMaterial:NSVisualEffectMaterialPopover];
    NSStackView *body = [self stackWithSpacing:10];
    body.edgeInsets = NSEdgeInsetsMake(10, 12, 12, 12);
    body.translatesAutoresizingMaskIntoConstraints = NO;

    // 1. Header
    [body addArrangedSubview:[self makeHeaderWithTitle:@"CPU" width:kPopoverContentWidth]];

    // 2. Hero Card: Donut + User/System/Idle breakdown
    _cpuDonut = [[MSDonutGauge alloc] initWithFrame:NSZeroRect];
    _cpuDonut.seg1Color = ColorCyan();
    _cpuDonut.seg2Color = ColorWired();
    _cpuDonut.seg3Color = NSColor.clearColor;
    _cpuDonut.subText = @"LOAD";
    _cpuDonut.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [_cpuDonut.widthAnchor constraintEqualToConstant:84],
        [_cpuDonut.heightAnchor constraintEqualToConstant:84]]];

    NSStackView *cpuStats = [self stackWithSpacing:6];
    [cpuStats addArrangedSubview:[self makeKeyValueRow:@"User:" dotColor:ColorCyan() width:154 outValue:&_cpuUserValue]];
    [cpuStats addArrangedSubview:[self makeKeyValueRow:@"System:" dotColor:ColorWired() width:154 outValue:&_cpuSystemValue]];
    [cpuStats addArrangedSubview:[self makeKeyValueRow:@"Idle:" dotColor:ColorFree() width:154 outValue:&_cpuIdleValue]];
    _cpuCoresMeta = [NSTextField labelWithString:@"—"];
    _cpuCoresMeta.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightMedium];
    _cpuCoresMeta.textColor = ColorMutedText();
    [cpuStats addArrangedSubview:_cpuCoresMeta];

    NSStackView *heroRow = [NSStackView stackViewWithViews:@[_cpuDonut, cpuStats]];
    heroRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    heroRow.alignment = NSLayoutAttributeCenterY;
    heroRow.spacing = 14;
    [body addArrangedSubview:[self wrapInCard:heroRow padding:NSEdgeInsetsMake(10, 12, 10, 12) width:kPopoverContentWidth]];

    // 3. Usage History Card
    NSStackView *histInner = [self stackWithSpacing:6];
    [histInner addArrangedSubview:[self makeSectionLabel:@"USAGE HISTORY"]];
    _cpuHistoryGraph = [[MSAreaGraph alloc] initWithFrame:NSZeroRect];
    _cpuHistoryGraph.engine = _engine;
    _cpuHistoryGraph.cpu = YES;
    _cpuHistoryGraph.translatesAutoresizingMaskIntoConstraints = NO;
    [_cpuHistoryGraph setAccessibilityElement:YES];
    [_cpuHistoryGraph setAccessibilityRole:NSAccessibilityImageRole];
    [_cpuHistoryGraph setAccessibilityLabel:@"CPU utilization history"];
    [histInner addArrangedSubview:_cpuHistoryGraph];
    [NSLayoutConstraint activateConstraints:@[
        [_cpuHistoryGraph.widthAnchor constraintEqualToConstant:kCardInnerWidth],
        [_cpuHistoryGraph.heightAnchor constraintEqualToConstant:72]]];
    _cpuHistorySection = [self wrapInCard:histInner padding:NSEdgeInsetsMake(9, 12, 10, 12) width:kPopoverContentWidth];
    [body addArrangedSubview:_cpuHistorySection];

    // 4. Cores 2-Column Grid Card
    NSStackView *coresInner = [self stackWithSpacing:6];
    [coresInner addArrangedSubview:[self makeSectionLabel:@"LOGICAL CORES"]];
    _coreGridRows = [self stackWithSpacing:5];
    _coreGridRows.translatesAutoresizingMaskIntoConstraints = NO;

    _coreScroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _coreScroll.drawsBackground = NO;
    _coreScroll.hasVerticalScroller = YES;
    _coreScroll.autohidesScrollers = YES;
    _coreScroll.documentView = _coreGridRows;
    _coreScroll.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [_coreGridRows.leadingAnchor constraintEqualToAnchor:_coreScroll.contentView.leadingAnchor],
        [_coreGridRows.topAnchor constraintEqualToAnchor:_coreScroll.contentView.topAnchor],
        [_coreGridRows.widthAnchor constraintEqualToAnchor:_coreScroll.contentView.widthAnchor],
        [_coreScroll.widthAnchor constraintEqualToConstant:kCardInnerWidth],
        [_coreScroll.heightAnchor constraintEqualToConstant:112]]];
    [_coreScroll setAccessibilityLabel:@"Logical CPU utilization"];
    [coresInner addArrangedSubview:_coreScroll];
    _coresSection = [self wrapInCard:coresInner padding:NSEdgeInsetsMake(9, 12, 10, 12) width:kPopoverContentWidth];
    [body addArrangedSubview:_coresSection];

    _coreBars = [NSMutableArray array];
    _corePcts = [NSMutableArray array];

    [canvas addSubview:body];
    [NSLayoutConstraint activateConstraints:@[
        [canvas.widthAnchor constraintEqualToConstant:kPopoverWidth],
        [body.leadingAnchor constraintEqualToAnchor:canvas.leadingAnchor],
        [body.trailingAnchor constraintEqualToAnchor:canvas.trailingAnchor],
        [body.topAnchor constraintEqualToAnchor:canvas.topAnchor],
        [body.bottomAnchor constraintEqualToAnchor:canvas.bottomAnchor],
    ]];

    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = canvas;
    _cpuPopover.contentViewController = controller;
}

- (NSView *)makeCoreCell:(size_t)index barOut:(MSCoreBar * __strong *)barOut pctOut:(NSTextField * __strong *)pctOut {
    NSView *cell = [[NSView alloc] initWithFrame:NSZeroRect];
    cell.translatesAutoresizingMaskIntoConstraints = NO;

    NSTextField *lbl = [NSTextField labelWithString:[NSString stringWithFormat:@"C%zu", index + 1]];
    lbl.font = [NSFont monospacedDigitSystemFontOfSize:10.5 weight:NSFontWeightMedium];
    lbl.textColor = ColorMutedText();
    lbl.translatesAutoresizingMaskIntoConstraints = NO;

    MSCoreBar *bar = [[MSCoreBar alloc] initWithFrame:NSZeroRect];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    *barOut = bar;

    NSTextField *pct = [NSTextField labelWithString:@"0%"];
    pct.font = [NSFont monospacedDigitSystemFontOfSize:10.5 weight:NSFontWeightMedium];
    pct.textColor = ColorSecondaryText();
    pct.alignment = NSTextAlignmentRight;
    pct.translatesAutoresizingMaskIntoConstraints = NO;
    *pctOut = pct;

    [cell addSubview:lbl];
    [cell addSubview:bar];
    [cell addSubview:pct];

    [NSLayoutConstraint activateConstraints:@[
        [cell.widthAnchor constraintEqualToConstant:122],
        [cell.heightAnchor constraintEqualToConstant:16],
        [lbl.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor],
        [lbl.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        [lbl.widthAnchor constraintEqualToConstant:24],
        [pct.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor],
        [pct.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        [pct.widthAnchor constraintEqualToConstant:30],
        [bar.leadingAnchor constraintEqualToAnchor:lbl.trailingAnchor constant:4],
        [bar.trailingAnchor constraintEqualToAnchor:pct.leadingAnchor constant:-5],
        [bar.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        [bar.heightAnchor constraintEqualToConstant:5.5],
    ]];
    return cell;
}

- (void)updateCpuPopover {
    Load load = _snapshot.cpu;
    if (_snapshot.cpuValid) {
        _cpuDonut.seg1Ratio = load.user / 100.0;
        _cpuDonut.seg2Ratio = load.system / 100.0;
        _cpuDonut.seg3Ratio = 0.0;
        _cpuDonut.centerText = [NSString stringWithFormat:@"%.0f%%", load.busy];
        _cpuUserValue.stringValue = [self percent:load.user];
        _cpuSystemValue.stringValue = [self percent:load.system];
        _cpuIdleValue.stringValue = [self percent:load.idle];
    } else {
        _cpuDonut.seg1Ratio = _cpuDonut.seg2Ratio = _cpuDonut.seg3Ratio = 0.0;
        _cpuDonut.centerText = @"—";
        _cpuUserValue.stringValue = @"—";
        _cpuSystemValue.stringValue = @"—";
        _cpuIdleValue.stringValue = @"—";
    }
    _cpuDonut.needsDisplay = YES;

    if (_snapshot.physical && _snapshot.logical) {
        _cpuCoresMeta.stringValue = [NSString stringWithFormat:@"%u physical · %u logical cores",
            _snapshot.physical, _snapshot.logical];
    } else {
        _cpuCoresMeta.stringValue = @"";
    }

    BOOL showCores = [self flag:@"cores"];
    _coresSection.hidden = !showCores;
    if (showCores) {
        const double *values;
        size_t count = ms_cores(_engine, &values);
        if (_coreBars.count != count) {
            for (NSView *r in [_coreGridRows.arrangedSubviews copy]) [r removeFromSuperview];
            [_coreBars removeAllObjects];
            [_corePcts removeAllObjects];
            for (size_t i = 0; i < count; i += 2) {
                MSCoreBar *barA = nil;
                NSTextField *pctA = nil;
                NSView *cellA = [self makeCoreCell:i barOut:&barA pctOut:&pctA];
                [_coreBars addObject:barA];
                [_corePcts addObject:pctA];

                NSView *rowView;
                if (i + 1 < count) {
                    MSCoreBar *barB = nil;
                    NSTextField *pctB = nil;
                    NSView *cellB = [self makeCoreCell:i + 1 barOut:&barB pctOut:&pctB];
                    [_coreBars addObject:barB];
                    [_corePcts addObject:pctB];
                    NSStackView *pair = [NSStackView stackViewWithViews:@[cellA, cellB]];
                    pair.orientation = NSUserInterfaceLayoutOrientationHorizontal;
                    pair.spacing = 12;
                    rowView = pair;
                } else {
                    rowView = cellA;
                }
                [_coreGridRows addArrangedSubview:rowView];
            }
        }
        for (size_t i = 0; i < count; i++) {
            double v = values[i];
            MSCoreBar *bar = _coreBars[i];
            NSTextField *pct = _corePcts[i];
            if (isfinite(v)) {
                bar.percent = v;
                pct.stringValue = [NSString stringWithFormat:@"%.0f%%", v];
            } else {
                bar.percent = 0;
                pct.stringValue = @"—";
            }
            bar.needsDisplay = YES;
        }
    }

    NSInteger duration = [self choice:@"duration" maximum:2 fallback:1];
    double seconds[] = {60, 300, 900};
    _cpuHistorySection.hidden = ![self flag:@"cpuHistory"];
    _cpuHistoryGraph.duration = seconds[duration];
    if (!_cpuHistorySection.hidden) _cpuHistoryGraph.needsDisplay = YES;

    [_cpuPopover.contentViewController.view layoutSubtreeIfNeeded];
    _cpuPopover.contentSize = _cpuPopover.contentViewController.view.fittingSize;
}

// MARK: - RAM Popover (Dark Frosted Glass)

- (void)makeRamPopover {
    _ramPopover = [[NSPopover alloc] init];
    _ramPopover.behavior = NSPopoverBehaviorTransient;
    _ramPopover.animates = NO;
    _ramPopover.delegate = self;
    _ramPopover.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];

    NSVisualEffectView *canvas = [self makeGlassCanvasWithMaterial:NSVisualEffectMaterialPopover];
    NSStackView *body = [self stackWithSpacing:10];
    body.edgeInsets = NSEdgeInsetsMake(10, 12, 12, 12);
    body.translatesAutoresizingMaskIntoConstraints = NO;

    // 1. Header bar
    [body addArrangedSubview:[self makeHeaderWithTitle:@"RAM" width:kPopoverContentWidth]];

    // 2. Hero Card: Pressure + Donut
    _pressureGauge = [[MSPressureGauge alloc] initWithFrame:NSZeroRect];
    _pressureGauge.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [_pressureGauge.widthAnchor constraintEqualToConstant:92],
        [_pressureGauge.heightAnchor constraintEqualToConstant:84]]];

    _ramDonut = [[MSDonutGauge alloc] initWithFrame:NSZeroRect];
    _ramDonut.seg1Color = ColorApp();
    _ramDonut.seg2Color = ColorWired();
    _ramDonut.seg3Color = ColorCompressed();
    _ramDonut.subText = @"USED";
    _ramDonut.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [_ramDonut.widthAnchor constraintEqualToConstant:84],
        [_ramDonut.heightAnchor constraintEqualToConstant:84]]];

    NSStackView *gauges = [NSStackView stackViewWithViews:@[_pressureGauge, _ramDonut]];
    gauges.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    gauges.alignment = NSLayoutAttributeCenterY;
    gauges.spacing = 24;
    gauges.translatesAutoresizingMaskIntoConstraints = NO;

    NSView *gaugesContainer = [[NSView alloc] initWithFrame:NSZeroRect];
    gaugesContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [gaugesContainer addSubview:gauges];
    [NSLayoutConstraint activateConstraints:@[
        [gaugesContainer.widthAnchor constraintEqualToConstant:kCardInnerWidth],
        [gaugesContainer.heightAnchor constraintEqualToConstant:86],
        [gauges.centerXAnchor constraintEqualToAnchor:gaugesContainer.centerXAnchor],
        [gauges.centerYAnchor constraintEqualToAnchor:gaugesContainer.centerYAnchor],
    ]];
    [body addArrangedSubview:[self wrapInCard:gaugesContainer padding:NSEdgeInsetsMake(8, 12, 8, 12) width:kPopoverContentWidth]];

    // 3. Usage History Card
    NSStackView *historyInner = [self stackWithSpacing:6];
    [historyInner addArrangedSubview:[self makeSectionLabel:@"USAGE HISTORY"]];
    _ramHistoryGraph = [[MSAreaGraph alloc] initWithFrame:NSZeroRect];
    _ramHistoryGraph.engine = _engine;
    _ramHistoryGraph.cpu = NO;
    _ramHistoryGraph.translatesAutoresizingMaskIntoConstraints = NO;
    [_ramHistoryGraph setAccessibilityElement:YES];
    [_ramHistoryGraph setAccessibilityRole:NSAccessibilityImageRole];
    [_ramHistoryGraph setAccessibilityLabel:@"Memory utilization history"];
    [historyInner addArrangedSubview:_ramHistoryGraph];
    [NSLayoutConstraint activateConstraints:@[
        [_ramHistoryGraph.widthAnchor constraintEqualToConstant:kCardInnerWidth],
        [_ramHistoryGraph.heightAnchor constraintEqualToConstant:72]]];
    _ramHistorySection = [self wrapInCard:historyInner padding:NSEdgeInsetsMake(9, 12, 10, 12) width:kPopoverContentWidth];
    [body addArrangedSubview:_ramHistorySection];

    // 4. Details Card
    NSStackView *detailsInner = [self stackWithSpacing:6];
    [detailsInner addArrangedSubview:[self makeSectionLabel:@"DETAILS"]];
    [detailsInner addArrangedSubview:[self makeKeyValueRow:@"Used:" dotColor:nil width:kCardInnerWidth outValue:&_usedValue]];

    _usageBar = [[MSSegmentedBar alloc] initWithFrame:NSZeroRect];
    _usageBar.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [_usageBar.widthAnchor constraintEqualToConstant:kCardInnerWidth],
        [_usageBar.heightAnchor constraintEqualToConstant:8]]];
    [detailsInner addArrangedSubview:_usageBar];

    [detailsInner addArrangedSubview:[self makeKeyValueRow:@"App:" dotColor:ColorApp() width:kCardInnerWidth outValue:&_appValue]];
    [detailsInner addArrangedSubview:[self makeKeyValueRow:@"Wired:" dotColor:ColorWired() width:kCardInnerWidth outValue:&_wiredValue]];
    [detailsInner addArrangedSubview:[self makeKeyValueRow:@"Compressed:" dotColor:ColorCompressed() width:kCardInnerWidth outValue:&_compressedValue]];
    [detailsInner addArrangedSubview:[self makeKeyValueRow:@"Free:" dotColor:ColorFree() width:kCardInnerWidth outValue:&_freeValue]];
    _swapRow = [self makeKeyValueRow:@"Swap:" dotColor:nil width:kCardInnerWidth outValue:&_swapValue];
    [detailsInner addArrangedSubview:_swapRow];
    [body addArrangedSubview:[self wrapInCard:detailsInner padding:NSEdgeInsetsMake(9, 12, 10, 12) width:kPopoverContentWidth]];

    // 5. Top Processes Card
    NSStackView *procInner = [self stackWithSpacing:4];
    NSView *procHeader = [[NSView alloc] initWithFrame:NSZeroRect];
    procHeader.translatesAutoresizingMaskIntoConstraints = NO;
    NSTextField *procTitle = [self makeSectionLabel:@"TOP PROCESSES"];
    procTitle.translatesAutoresizingMaskIntoConstraints = NO;
    NSTextField *usageCol = [self makeSectionLabel:@"USAGE"];
    usageCol.alignment = NSTextAlignmentRight;
    usageCol.translatesAutoresizingMaskIntoConstraints = NO;
    [procHeader addSubview:procTitle];
    [procHeader addSubview:usageCol];
    [NSLayoutConstraint activateConstraints:@[
        [procHeader.widthAnchor constraintEqualToConstant:kCardInnerWidth],
        [procHeader.heightAnchor constraintEqualToConstant:14],
        [procTitle.leadingAnchor constraintEqualToAnchor:procHeader.leadingAnchor],
        [procTitle.centerYAnchor constraintEqualToAnchor:procHeader.centerYAnchor],
        [usageCol.trailingAnchor constraintEqualToAnchor:procHeader.trailingAnchor],
        [usageCol.centerYAnchor constraintEqualToAnchor:procHeader.centerYAnchor],
    ]];
    [procInner addArrangedSubview:procHeader];

    _processRowViews = [NSMutableArray arrayWithCapacity:kTopProcessCount];
    _processIcons = [NSMutableArray arrayWithCapacity:kTopProcessCount];
    _processNames = [NSMutableArray arrayWithCapacity:kTopProcessCount];
    _processUsages = [NSMutableArray arrayWithCapacity:kTopProcessCount];

    for (NSInteger i = 0; i < kTopProcessCount; i++) {
        MSProcessRowView *row = [[MSProcessRowView alloc] initWithFrame:NSZeroRect];
        row.translatesAutoresizingMaskIntoConstraints = NO;
        row.clickTarget = self;
        row.clickAction = @selector(processRowClicked:);

        NSImageView *icon = [[NSImageView alloc] initWithFrame:NSZeroRect];
        icon.imageScaling = NSImageScaleProportionallyUpOrDown;
        icon.translatesAutoresizingMaskIntoConstraints = NO;

        NSTextField *name = [NSTextField labelWithString:@""];
        name.font = [NSFont systemFontOfSize:12 weight:NSFontWeightRegular];
        name.textColor = [NSColor colorWithWhite:0.93 alpha:1.0];
        name.lineBreakMode = NSLineBreakByTruncatingTail;
        name.translatesAutoresizingMaskIntoConstraints = NO;
        [name setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

        NSTextField *usage = [NSTextField labelWithString:@""];
        usage.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
        usage.textColor = NSColor.whiteColor;
        usage.alignment = NSTextAlignmentRight;
        usage.translatesAutoresizingMaskIntoConstraints = NO;
        [usage setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

        [row addSubview:icon];
        [row addSubview:name];
        [row addSubview:usage];

        [NSLayoutConstraint activateConstraints:@[
            [row.widthAnchor constraintEqualToConstant:kCardInnerWidth],
            [row.heightAnchor constraintEqualToConstant:21],
            [icon.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:3],
            [icon.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [icon.widthAnchor constraintEqualToConstant:15],
            [icon.heightAnchor constraintEqualToConstant:15],
            [name.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:7],
            [name.trailingAnchor constraintLessThanOrEqualToAnchor:usage.leadingAnchor constant:-8],
            [name.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [usage.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-3],
            [usage.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        ]];

        [_processRowViews addObject:row];
        [_processIcons addObject:icon];
        [_processNames addObject:name];
        [_processUsages addObject:usage];
        [procInner addArrangedSubview:row];
    }
    [body addArrangedSubview:[self wrapInCard:procInner padding:NSEdgeInsetsMake(9, 12, 8, 12) width:kPopoverContentWidth]];

    [canvas addSubview:body];
    [NSLayoutConstraint activateConstraints:@[
        [canvas.widthAnchor constraintEqualToConstant:kPopoverWidth],
        [body.leadingAnchor constraintEqualToAnchor:canvas.leadingAnchor],
        [body.trailingAnchor constraintEqualToAnchor:canvas.trailingAnchor],
        [body.topAnchor constraintEqualToAnchor:canvas.topAnchor],
        [body.bottomAnchor constraintEqualToAnchor:canvas.bottomAnchor],
    ]];

    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = canvas;
    _ramPopover.contentViewController = controller;
}

- (void)updatePressure {
    _pressureGauge.pressureState = _pressureState;
    _pressureGauge.needsDisplay = YES;
}

- (void)updateRamPopover {
    _pressureGauge.hidden = ![self flag:@"pressure"];
    if (!_pressureGauge.hidden) [self updatePressure];

    if (_snapshot.memoryValid && _snapshot.memory.total > 0) {
        Memory m = _snapshot.memory;
        uint64_t appBytes = m.anonymous >= m.purgeable ? m.anonymous - m.purgeable : 0;
        uint64_t freeBytes = m.total >= m.used ? m.total - m.used : 0;
        double total = (double)m.total;
        double appRatio = (double)appBytes / total;
        double wiredRatio = (double)m.wired / total;
        double compRatio = (double)m.compressed / total;
        double usedPct = 100.0 * (double)m.used / total;

        _ramDonut.seg1Ratio = appRatio;
        _ramDonut.seg2Ratio = wiredRatio;
        _ramDonut.seg3Ratio = compRatio;
        _ramDonut.centerText = [NSString stringWithFormat:@"%.0f%%", usedPct];
        _ramDonut.needsDisplay = YES;

        _usageBar.appRatio = appRatio;
        _usageBar.wiredRatio = wiredRatio;
        _usageBar.compressedRatio = compRatio;
        _usageBar.needsDisplay = YES;

        _usedValue.stringValue = FormatBytes(m.used);
        _appValue.stringValue = FormatBytes(appBytes);
        _wiredValue.stringValue = FormatBytes(m.wired);
        _compressedValue.stringValue = FormatBytes(m.compressed);
        _freeValue.stringValue = FormatBytes(freeBytes);
    } else {
        _ramDonut.centerText = @"—";
        _ramDonut.needsDisplay = YES;
        _usedValue.stringValue = @"—";
        _appValue.stringValue = @"—";
        _wiredValue.stringValue = @"—";
        _compressedValue.stringValue = @"—";
        _freeValue.stringValue = @"—";
    }

    _swapRow.hidden = ![self flag:@"swap"];
    if (!_swapRow.hidden) {
        _swapValue.stringValue = _snapshot.swapValid ? FormatBytes(_snapshot.swap.used) : @"—";
    }

    NSInteger duration = [self choice:@"duration" maximum:2 fallback:1];
    double seconds[] = {60, 300, 900};
    _ramHistorySection.hidden = ![self flag:@"memoryHistory"];
    _ramHistoryGraph.duration = seconds[duration];
    if (!_ramHistorySection.hidden) _ramHistoryGraph.needsDisplay = YES;

    NSInteger shown = MIN(_processCount, kTopProcessCount);
    for (NSInteger i = 0; i < kTopProcessCount; i++) {
        MSProcessRowView *row = _processRowViews[(NSUInteger)i];
        if (i < shown && _processRows != NULL) {
            const MSProcessMemory *proc = &_processRows[i];
            NSString *name = proc->name[0] ? [NSString stringWithUTF8String:proc->name] : nil;
            name = name ?: @"Unknown";
            row.pid = proc->pid;
            row.processName = name;
            _processIcons[(NSUInteger)i].image = [self iconForPid:proc->pid];
            _processNames[(NSUInteger)i].stringValue = name;
            _processUsages[(NSUInteger)i].stringValue = FormatBytes(proc->bytes);
            row.hidden = NO;
        } else {
            row.hidden = YES;
        }
    }

    [_ramPopover.contentViewController.view layoutSubtreeIfNeeded];
    _ramPopover.contentSize = _ramPopover.contentViewController.view.fittingSize;
}

// MARK: - Popover Toggles & Lifecycle

- (void)closePopovers {
    if (_cpuPopover.shown) [_cpuPopover close];
    if (_ramPopover.shown) [_ramPopover close];
}

- (void)installDismissMonitors {
    if (!_globalClickMonitor) {
        __weak Macstats *weakSelf = self;
        _globalClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown)
                                                                     handler:^(NSEvent *event) {
            (void)event;
            [weakSelf closePopovers];
        }];
    }
    if (!_localKeyMonitor) {
        __weak Macstats *weakSelf = self;
        _localKeyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                                 handler:^NSEvent *(NSEvent *event) {
            if (event.keyCode == 53) {
                [weakSelf closePopovers];
                return nil;
            }
            return event;
        }];
    }
}

- (void)removeDismissMonitors {
    if (_globalClickMonitor) {
        [NSEvent removeMonitor:_globalClickMonitor];
        _globalClickMonitor = nil;
    }
    if (_localKeyMonitor) {
        [NSEvent removeMonitor:_localKeyMonitor];
        _localKeyMonitor = nil;
    }
}

- (void)appActivated:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (app && ![app isEqual:NSRunningApplication.currentApplication]) {
        [self closePopovers];
    }
}

- (void)toggleCpuPopover:(id)sender {
    (void)sender;
    if (_ramPopover.shown) [_ramPopover close];
    if (_cpuPopover.shown) { [_cpuPopover close]; return; }
    if (!_cpuPopover) [self makeCpuPopover];
    [self updateCpuPopover];
    [_cpuPopover showRelativeToRect:_cpuStatus.button.bounds ofView:_cpuStatus.button preferredEdge:NSRectEdgeMinY];
    [self installDismissMonitors];
    [self schedule];
}

- (void)toggleRamPopover:(id)sender {
    (void)sender;
    if (_cpuPopover.shown) [_cpuPopover close];
    if (_ramPopover.shown) { [_ramPopover close]; return; }
    if (!_ramPopover) [self makeRamPopover];
    _nextSwap = 0;
    if ([self module:@"memory"] != 2) {
        _processCount = (NSInteger)ms_processes(_engine, &_processRows);
    }
    [self updateRamPopover];
    [_ramPopover showRelativeToRect:_ramStatus.button.bounds ofView:_ramStatus.button preferredEdge:NSRectEdgeMinY];
    [self installDismissMonitors];
    [self schedule];
}

- (void)toggleFallback:(id)sender {
    (void)sender;
    if (_cpuPopover.shown || _ramPopover.shown) { [self closePopovers]; return; }
    if ([self module:@"memory"] != 2) {
        if (!_ramPopover) [self makeRamPopover];
        _nextSwap = 0;
        _processCount = (NSInteger)ms_processes(_engine, &_processRows);
        [self updateRamPopover];
        [_ramPopover showRelativeToRect:_fallbackStatus.button.bounds ofView:_fallbackStatus.button preferredEdge:NSRectEdgeMinY];
        [self installDismissMonitors];
        [self schedule];
    } else if ([self module:@"cpu"] != 2) {
        if (!_cpuPopover) [self makeCpuPopover];
        [self updateCpuPopover];
        [_cpuPopover showRelativeToRect:_fallbackStatus.button.bounds ofView:_fallbackStatus.button preferredEdge:NSRectEdgeMinY];
        [self installDismissMonitors];
        [self schedule];
    } else {
        [self showSettings:nil];
    }
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible {
    (void)sender;
    (void)visible;
    [self showSettings:nil];
    return NO;
}

- (void)popoverDidClose:(NSNotification *)note {
    if (note.object == _ramPopover) {
        _processCount = 0;
        _processRows = NULL;
        [_iconCache removeAllObjects];
    }
    if (!_cpuPopover.shown && !_ramPopover.shown) {
        [self removeDismissMonitors];
    }
    if (_pressureState == DISPATCH_MEMORYPRESSURE_CRITICAL) [self discardPopovers];
    [self schedule];
}

- (void)discardPopovers {
    _cpuPopover = nil;
    _cpuDonut = nil;
    _cpuUserValue = _cpuSystemValue = _cpuIdleValue = _cpuCoresMeta = nil;
    _cpuHistorySection = _coresSection = nil;
    _cpuHistoryGraph = nil;
    _coreGridRows = nil;
    _coreScroll = nil;
    _coreBars = nil;
    _corePcts = nil;

    _ramPopover = nil;
    _pressureGauge = nil;
    _ramDonut = nil;
    _ramHistorySection = nil;
    _ramHistoryGraph = nil;
    _usedValue = _appValue = _wiredValue = _compressedValue = _freeValue = _swapValue = nil;
    _usageBar = nil;
    _swapRow = nil;
    _processRowViews = nil;
    _processIcons = nil;
    _processNames = nil;
    _processUsages = nil;
    [_iconCache removeAllObjects];
    _processCount = 0;
    _processRows = NULL;
}

// MARK: - Settings Window (Dark Frosted Glass Grouped Cards)

- (void)about:(id)sender {
    (void)sender;
    [_cpuPopover close];
    [_ramPopover close];
    [NSApp activateIgnoringOtherApps:YES];
    [NSApp orderFrontStandardAboutPanel:nil];
}

- (NSView *)makeSettingRow:(NSString *)label control:(NSControl *)control width:(CGFloat)width {
    NSView *row = [[NSView alloc] initWithFrame:NSZeroRect];
    row.translatesAutoresizingMaskIntoConstraints = NO;

    NSTextField *title = [NSTextField labelWithString:label];
    title.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];
    title.textColor = [NSColor colorWithWhite:0.93 alpha:1.0];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    control.translatesAutoresizingMaskIntoConstraints = NO;

    [row addSubview:title];
    [row addSubview:control];
    [NSLayoutConstraint activateConstraints:@[
        [row.widthAnchor constraintEqualToConstant:width],
        [row.heightAnchor constraintEqualToConstant:26],
        [title.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [title.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [control.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [control.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
    ]];
    return row;
}

- (void)addSettingRow:(NSString *)name key:(NSString *)key items:(NSArray<NSString *> *)items to:(NSStackView *)cardStack width:(CGFloat)width divider:(BOOL)divider {
    if (divider) [cardStack addArrangedSubview:[self makeHairlineWidth:width]];
    NSControl *control;
    if (items) {
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        popup.controlSize = NSControlSizeSmall;
        popup.font = [NSFont systemFontOfSize:12];
        [popup addItemsWithTitles:items];
        control = popup;
    } else {
        NSSwitch *sw = [[NSSwitch alloc] initWithFrame:NSZeroRect];
        sw.controlSize = NSControlSizeMini;
        control = sw;
    }
    control.identifier = key;
    control.target = self;
    control.action = @selector(saveSetting:);
    [control setAccessibilityLabel:name];
    _controls[key] = control;
    [cardStack addArrangedSubview:[self makeSettingRow:name control:control width:width]];
}

- (void)addLabelSettingRow:(NSString *)title key:(NSString *)key to:(NSStackView *)cardStack width:(CGFloat)width divider:(BOOL)divider {
    if (divider) [cardStack addArrangedSubview:[self makeHairlineWidth:width]];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.controlSize = NSControlSizeSmall;
    field.font = [NSFont systemFontOfSize:12];
    field.identifier = key;
    field.target = self;
    field.action = @selector(saveSetting:);
    field.cell.sendsActionOnEndEditing = YES;
    [field setAccessibilityLabel:title];
    [field.widthAnchor constraintEqualToConstant:104].active = YES;
    _controls[key] = field;
    [cardStack addArrangedSubview:[self makeSettingRow:title control:field width:width]];
}

- (NSView *)makeSettingsGroup:(NSString *)title cardStack:(NSStackView *)cardStack width:(CGFloat)width {
    NSStackView *group = [self stackWithSpacing:6];
    NSTextField *hdr = [self makeSectionLabel:title];
    [group addArrangedSubview:hdr];
    [group addArrangedSubview:[self wrapInCard:cardStack padding:NSEdgeInsetsMake(8, 12, 8, 12) width:width]];
    return group;
}

- (void)makeSettings {
    _controls = [NSMutableDictionary dictionary];
    const CGFloat colW = 276.0;
    const CGFloat innerW = colW - 24.0;
    NSArray *modes = @[@"Enabled", @"Hidden", @"Disabled"];

    // Left column: General + CPU
    NSStackView *generalCard = [self stackWithSpacing:6];
    _login = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    _login.controlSize = NSControlSizeMini;
    _login.target = self;
    _login.action = @selector(changeLogin:);
    [_login setAccessibilityLabel:@"Launch at Login"];
    [generalCard addArrangedSubview:[self makeSettingRow:@"Launch at Login" control:_login width:innerW]];

    _loginMessage = [NSTextField labelWithString:@""];
    _loginMessage.font = [NSFont systemFontOfSize:11];
    _loginMessage.textColor = ColorYellow();
    _loginMessage.maximumNumberOfLines = 0;
    _loginMessage.hidden = YES;
    [generalCard addArrangedSubview:_loginMessage];

    [self addSettingRow:@"Adaptive refresh" key:@"adaptive" items:nil to:generalCard width:innerW divider:YES];
    [self addSettingRow:@"Refresh interval (s)" key:@"interval" items:Intervals() to:generalCard width:innerW divider:YES];
    [generalCard addArrangedSubview:[self makeHairlineWidth:innerW]];

    NSButton *loginItemsBtn = [NSButton buttonWithTitle:@"Login Items…" target:self action:@selector(openLoginItems:)];
    loginItemsBtn.controlSize = NSControlSizeSmall;
    NSButton *resetBtn = [NSButton buttonWithTitle:@"Reset Defaults" target:self action:@selector(resetSettings:)];
    resetBtn.controlSize = NSControlSizeSmall;
    NSStackView *btnRow = [NSStackView stackViewWithViews:@[loginItemsBtn, resetBtn]];
    btnRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    btnRow.spacing = 8;
    [generalCard addArrangedSubview:btnRow];

    NSStackView *cpuCard = [self stackWithSpacing:6];
    [self addSettingRow:@"Module" key:@"cpu" items:modes to:cpuCard width:innerW divider:NO];
    [self addSettingRow:@"Per-core details" key:@"cores" items:nil to:cpuCard width:innerW divider:YES];
    [self addSettingRow:@"CPU history" key:@"cpuHistory" items:nil to:cpuCard width:innerW divider:YES];

    NSStackView *leftCol = [self stackWithSpacing:14];
    [leftCol addArrangedSubview:[self makeSettingsGroup:@"GENERAL" cardStack:generalCard width:colW]];
    [leftCol addArrangedSubview:[self makeSettingsGroup:@"CPU" cardStack:cpuCard width:colW]];

    // Right column: Memory + Appearance
    NSStackView *memCard = [self stackWithSpacing:6];
    [self addSettingRow:@"Module" key:@"memory" items:modes to:memCard width:innerW divider:NO];
    [self addSettingRow:@"Memory pressure" key:@"pressure" items:nil to:memCard width:innerW divider:YES];
    [self addSettingRow:@"Swap details" key:@"swap" items:nil to:memCard width:innerW divider:YES];
    [self addSettingRow:@"Memory history" key:@"memoryHistory" items:nil to:memCard width:innerW divider:YES];

    NSStackView *appCard = [self stackWithSpacing:6];
    [self addSettingRow:@"Labels" key:@"style" items:@[@"Icon", @"Full", @"Short", @"None", @"Custom"] to:appCard width:innerW divider:NO];
    [self addLabelSettingRow:@"CPU label" key:@"cpuLabel" to:appCard width:innerW divider:YES];
    [self addLabelSettingRow:@"Memory label" key:@"memoryLabel" to:appCard width:innerW divider:YES];
    [self addSettingRow:@"Precision" key:@"precision" items:@[@"Integer", @"One decimal"] to:appCard width:innerW divider:YES];
    [self addSettingRow:@"Order" key:@"order" items:@[@"CPU first", @"Memory first"] to:appCard width:innerW divider:YES];
    [self addSettingRow:@"Memory format" key:@"memoryFormat" items:@[@"Percentage", @"Used GiB"] to:appCard width:innerW divider:YES];
    [self addSettingRow:@"History window" key:@"duration" items:Durations() to:appCard width:innerW divider:YES];

    NSStackView *rightCol = [self stackWithSpacing:14];
    [rightCol addArrangedSubview:[self makeSettingsGroup:@"MEMORY" cardStack:memCard width:colW]];
    [rightCol addArrangedSubview:[self makeSettingsGroup:@"APPEARANCE" cardStack:appCard width:colW]];

    NSStackView *form = [NSStackView stackViewWithViews:@[leftCol, rightCol]];
    form.alignment = NSLayoutAttributeTop;
    form.spacing = 16;
    form.translatesAutoresizingMaskIntoConstraints = NO;

    NSVisualEffectView *bg = [self makeGlassCanvasWithMaterial:NSVisualEffectMaterialUnderWindowBackground];
    [bg addSubview:form];
    [NSLayoutConstraint activateConstraints:@[
        [form.leadingAnchor constraintEqualToAnchor:bg.leadingAnchor constant:18],
        [form.trailingAnchor constraintEqualToAnchor:bg.trailingAnchor constant:-18],
        [form.topAnchor constraintEqualToAnchor:bg.topAnchor constant:38],
        [form.bottomAnchor constraintEqualToAnchor:bg.bottomAnchor constant:-18],
    ]];

    NSSize size = bg.fittingSize;
    _settings = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
    _settings.releasedWhenClosed = NO;
    _settings.title = @"Macstats Settings";
    _settings.titlebarAppearsTransparent = YES;
    _settings.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _settings.contentView = bg;
    [_settings center];
}

- (void)reloadSettings {
    for (NSString *key in _controls) {
        NSControl *control = _controls[key];
        if ([control isKindOfClass:NSPopUpButton.class]) {
            NSPopUpButton *popup = (NSPopUpButton *)control;
            NSInteger fallback = [@[@"interval", @"duration"] containsObject:key] ? 1 : 0;
            [popup selectItemAtIndex:[self choice:key maximum:popup.numberOfItems - 1 fallback:fallback]];
        } else if ([control isKindOfClass:NSSwitch.class]) {
            ((NSSwitch *)control).state = [self flag:key] ? NSControlStateValueOn : NSControlStateValueOff;
        } else if ([control isKindOfClass:NSButton.class]) {
            ((NSButton *)control).state = [self flag:key] ? NSControlStateValueOn : NSControlStateValueOff;
        } else {
            control.stringValue = [self label:key fallback:[key isEqualToString:@"cpuLabel"] ? @"CPU" : @"RAM"];
        }
    }
}

- (void)showSettings:(id)sender {
    (void)sender;
    [_cpuPopover close];
    [_ramPopover close];
    if (!_settings) [self makeSettings];
    [self reloadSettings];
    [self updateLogin];
    [NSApp activateIgnoringOtherApps:YES];
    [_settings makeKeyAndOrderFront:nil];
}

- (void)saveSetting:(NSControl *)control {
    NSString *key = control.identifier;
    if ([control isKindOfClass:NSPopUpButton.class]) {
        [_prefs setInteger:((NSPopUpButton *)control).indexOfSelectedItem forKey:key];
    } else if ([control isKindOfClass:NSSwitch.class]) {
        [_prefs setBool:((NSSwitch *)control).state == NSControlStateValueOn forKey:key];
    } else if ([control isKindOfClass:NSButton.class]) {
        [_prefs setBool:((NSButton *)control).state == NSControlStateValueOn forKey:key];
    } else {
        [_prefs setObject:control.stringValue forKey:key];
        NSString *label = [self label:key fallback:@""];
        control.stringValue = label;
        if (![label isEqualToString:[_prefs stringForKey:key]]) [_prefs setObject:label forKey:key];
    }
    _lastCpu = _lastMemory = NSIntegerMin;
    _nextSwap = 0;
    [self schedule];
}

- (void)resetSettings:(id)sender {
    (void)sender;
    for (NSString *key in _controls) [_prefs removeObjectForKey:key];
    [self reloadSettings];
    _lastCpu = _lastMemory = NSIntegerMin;
    [self schedule];
}

- (void)updateLogin {
    SMAppServiceStatus state = SMAppService.mainAppService.status;
    _login.state = (state == SMAppServiceStatusEnabled || state == SMAppServiceStatusRequiresApproval)
        ? NSControlStateValueOn : NSControlStateValueOff;
    BOOL needsApproval = (state == SMAppServiceStatusRequiresApproval);
    _loginMessage.stringValue = needsApproval ? @"Approval required in System Settings." : @"";
    _loginMessage.hidden = !needsApproval;
}

- (void)applicationDidBecomeActive:(NSNotification *)note { (void)note; if (_settings.visible) [self updateLogin]; }

- (void)changeLogin:(id)sender {
    (void)sender;
    NSError *error = nil;
    SMAppService *service = SMAppService.mainAppService;
    BOOL success = _login.state == NSControlStateValueOn ? [service registerAndReturnError:&error] : [service unregisterAndReturnError:&error];
    [self updateLogin];
    if (!success) {
        _loginMessage.stringValue = error.localizedDescription ?: @"Could not update Login Items.";
        _loginMessage.hidden = NO;
    }
}

- (void)openLoginItems:(id)sender { (void)sender; [SMAppService openSystemSettingsLoginItems]; }

- (void)applicationWillTerminate:(NSNotification *)note {
    (void)note;
    [_timer invalidate];
    [self removeDismissMonitors];
    [self monitorPressure:NO];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [self removeStatusItem:&_cpuStatus];
    [self removeStatusItem:&_ramStatus];
    [self removeStatusItem:&_fallbackStatus];
    [self discardPopovers];
    ms_destroy(_engine);
    _engine = NULL;
}
@end

void ms_install(void) {
    static Macstats *delegate;
    delegate = [[Macstats alloc] init];
    NSApp.delegate = delegate;
}
