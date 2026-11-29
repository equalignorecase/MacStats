#import <AppKit/AppKit.h>
#import <ServiceManagement/ServiceManagement.h>
#import <libproc.h>
#import <math.h>
#import "bridge.h"

static const NSInteger kTopProcessCount = 8;
static const CGFloat kRamPopoverWidth = 290.0;
static const CGFloat kRamContentWidth = 262.0;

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

static NSColor *ColorApp(void) {
    return [NSColor colorWithSRGBRed:0.06 green:0.53 blue:1.00 alpha:1.0];
}
static NSColor *ColorWired(void) {
    return [NSColor colorWithSRGBRed:1.00 green:0.58 blue:0.15 alpha:1.0];
}
static NSColor *ColorCompressed(void) {
    return [NSColor colorWithSRGBRed:0.98 green:0.22 blue:0.39 alpha:1.0];
}
static NSColor *ColorFree(void) {
    return [NSColor colorWithSRGBRed:0.38 green:0.38 blue:0.41 alpha:1.0];
}
static NSColor *ColorDarkBg(void) {
    return [NSColor colorWithSRGBRed:0.173 green:0.173 blue:0.188 alpha:1.0];
}
static NSColor *ColorChartBg(void) {
    return [NSColor colorWithSRGBRed:0.145 green:0.145 blue:0.160 alpha:1.0];
}
static NSColor *ColorMutedText(void) {
    return [NSColor colorWithSRGBRed:0.58 green:0.58 blue:0.62 alpha:1.0];
}

// MARK: - CPU Line Graph (kept for CPU popover)

@interface MSGraph : NSView
@property void *engine;
@property BOOL cpu;
@property double duration;
@end

@implementation MSGraph
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    NSRect graph = NSInsetRect(self.bounds, 1, 2);
    [[NSColor separatorColor] setStroke];
    [NSBezierPath strokeRect:graph];
    MSPoint points[902];
    size_t count = ms_history(self.engine, self.cpu, points, 902);
    double start = NSProcessInfo.processInfo.systemUptime - self.duration;
    NSBezierPath *path = [NSBezierPath bezierPath];
    BOOL connected = NO;
    for (size_t i = 0; i < count; i++) {
        MSPoint point = points[i];
        if (point.time < start || !isfinite(point.value)) {
            connected = NO;
            continue;
        }
        NSPoint p = NSMakePoint(NSMinX(graph) + MIN(1, (point.time - start) / self.duration) * NSWidth(graph),
                                NSMinY(graph) + point.value / 100 * NSHeight(graph));
        if (connected) [path lineToPoint:p];
        else [path moveToPoint:p];
        connected = YES;
    }
    [(self.cpu ? NSColor.systemBlueColor : NSColor.systemTealColor) setStroke];
    path.lineWidth = 1.5;
    [path stroke];
}
@end

// MARK: - RAM Area Graph

@interface MSAreaGraph : NSView
@property void *engine;
@property double duration;
@end

@implementation MSAreaGraph
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    NSRect bounds = self.bounds;
    NSBezierPath *clip = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:6 yRadius:6];
    [NSGraphicsContext saveGraphicsState];
    [clip addClip];
    [ColorChartBg() setFill];
    NSRectFill(bounds);

    MSPoint points[902];
    size_t count = ms_history(self.engine, false, points, 902);
    double now = NSProcessInfo.processInfo.systemUptime;
    double start = now - self.duration;

    NSColor *fillColor = [NSColor colorWithSRGBRed:0.06 green:0.46 blue:0.93 alpha:1.0];
    NSColor *strokeColor = [NSColor colorWithSRGBRed:0.15 green:0.58 blue:1.00 alpha:1.0];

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
            CGFloat y = (CGFloat)(pct / 100.0 * NSHeight(bounds));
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
            [fillColor setFill];
            [area fill];
            [strokeColor setStroke];
            line.lineWidth = 1.0;
            [line stroke];
        }
    }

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
    CGFloat radius = 33.0;
    CGFloat lineWidth = 7.0;
    NSPoint center = NSMakePoint(NSMidX(b), 28.0);

    NSColor *green = [NSColor colorWithSRGBRed:0.19 green:0.82 blue:0.35 alpha:1.0];
    NSColor *yellow = [NSColor colorWithSRGBRed:1.00 green:0.84 blue:0.04 alpha:1.0];
    NSColor *red = [NSColor colorWithSRGBRed:1.00 green:0.27 blue:0.23 alpha:1.0];

    // Three 60-degree arc segments: 180->120 (green), 120->60 (yellow), 60->0 (red)
    NSBezierPath *gArc = [NSBezierPath bezierPath];
    [gArc appendBezierPathWithArcWithCenter:center radius:radius startAngle:180.0 endAngle:120.0 clockwise:YES];
    gArc.lineWidth = lineWidth;
    gArc.lineCapStyle = NSLineCapStyleRound;
    [green setStroke];
    [gArc stroke];

    NSBezierPath *rArc = [NSBezierPath bezierPath];
    [rArc appendBezierPathWithArcWithCenter:center radius:radius startAngle:60.0 endAngle:0.0 clockwise:YES];
    rArc.lineWidth = lineWidth;
    rArc.lineCapStyle = NSLineCapStyleRound;
    [red setStroke];
    [rArc stroke];

    NSBezierPath *yArc = [NSBezierPath bezierPath];
    [yArc appendBezierPathWithArcWithCenter:center radius:radius startAngle:122.0 endAngle:58.0 clockwise:YES];
    yArc.lineWidth = lineWidth;
    yArc.lineCapStyle = NSLineCapStyleButt;
    [yellow setStroke];
    [yArc stroke];

    // Needle angle in degrees (180 = left, 90 = up, 0 = right)
    CGFloat angleDeg = 150.0;
    NSString *label = @"Normal";
    switch (self.pressureState) {
        case DISPATCH_MEMORYPRESSURE_NORMAL:
            angleDeg = 150.0;
            label = @"Normal";
            break;
        case DISPATCH_MEMORYPRESSURE_WARN:
            angleDeg = 90.0;
            label = @"Warning";
            break;
        case DISPATCH_MEMORYPRESSURE_CRITICAL:
            angleDeg = 30.0;
            label = @"Critical";
            break;
        default:
            angleDeg = 150.0;
            label = @"Normal";
            break;
    }

    CGFloat rad = angleDeg * (CGFloat)M_PI / 180.0;
    CGFloat perp = rad + (CGFloat)M_PI_2;
    CGFloat needleLen = radius - 6.0;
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
        NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: NSColor.whiteColor,
    };
    NSSize textSize = [label sizeWithAttributes:attrs];
    [label drawAtPoint:NSMakePoint(NSMidX(b) - textSize.width / 2.0, 4.0) withAttributes:attrs];
}
@end

// MARK: - Segmented Donut Ring Gauge

@interface MSDonutGauge : NSView
@property double appRatio;
@property double wiredRatio;
@property double compressedRatio;
@property double freeRatio;
@property NSString *centerText;
@end

@implementation MSDonutGauge
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    NSRect b = self.bounds;
    CGFloat lineWidth = 7.5;
    CGFloat radius = MIN(NSWidth(b), NSHeight(b)) / 2.0 - lineWidth / 2.0 - 2.0;
    NSPoint center = NSMakePoint(NSMidX(b), NSMidY(b));

    // Base gray track
    NSBezierPath *track = [NSBezierPath bezierPath];
    [track appendBezierPathWithArcWithCenter:center radius:radius startAngle:0 endAngle:360 clockwise:NO];
    track.lineWidth = lineWidth;
    [ColorFree() setStroke];
    [track stroke];

    double ratios[3] = {self.appRatio, self.wiredRatio, self.compressedRatio};
    NSColor *colors[3] = {ColorApp(), ColorWired(), ColorCompressed()};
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
        NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:16 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: NSColor.whiteColor,
    };
    NSSize textSize = [text sizeWithAttributes:attrs];
    [text drawAtPoint:NSMakePoint(center.x - textSize.width / 2.0, center.y - textSize.height / 2.0) withAttributes:attrs];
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

// MARK: - Dark Background View

@interface MSDarkCanvas : NSView
@end

@implementation MSDarkCanvas
- (void)drawRect:(NSRect)dirty {
    [ColorDarkBg() setFill];
    NSRectFill(dirty);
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
    NSStackView *_coreRows;
    NSTextField *_cpu;
    MSGraph *_cpuGraph;

    // RAM popover views
    MSPressureGauge *_pressureGauge;
    MSDonutGauge *_donutGauge;
    NSView *_historySection;
    MSAreaGraph *_ramHistoryGraph;
    NSTextField *_usedValue;
    MSSegmentedBar *_usageBar;
    NSTextField *_appValue;
    NSTextField *_wiredValue;
    NSTextField *_compressedValue;
    NSTextField *_freeValue;
    NSView *_swapRow;
    NSTextField *_swapValue;
    NSMutableArray<NSView *> *_processRowViews;
    NSMutableArray<NSImageView *> *_processIcons;
    NSMutableArray<NSTextField *> *_processNames;
    NSMutableArray<NSTextField *> *_processUsages;
    NSMutableDictionary<NSNumber *, NSImage *> *_iconCache;
    NSImage *_genericIcon;
    const MSProcessMemory *_processRows;
    NSInteger _processCount;

    // Settings views
    NSButton *_login;
    NSTextField *_loginMessage;
    NSMutableDictionary<NSString *, NSControl *> *_controls;

    dispatch_source_t _pressureSource;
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

    [self syncStatusItems];

    NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
    [workspace addObserver:self selector:@selector(sleep:) name:NSWorkspaceWillSleepNotification object:nil];
    [workspace addObserver:self selector:@selector(wake:) name:NSWorkspaceDidWakeNotification object:nil];
    [workspace addObserver:self selector:@selector(inactive:) name:NSWorkspaceSessionDidResignActiveNotification object:nil];
    [workspace addObserver:self selector:@selector(active:) name:NSWorkspaceSessionDidBecomeActiveNotification object:nil];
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
    item.button.font = [NSFont monospacedDigitSystemFontOfSize:[NSFont systemFontSize] weight:NSFontWeightRegular];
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

    // NSStatusBar inserts new items to the left of existing ones.
    if (showCpu && showRam) {
        if (order == 0) {
            // CPU first (left), RAM second (right): create RAM first, then CPU.
            if (!_ramStatus) _ramStatus = [self createStatusItemWithAction:@selector(toggleRamPopover:) label:@"Macstats RAM"];
            if (!_cpuStatus) _cpuStatus = [self createStatusItemWithAction:@selector(toggleCpuPopover:) label:@"Macstats CPU"];
        } else {
            // Memory first (left), CPU second (right): create CPU first, then RAM.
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

    NSInteger style = [self choice:@"style" maximum:3 fallback:0];
    NSString *cpuLabel = @[@"CPU", @"C", @"", [self label:@"cpuLabel" fallback:@"CPU"]][style];
    NSString *memoryLabel = @[@"RAM", @"M", @"", [self label:@"memoryLabel" fallback:@"RAM"]][style];

    if (showCpu && _cpuStatus) {
        NSString *cpuText = [self percent:_snapshot.cpuValid ? _snapshot.cpu.busy : NAN];
        if (cpuLabel.length) cpuText = [NSString stringWithFormat:@"%@ %@", cpuLabel, cpuText];
        if (![_cpuStatus.button.title isEqualToString:cpuText]) {
            _cpuStatus.button.title = cpuText;
            [_cpuStatus.button setAccessibilityLabel:[@"Macstats " stringByAppendingString:cpuText]];
        }
    }
    if (showMemory && _ramStatus) {
        NSString *memoryText = !_snapshot.memoryValid ? @"—" : used ? GiB(_snapshot.memory.used) : [self percent:memory];
        if (memoryLabel.length) memoryText = [NSString stringWithFormat:@"%@ %@", memoryLabel, memoryText];
        if (![_ramStatus.button.title isEqualToString:memoryText]) {
            _ramStatus.button.title = memoryText;
            [_ramStatus.button setAccessibilityLabel:[@"Macstats " stringByAppendingString:memoryText]];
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

// MARK: - Shared UI Helpers

- (NSStackView *)stack {
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 5;
    return stack;
}

- (void)addHeading:(NSString *)title to:(NSStackView *)stack {
    NSTextField *label = [NSTextField labelWithString:title];
    label.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    [stack addArrangedSubview:label];
}

- (NSTextField *)detailIn:(NSStackView *)stack {
    NSTextField *field = [NSTextField labelWithString:@""];
    field.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    field.textColor = NSColor.secondaryLabelColor;
    field.maximumNumberOfLines = 0;
    [stack addArrangedSubview:field];
    return field;
}

- (NSButton *)headerIconButton:(NSString *)symbol tooltip:(NSString *)tooltip action:(SEL)action {
    NSImage *img = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tooltip];
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightMedium];
    img = [img imageWithSymbolConfiguration:cfg];
    NSButton *btn = [NSButton buttonWithImage:img target:self action:action];
    btn.bordered = NO;
    btn.bezelStyle = NSBezelStyleInline;
    btn.toolTip = tooltip;
    btn.contentTintColor = ColorMutedText();
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [btn.widthAnchor constraintEqualToConstant:24],
        [btn.heightAnchor constraintEqualToConstant:24]]];
    return btn;
}

- (NSView *)makeHeaderWithTitle:(NSString *)title width:(CGFloat)width {
    NSView *bar = [[NSView alloc] initWithFrame:NSZeroRect];
    bar.translatesAutoresizingMaskIntoConstraints = NO;

    NSButton *left = [self headerIconButton:@"chart.bar.fill" tooltip:@"Open Activity Monitor" action:@selector(openActivityMonitor:)];
    NSTextField *label = [NSTextField labelWithString:title];
    label.font = [NSFont systemFontOfSize:15 weight:NSFontWeightMedium];
    label.textColor = NSColor.labelColor;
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

- (NSView *)makeSectionDivider:(NSString *)title width:(CGFloat)width {
    NSView *row = [[NSView alloc] initWithFrame:NSZeroRect];
    row.translatesAutoresizingMaskIntoConstraints = NO;

    NSBox *leftLine = [[NSBox alloc] initWithFrame:NSZeroRect];
    leftLine.boxType = NSBoxCustom;
    leftLine.borderWidth = 0;
    leftLine.fillColor = [NSColor colorWithWhite:1.0 alpha:0.10];
    leftLine.translatesAutoresizingMaskIntoConstraints = NO;

    NSBox *rightLine = [[NSBox alloc] initWithFrame:NSZeroRect];
    rightLine.boxType = NSBoxCustom;
    rightLine.borderWidth = 0;
    rightLine.fillColor = [NSColor colorWithWhite:1.0 alpha:0.10];
    rightLine.translatesAutoresizingMaskIntoConstraints = NO;

    NSTextField *label = [NSTextField labelWithString:title];
    label.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightSemibold];
    label.textColor = ColorMutedText();
    label.translatesAutoresizingMaskIntoConstraints = NO;

    [row addSubview:leftLine];
    [row addSubview:label];
    [row addSubview:rightLine];

    [NSLayoutConstraint activateConstraints:@[
        [row.widthAnchor constraintEqualToConstant:width],
        [row.heightAnchor constraintEqualToConstant:16],
        [label.centerXAnchor constraintEqualToAnchor:row.centerXAnchor],
        [label.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [leftLine.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [leftLine.trailingAnchor constraintEqualToAnchor:label.leadingAnchor constant:-8],
        [leftLine.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [leftLine.heightAnchor constraintEqualToConstant:1],
        [rightLine.leadingAnchor constraintEqualToAnchor:label.trailingAnchor constant:8],
        [rightLine.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [rightLine.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [rightLine.heightAnchor constraintEqualToConstant:1],
    ]];
    return row;
}

- (NSView *)makeKeyValueRow:(NSString *)title dotColor:(NSColor *)dotColor outValue:(NSTextField * __strong *)outValue {
    NSView *row = [[NSView alloc] initWithFrame:NSZeroRect];
    row.translatesAutoresizingMaskIntoConstraints = NO;

    NSTextField *name = [NSTextField labelWithString:title];
    name.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];
    name.textColor = [NSColor colorWithWhite:0.90 alpha:1.0];
    name.translatesAutoresizingMaskIntoConstraints = NO;

    NSTextField *val = [NSTextField labelWithString:@"—"];
    val.font = [NSFont monospacedDigitSystemFontOfSize:12.5 weight:NSFontWeightMedium];
    val.textColor = NSColor.whiteColor;
    val.alignment = NSTextAlignmentRight;
    val.translatesAutoresizingMaskIntoConstraints = NO;
    *outValue = val;

    [row addSubview:name];
    [row addSubview:val];

    NSMutableArray<NSLayoutConstraint *> *c = [NSMutableArray arrayWithArray:@[
        [row.widthAnchor constraintEqualToConstant:kRamContentWidth],
        [row.heightAnchor constraintEqualToConstant:18],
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
            [dot.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:2],
            [dot.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [dot.widthAnchor constraintEqualToConstant:10],
            [dot.heightAnchor constraintEqualToConstant:10],
            [name.leadingAnchor constraintEqualToAnchor:dot.trailingAnchor constant:7],
        ]];
    } else {
        [c addObject:[name.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:2]];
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

// MARK: - Process Icon Resolution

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

// MARK: - CPU Popover

- (MSGraph *)graphIn:(NSStackView *)stack cpu:(BOOL)cpu {
    MSGraph *graph = [[MSGraph alloc] initWithFrame:NSZeroRect];
    graph.engine = _engine;
    graph.cpu = cpu;
    graph.translatesAutoresizingMaskIntoConstraints = NO;
    [graph setAccessibilityElement:YES];
    [graph setAccessibilityRole:NSAccessibilityImageRole];
    [graph setAccessibilityLabel:@"CPU utilization history, zero to one hundred percent"];
    [stack addArrangedSubview:graph];
    [NSLayoutConstraint activateConstraints:@[
        [graph.widthAnchor constraintEqualToConstant:324],
        [graph.heightAnchor constraintEqualToConstant:44]]];
    return graph;
}

- (void)makeCpuPopover {
    _cpuPopover = [[NSPopover alloc] init];
    _cpuPopover.behavior = NSPopoverBehaviorTransient;
    _cpuPopover.animates = NO;
    _cpuPopover.delegate = self;

    NSStackView *body = [self stack];
    body.spacing = 10;
    body.edgeInsets = NSEdgeInsetsMake(10, 14, 14, 14);
    [body addArrangedSubview:[self makeHeaderWithTitle:@"CPU" width:324]];
    _cpu = [self detailIn:body];
    _coreRows = [self stack];
    _coreRows.spacing = 2;
    NSScrollView *coreScroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    coreScroll.drawsBackground = NO;
    coreScroll.hasVerticalScroller = YES;
    coreScroll.documentView = _coreRows;
    _coreRows.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [_coreRows.leadingAnchor constraintEqualToAnchor:coreScroll.contentView.leadingAnchor],
        [_coreRows.topAnchor constraintEqualToAnchor:coreScroll.contentView.topAnchor],
        [_coreRows.widthAnchor constraintEqualToAnchor:coreScroll.contentView.widthAnchor],
        [coreScroll.widthAnchor constraintEqualToConstant:324],
        [coreScroll.heightAnchor constraintEqualToConstant:110]]];
    [coreScroll setAccessibilityLabel:@"Logical CPU utilization"];
    [body addArrangedSubview:coreScroll];
    _cpuGraph = [self graphIn:body cpu:YES];

    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = body;
    _cpuPopover.contentViewController = controller;
}

- (void)updateCpuPopover {
    Load load = _snapshot.cpu;
    NSString *stats = _snapshot.cpuValid ? [NSString stringWithFormat:@"%@ busy   %@ user   %@ system   %@ idle",
        [self percent:load.busy], [self percent:load.user], [self percent:load.system], [self percent:load.idle]] : @"CPU utilization  —";
    NSString *logical = _snapshot.logical ? [NSString stringWithFormat:@"%u", _snapshot.logical] : @"—";
    NSString *physical = _snapshot.physical ? [NSString stringWithFormat:@"%u", _snapshot.physical] : @"—";
    _cpu.stringValue = [NSString stringWithFormat:@"%@\n%@ logical cores   %@ physical cores", stats, logical, physical];

    BOOL showCores = [self flag:@"cores"];
    _coreRows.enclosingScrollView.hidden = !showCores;
    if (showCores) {
        const double *values;
        size_t count = ms_cores(_engine, &values);
        NSArray<NSView *> *rows = _coreRows.arrangedSubviews;
        if (rows.count != count) {
            for (NSView *row in rows) [row removeFromSuperview];
            for (size_t i = 0; i < count; i++) {
                NSString *title = [NSString stringWithFormat:@"Logical %zu", i + 1];
                NSTextField *label = [NSTextField labelWithString:title];
                label.font = [NSFont systemFontOfSize:11];
                NSLevelIndicator *bar = [[NSLevelIndicator alloc] initWithFrame:NSZeroRect];
                bar.levelIndicatorStyle = NSLevelIndicatorStyleContinuousCapacity;
                bar.maxValue = 100;
                [bar setAccessibilityLabel:title];
                NSStackView *row = [NSStackView stackViewWithViews:@[label, bar]];
                [bar.widthAnchor constraintEqualToConstant:210].active = YES;
                [_coreRows addArrangedSubview:row];
            }
            rows = _coreRows.arrangedSubviews;
        }
        for (size_t i = 0; i < count; i++) {
            NSStackView *row = (NSStackView *)rows[i];
            NSLevelIndicator *bar = (NSLevelIndicator *)row.arrangedSubviews.lastObject;
            bar.hidden = !isfinite(values[i]);
            if (!bar.hidden) bar.doubleValue = values[i];
        }
    }

    NSInteger duration = [self choice:@"duration" maximum:2 fallback:1];
    double seconds[] = {60, 300, 900};
    _cpuGraph.hidden = ![self flag:@"cpuHistory"];
    _cpuGraph.duration = seconds[duration];
    if (!_cpuGraph.hidden) _cpuGraph.needsDisplay = YES;

    [_cpuPopover.contentViewController.view layoutSubtreeIfNeeded];
    _cpuPopover.contentSize = _cpuPopover.contentViewController.view.fittingSize;
}

// MARK: - RAM Popover (Dark Mode Stats-style)

- (void)makeRamPopover {
    _ramPopover = [[NSPopover alloc] init];
    _ramPopover.behavior = NSPopoverBehaviorTransient;
    _ramPopover.animates = NO;
    _ramPopover.delegate = self;
    _ramPopover.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];

    MSDarkCanvas *canvas = [[MSDarkCanvas alloc] initWithFrame:NSZeroRect];
    canvas.translatesAutoresizingMaskIntoConstraints = NO;

    NSStackView *body = [self stack];
    body.spacing = 10;
    body.edgeInsets = NSEdgeInsetsMake(10, 14, 14, 14);
    body.translatesAutoresizingMaskIntoConstraints = NO;

    // 1. Header bar
    [body addArrangedSubview:[self makeHeaderWithTitle:@"RAM" width:kRamContentWidth]];

    // 2. Top Gauges (Pressure + Donut)
    _pressureGauge = [[MSPressureGauge alloc] initWithFrame:NSZeroRect];
    _pressureGauge.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [_pressureGauge.widthAnchor constraintEqualToConstant:92],
        [_pressureGauge.heightAnchor constraintEqualToConstant:86]]];

    _donutGauge = [[MSDonutGauge alloc] initWithFrame:NSZeroRect];
    _donutGauge.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [_donutGauge.widthAnchor constraintEqualToConstant:86],
        [_donutGauge.heightAnchor constraintEqualToConstant:86]]];

    NSStackView *gauges = [NSStackView stackViewWithViews:@[_pressureGauge, _donutGauge]];
    gauges.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    gauges.alignment = NSLayoutAttributeCenterY;
    gauges.spacing = 24;
    gauges.translatesAutoresizingMaskIntoConstraints = NO;

    NSView *gaugesContainer = [[NSView alloc] initWithFrame:NSZeroRect];
    gaugesContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [gaugesContainer addSubview:gauges];
    [NSLayoutConstraint activateConstraints:@[
        [gaugesContainer.widthAnchor constraintEqualToConstant:kRamContentWidth],
        [gaugesContainer.heightAnchor constraintEqualToConstant:90],
        [gauges.centerXAnchor constraintEqualToAnchor:gaugesContainer.centerXAnchor],
        [gauges.centerYAnchor constraintEqualToAnchor:gaugesContainer.centerYAnchor],
    ]];
    [body addArrangedSubview:gaugesContainer];

    // 3. Usage History
    NSStackView *historyStack = [self stack];
    historyStack.spacing = 6;
    [historyStack addArrangedSubview:[self makeSectionDivider:@"USAGE HISTORY" width:kRamContentWidth]];
    _ramHistoryGraph = [[MSAreaGraph alloc] initWithFrame:NSZeroRect];
    _ramHistoryGraph.engine = _engine;
    _ramHistoryGraph.translatesAutoresizingMaskIntoConstraints = NO;
    [_ramHistoryGraph setAccessibilityElement:YES];
    [_ramHistoryGraph setAccessibilityRole:NSAccessibilityImageRole];
    [_ramHistoryGraph setAccessibilityLabel:@"Memory utilization history"];
    [historyStack addArrangedSubview:_ramHistoryGraph];
    [NSLayoutConstraint activateConstraints:@[
        [_ramHistoryGraph.widthAnchor constraintEqualToConstant:kRamContentWidth],
        [_ramHistoryGraph.heightAnchor constraintEqualToConstant:80]]];
    _historySection = historyStack;
    [body addArrangedSubview:historyStack];

    // 4. Details
    NSStackView *detailsStack = [self stack];
    detailsStack.spacing = 6;
    [detailsStack addArrangedSubview:[self makeSectionDivider:@"DETAILS" width:kRamContentWidth]];
    [detailsStack addArrangedSubview:[self makeKeyValueRow:@"Used:" dotColor:nil outValue:&_usedValue]];

    _usageBar = [[MSSegmentedBar alloc] initWithFrame:NSZeroRect];
    _usageBar.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [_usageBar.widthAnchor constraintEqualToConstant:kRamContentWidth],
        [_usageBar.heightAnchor constraintEqualToConstant:9]]];
    [detailsStack addArrangedSubview:_usageBar];

    [detailsStack addArrangedSubview:[self makeKeyValueRow:@"App:" dotColor:ColorApp() outValue:&_appValue]];
    [detailsStack addArrangedSubview:[self makeKeyValueRow:@"Wired:" dotColor:ColorWired() outValue:&_wiredValue]];
    [detailsStack addArrangedSubview:[self makeKeyValueRow:@"Compressed:" dotColor:ColorCompressed() outValue:&_compressedValue]];
    [detailsStack addArrangedSubview:[self makeKeyValueRow:@"Free:" dotColor:ColorFree() outValue:&_freeValue]];
    _swapRow = [self makeKeyValueRow:@"Swap:" dotColor:nil outValue:&_swapValue];
    [detailsStack addArrangedSubview:_swapRow];
    [body addArrangedSubview:detailsStack];

    // 5. Top Processes
    NSStackView *procStack = [self stack];
    procStack.spacing = 5;
    [procStack addArrangedSubview:[self makeSectionDivider:@"TOP PROCESSES" width:kRamContentWidth]];

    NSView *colHeader = [[NSView alloc] initWithFrame:NSZeroRect];
    colHeader.translatesAutoresizingMaskIntoConstraints = NO;
    NSTextField *procCol = [NSTextField labelWithString:@"Process"];
    procCol.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
    procCol.textColor = ColorMutedText();
    procCol.translatesAutoresizingMaskIntoConstraints = NO;
    NSTextField *usageCol = [NSTextField labelWithString:@"Usage"];
    usageCol.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
    usageCol.textColor = ColorMutedText();
    usageCol.alignment = NSTextAlignmentRight;
    usageCol.translatesAutoresizingMaskIntoConstraints = NO;
    [colHeader addSubview:procCol];
    [colHeader addSubview:usageCol];
    [NSLayoutConstraint activateConstraints:@[
        [colHeader.widthAnchor constraintEqualToConstant:kRamContentWidth],
        [colHeader.heightAnchor constraintEqualToConstant:15],
        [procCol.leadingAnchor constraintEqualToAnchor:colHeader.leadingAnchor constant:22],
        [procCol.centerYAnchor constraintEqualToAnchor:colHeader.centerYAnchor],
        [usageCol.trailingAnchor constraintEqualToAnchor:colHeader.trailingAnchor],
        [usageCol.centerYAnchor constraintEqualToAnchor:colHeader.centerYAnchor],
    ]];
    [procStack addArrangedSubview:colHeader];

    _processRowViews = [NSMutableArray arrayWithCapacity:kTopProcessCount];
    _processIcons = [NSMutableArray arrayWithCapacity:kTopProcessCount];
    _processNames = [NSMutableArray arrayWithCapacity:kTopProcessCount];
    _processUsages = [NSMutableArray arrayWithCapacity:kTopProcessCount];

    for (NSInteger i = 0; i < kTopProcessCount; i++) {
        NSView *row = [[NSView alloc] initWithFrame:NSZeroRect];
        row.translatesAutoresizingMaskIntoConstraints = NO;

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
            [row.widthAnchor constraintEqualToConstant:kRamContentWidth],
            [row.heightAnchor constraintEqualToConstant:19],
            [icon.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
            [icon.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [icon.widthAnchor constraintEqualToConstant:15],
            [icon.heightAnchor constraintEqualToConstant:15],
            [name.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:7],
            [name.trailingAnchor constraintLessThanOrEqualToAnchor:usage.leadingAnchor constant:-8],
            [name.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [usage.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
            [usage.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        ]];

        [_processRowViews addObject:row];
        [_processIcons addObject:icon];
        [_processNames addObject:name];
        [_processUsages addObject:usage];
        [procStack addArrangedSubview:row];
    }
    [body addArrangedSubview:procStack];

    [canvas addSubview:body];
    [NSLayoutConstraint activateConstraints:@[
        [canvas.widthAnchor constraintEqualToConstant:kRamPopoverWidth],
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
        double freeRatio = (double)freeBytes / total;
        double usedPct = 100.0 * (double)m.used / total;

        _donutGauge.appRatio = appRatio;
        _donutGauge.wiredRatio = wiredRatio;
        _donutGauge.compressedRatio = compRatio;
        _donutGauge.freeRatio = freeRatio;
        _donutGauge.centerText = [NSString stringWithFormat:@"%.0f%%", usedPct];
        _donutGauge.needsDisplay = YES;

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
        _donutGauge.centerText = @"—";
        _donutGauge.needsDisplay = YES;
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
    _historySection.hidden = ![self flag:@"memoryHistory"];
    _ramHistoryGraph.duration = seconds[duration];
    if (!_historySection.hidden) _ramHistoryGraph.needsDisplay = YES;

    NSInteger shown = MIN(_processCount, kTopProcessCount);
    for (NSInteger i = 0; i < kTopProcessCount; i++) {
        NSView *row = _processRowViews[(NSUInteger)i];
        if (i < shown && _processRows != NULL) {
            const MSProcessMemory *proc = &_processRows[i];
            NSString *name = proc->name[0] ? [NSString stringWithUTF8String:proc->name] : nil;
            _processIcons[(NSUInteger)i].image = [self iconForPid:proc->pid];
            _processNames[(NSUInteger)i].stringValue = name ?: @"Unknown";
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

- (void)toggleCpuPopover:(id)sender {
    (void)sender;
    if (_ramPopover.shown) [_ramPopover close];
    if (_cpuPopover.shown) { [_cpuPopover close]; return; }
    if (!_cpuPopover) [self makeCpuPopover];
    [self updateCpuPopover];
    [_cpuPopover showRelativeToRect:_cpuStatus.button.bounds ofView:_cpuStatus.button preferredEdge:NSRectEdgeMinY];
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
    [self schedule];
}

- (void)toggleFallback:(id)sender {
    (void)sender;
    if ([self module:@"memory"] != 2) {
        if (!_ramPopover) [self makeRamPopover];
        _nextSwap = 0;
        _processCount = (NSInteger)ms_processes(_engine, &_processRows);
        [self updateRamPopover];
        [_ramPopover showRelativeToRect:_fallbackStatus.button.bounds ofView:_fallbackStatus.button preferredEdge:NSRectEdgeMinY];
        [self schedule];
    } else if ([self module:@"cpu"] != 2) {
        if (!_cpuPopover) [self makeCpuPopover];
        [self updateCpuPopover];
        [_cpuPopover showRelativeToRect:_fallbackStatus.button.bounds ofView:_fallbackStatus.button preferredEdge:NSRectEdgeMinY];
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
    if (_pressureState == DISPATCH_MEMORYPRESSURE_CRITICAL) [self discardPopovers];
    [self schedule];
}

- (void)discardPopovers {
    _cpuPopover = nil;
    _coreRows = nil;
    _cpu = nil;
    _cpuGraph = nil;

    _ramPopover = nil;
    _pressureGauge = nil;
    _donutGauge = nil;
    _historySection = nil;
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

// MARK: - Settings & About

- (void)about:(id)sender {
    (void)sender;
    [_cpuPopover close];
    [_ramPopover close];
    [NSApp activateIgnoringOtherApps:YES];
    [NSApp orderFrontStandardAboutPanel:nil];
}

- (void)addSetting:(NSString *)name key:(NSString *)key items:(NSArray<NSString *> *)items to:(NSStackView *)column {
    NSControl *control;
    if (items) {
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        [popup addItemsWithTitles:items];
        control = popup;
    } else {
        control = [NSButton checkboxWithTitle:name target:self action:@selector(saveSetting:)];
    }
    control.identifier = key;
    control.target = self;
    control.action = @selector(saveSetting:);
    [control setAccessibilityLabel:name];
    _controls[key] = control;
    if (items) {
        NSStackView *row = [NSStackView stackViewWithViews:@[[NSTextField labelWithString:name], control]];
        [column addArrangedSubview:row];
    } else [column addArrangedSubview:control];
}

- (void)addLabelSetting:(NSString *)title key:(NSString *)key to:(NSStackView *)column {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.identifier = key;
    field.target = self;
    field.action = @selector(saveSetting:);
    field.cell.sendsActionOnEndEditing = YES;
    [field setAccessibilityLabel:title];
    [field.widthAnchor constraintEqualToConstant:110].active = YES;
    _controls[key] = field;
    [column addArrangedSubview:[NSStackView stackViewWithViews:@[[NSTextField labelWithString:title], field]]];
}

- (void)makeSettings {
    _controls = [NSMutableDictionary dictionary];
    NSStackView *left = [self stack], *right = [self stack];
    left.spacing = right.spacing = 8;
    NSArray *modes = @[@"Enabled", @"Hidden", @"Disabled"];
    [self addHeading:@"General" to:left];
    _login = [NSButton checkboxWithTitle:@"Launch at Login" target:self action:@selector(changeLogin:)];
    [left addArrangedSubview:_login];
    _loginMessage = [self detailIn:left];
    [_loginMessage.widthAnchor constraintLessThanOrEqualToConstant:230].active = YES;
    [left addArrangedSubview:[NSButton buttonWithTitle:@"Open Login Items…" target:self action:@selector(openLoginItems:)]];
    [self addSetting:@"Adaptive refresh" key:@"adaptive" items:nil to:left];
    [self addSetting:@"Refresh interval (s)" key:@"interval" items:Intervals() to:left];
    [left addArrangedSubview:[NSButton buttonWithTitle:@"Reset to Defaults" target:self action:@selector(resetSettings:)]];
    [self addHeading:@"CPU" to:left];
    [self addSetting:@"Module" key:@"cpu" items:modes to:left];
    [self addSetting:@"Per-core details" key:@"cores" items:nil to:left];
    [self addSetting:@"CPU history" key:@"cpuHistory" items:nil to:left];
    [self addHeading:@"Memory" to:right];
    [self addSetting:@"Module" key:@"memory" items:modes to:right];
    [self addSetting:@"Memory pressure" key:@"pressure" items:nil to:right];
    [self addSetting:@"Swap details" key:@"swap" items:nil to:right];
    [self addSetting:@"Memory history" key:@"memoryHistory" items:nil to:right];
    [self addHeading:@"Appearance" to:right];
    [self addSetting:@"Labels" key:@"style" items:@[@"Full", @"Short", @"None", @"Custom"] to:right];
    [self addLabelSetting:@"CPU label" key:@"cpuLabel" to:right];
    [self addLabelSetting:@"Memory label" key:@"memoryLabel" to:right];
    [self addSetting:@"Precision" key:@"precision" items:@[@"Integer", @"One decimal"] to:right];
    [self addSetting:@"Order" key:@"order" items:@[@"CPU first", @"Memory first"] to:right];
    [self addSetting:@"Memory format" key:@"memoryFormat" items:@[@"Percentage", @"Used GiB"] to:right];
    [self addSetting:@"Show separator" key:@"separator" items:nil to:right];
    [self addSetting:@"History window" key:@"duration" items:Durations() to:right];
    NSStackView *form = [NSStackView stackViewWithViews:@[left, right]];
    form.alignment = NSLayoutAttributeTop;
    form.spacing = 30;
    NSSize size = form.fittingSize;
    const CGFloat verticalInset = 18, horizontalInset = 20;
    NSRect frame = NSMakeRect(0, 0, size.width + 2 * horizontalInset, size.height + 2 * verticalInset);
    _settings = [[NSWindow alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    _settings.releasedWhenClosed = NO;
    _settings.title = @"Macstats Settings";
    NSView *content = _settings.contentView;
    form.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:form];
    [NSLayoutConstraint activateConstraints:@[
        [form.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:horizontalInset],
        [form.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-horizontalInset],
        [form.topAnchor constraintEqualToAnchor:content.topAnchor constant:verticalInset],
        [form.bottomAnchor constraintLessThanOrEqualToAnchor:content.bottomAnchor constant:-verticalInset]]];
    [_settings center];
}

- (void)reloadSettings {
    for (NSString *key in _controls) {
        NSControl *control = _controls[key];
        if ([control isKindOfClass:NSPopUpButton.class]) {
            NSPopUpButton *popup = (NSPopUpButton *)control;
            NSInteger fallback = [@[@"interval", @"duration"] containsObject:key] ? 1 : 0;
            [popup selectItemAtIndex:[self choice:key maximum:popup.numberOfItems - 1 fallback:fallback]];
        } else if ([control isKindOfClass:NSButton.class]) {
            ((NSButton *)control).state = [self flag:key] ? NSControlStateValueOn : NSControlStateValueOff;
        } else control.stringValue = [self label:key fallback:[key isEqualToString:@"cpuLabel"] ? @"CPU" : @"RAM"];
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
    _login.state = state == SMAppServiceStatusEnabled || state == SMAppServiceStatusRequiresApproval;
    _loginMessage.stringValue = state == SMAppServiceStatusRequiresApproval ? @"Approval required in System Settings." : @"";
}

- (void)applicationDidBecomeActive:(NSNotification *)note { (void)note; if (_settings.visible) [self updateLogin]; }

- (void)changeLogin:(id)sender {
    (void)sender;
    NSError *error = nil;
    SMAppService *service = SMAppService.mainAppService;
    BOOL success = _login.state == NSControlStateValueOn ? [service registerAndReturnError:&error] : [service unregisterAndReturnError:&error];
    [self updateLogin];
    if (!success) _loginMessage.stringValue = error.localizedDescription ?: @"Could not update Login Items.";
}

- (void)openLoginItems:(id)sender { (void)sender; [SMAppService openSystemSettingsLoginItems]; }

- (void)applicationWillTerminate:(NSNotification *)note {
    (void)note;
    [_timer invalidate];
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
