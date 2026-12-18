// PanelView.mm
// The custom panel for TB Level-Loc, laid out like the Level-Loc's 2U front panel:
// a brushed silver faceplate between black rack ears, the big INPUT LEVEL knob on the
// left (gold cap, dark grey knurled skirt, black 0-10 scale), the TB electronic logo
// where the unit has its maker's name, a plain nameplate, the three-position DISTANCE
// SELECTOR slide in the middle, the red lamp over the power toggle, and the MASTER
// CONTROL LEVEL-LOC / BYPASS rocker on the right. Original artwork (no maker's logo or
// badge). Below it, the plugin strip: the rear INPUT / OUTPUT IMPEDANCE switches, an
// OUTPUT trim, the presets and the readout.
// Every switch lights up on its engaged side.
//
// Cocoa, manual retain/release, and only APIs that exist in Mac OS X 10.8.
// Everything is drawn in code; no image files.

#import <Cocoa/Cocoa.h>

#include "Editor.h"
#include "Params.h"
#include "Presets.h"
#include "TBLogo.h"

#include <cmath>
#include <cstdio>
#include <cstring>

using namespace tbll;

namespace
{

enum CtlType { kCtlKnob, kCtlSmallKnob, kCtlRocker, kCtlMaster, kCtlSlide3, kCtlToggle };

struct Ctl
{
    int param;
    int type;
    CGFloat cx, cy, r;
    const char* label;      // title; also the readout name
    const char* posA;       // rocker bottom (off) / small knob left
    const char* posB;       // rocker top (on) / small knob right
};

const CGFloat kCheek = 48.0;            // black rack ears
const CGFloat kStripTop = 262.0;

const Ctl kCtls[] = {
    // Front panel, left to right as on the unit
    { kInputLevel,  kCtlKnob,      192, 124, 40, "INPUT LEVEL",       0, 0 },
    { kDistanceSel, kCtlSlide3,    612, 184, 0,  "DISTANCE SELECTOR", 0, 0 },
    { kPower,       kCtlToggle,    912, 170, 0,  "POWER",             "OFF", "ON" },
    { kBypass,      kCtlMaster,   1050, 129, 0,  "MASTER CONTROL",    "BYPASS", "LEVEL-LOC" },
    // Plugin strip
    { kInImp,       kCtlRocker,     60, 332, 0,  "INPUT",    "LO",   "HI" },
    { kOutImp,      kCtlRocker,    132, 332, 0,  "OUTPUT",   "LO",   "HI" },
    { kOutput,      kCtlSmallKnob, 240, 328, 19, "OUTPUT",   "-12",  "+12" },
};
const int kNumCtls = (int) (sizeof (kCtls) / sizeof (kCtls[0]));

const CGFloat kSlideW = 66.0, kSlideH = 18.0, kSlidePitch = 22.0;
const CGFloat kLegendY = 212.0;
const CGFloat kLegendX[3] = { 552.0, 612.0, 676.0 };
const char* const kLegend[3] = { "6\" OR LESS", "12\"", "18\" OR MORE" };

const NSRect kLampRect = { { 902.0, 99.0 }, { 20.0, 20.0 } };

// Presets and readout in the strip
const NSRect kSaveRect = { { 668.0, 320.0 }, { 50.0, 24.0 } };
const CGFloat kSlotX0 = 728.0, kSlotPitch = 27.0, kSlotW = 24.0, kSlotY = 320.0, kSlotH = 24.0;
const NSRect kReadoutRect = { { 954.0, 307.0 }, { 230.0, 50.0 } };
inline NSRect slotRect (int k) { return NSMakeRect (kSlotX0 + k * kSlotPitch, kSlotY, kSlotW, kSlotH); }

const double kFrameRate = 20.0;

// Pointer angle (radians, 0 = up, clockwise positive) for a 0..1 value.
inline CGFloat valueAngle (CGFloat v) { return (CGFloat) ((-150.0 + 300.0 * v) * M_PI / 180.0); }

inline NSPoint polar (CGFloat cx, CGFloat cy, CGFloat r, CGFloat a)
{
    return NSMakePoint (cx + r * std::sin (a), cy - r * std::cos (a));
}

NSColor* rgb (int r, int g, int b) { return [NSColor colorWithCalibratedRed: r / 255.0 green: g / 255.0 blue: b / 255.0 alpha: 1.0]; }
NSColor* rgba (int r, int g, int b, double a) { return [NSColor colorWithCalibratedRed: r / 255.0 green: g / 255.0 blue: b / 255.0 alpha: a]; }

NSFont* boldFont (CGFloat size)
{
    NSFont* f = [NSFont fontWithName: @"Helvetica-Bold" size: size];
    return f ? f : [NSFont boldSystemFontOfSize: size];
}

NSFont* plainFont (CGFloat size)
{
    NSFont* f = [NSFont fontWithName: @"Helvetica" size: size];
    return f ? f : [NSFont systemFontOfSize: size];
}

NSFont* lightFont (CGFloat size)
{
    NSFont* f = [NSFont fontWithName: @"Helvetica-Light" size: size];
    return f ? f : plainFont (size);
}

void drawText (const char* s, NSFont* font, NSColor* color, CGFloat cx, CGFloat cy)
{
    NSString* str = [NSString stringWithUTF8String: s];
    NSDictionary* attrs = [NSDictionary dictionaryWithObjectsAndKeys:
                             font, NSFontAttributeName, color, NSForegroundColorAttributeName, nil];
    const NSSize sz = [str sizeWithAttributes: attrs];
    [str drawAtPoint: NSMakePoint (cx - sz.width * 0.5, cy - sz.height * 0.5) withAttributes: attrs];
}

void drawTextLeft (const char* s, NSFont* font, NSColor* color, CGFloat x, CGFloat cy)
{
    NSString* str = [NSString stringWithUTF8String: s];
    NSDictionary* attrs = [NSDictionary dictionaryWithObjectsAndKeys:
                             font, NSFontAttributeName, color, NSForegroundColorAttributeName, nil];
    const NSSize sz = [str sizeWithAttributes: attrs];
    [str drawAtPoint: NSMakePoint (x, cy - sz.height * 0.5) withAttributes: attrs];
}

void drawTextRight (const char* s, NSFont* font, NSColor* color, CGFloat x, CGFloat cy)
{
    NSString* str = [NSString stringWithUTF8String: s];
    NSDictionary* attrs = [NSDictionary dictionaryWithObjectsAndKeys:
                             font, NSFontAttributeName, color, NSForegroundColorAttributeName, nil];
    const NSSize sz = [str sizeWithAttributes: attrs];
    [str drawAtPoint: NSMakePoint (x - sz.width, cy - sz.height * 0.5) withAttributes: attrs];
}

void strokeLine (CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1, CGFloat w)
{
    NSBezierPath* p = [NSBezierPath bezierPath];
    [p moveToPoint: NSMakePoint (x0, y0)];
    [p lineToPoint: NSMakePoint (x1, y1)];
    [p setLineWidth: w];
    [p stroke];
}

// A small red indicator LED, lit or dark
void drawLed (CGFloat cx, CGFloat cy, CGFloat r, bool lit)
{
    NSBezierPath* p = [NSBezierPath bezierPathWithOvalInRect: NSMakeRect (cx - r, cy - r, 2 * r, 2 * r)];
    if (lit)
    {
        [NSGraphicsContext saveGraphicsState];
        NSShadow* sh = [[[NSShadow alloc] init] autorelease];
        [sh setShadowOffset: NSMakeSize (0.0, 0.0)];
        [sh setShadowBlurRadius: 8.0];
        [sh setShadowColor: rgba (255, 40, 20, 1.0)];
        [sh set];
        [rgb (240, 40, 24) set];
        [p fill];
        [NSGraphicsContext restoreGraphicsState];
        NSGradient* g = [[[NSGradient alloc] initWithStartingColor: rgb (255, 110, 84) endingColor: rgb (226, 22, 12)] autorelease];
        [g drawInBezierPath: p relativeCenterPosition: NSMakePoint (-0.2, -0.3)];
    }
    else
    {
        NSGradient* g = [[[NSGradient alloc] initWithStartingColor: rgb (120, 40, 36) endingColor: rgb (60, 14, 12)] autorelease];
        [g drawInBezierPath: p relativeCenterPosition: NSMakePoint (-0.2, -0.3)];
    }
    [rgb (40, 14, 12) set];
    [p setLineWidth: 0.6];
    [p stroke];
}

} // namespace

//==============================================================================
// Font size for one line in the readout: the usual size, or smaller so the
// whole text fits (a 40-character preset name never needs scrolling)
static CGFloat fitFontSize (const char* s, CGFloat size, CGFloat maxW)
{
    if (! s || ! *s) return size;
    NSString* str = [NSString stringWithUTF8String: s];
    if (! str) return size;
    NSDictionary* a = [NSDictionary dictionaryWithObject: boldFont (size) forKey: NSFontAttributeName];
    const CGFloat w = [str sizeWithAttributes: a].width;
    if (w <= maxW || w <= 0.0) return size;
    const CGFloat f = size * maxW / w;
    return f < 7.0 ? 7.0 : f;
}

@interface TBLevelLoc2026PanelView : NSView <NSTextFieldDelegate>
{
    EditorHost* host;
    float shown[kNumParams];
    NSTimer* timer;
    int dragCtl;
    CGFloat dragStartY, dragStartValue;
    int readoutParam;
    bool saveMode;
    int activePreset;
    bool presetUsed[kNumPresetSlots];
    char status[96];
    NSTextField* nameField;   // naming a preset, over the readout
    NSTextField* retiredField;// a finished one, taken away once its own event is over
    int namingSlot;
}
- (id) initWithFrame: (NSRect) frame host: (EditorHost*) h;
- (void) shutdown;
@end

@implementation TBLevelLoc2026PanelView

- (id) initWithFrame: (NSRect) frame host: (EditorHost*) h
{
    self = [super initWithFrame: frame];
    if (self)
    {
        host = h;
        for (int i = 0; i < kNumParams; ++i) shown[i] = host->getParam (i);
        dragCtl = -1;
        readoutParam = -1;
        saveMode = false;
        activePreset = -1;
        status[0] = 0;
        nameField = nil;
        retiredField = nil;
        namingSlot = -1;
        host->refreshPresets();
        for (int k = 0; k < kNumPresetSlots; ++k) presetUsed[k] = host->presetExists (k);
        timer = [[NSTimer timerWithTimeInterval: 1.0 / kFrameRate target: self selector: @selector (tick:)
                                       userInfo: nil repeats: YES] retain];
        [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSDefaultRunLoopMode];
        [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSEventTrackingRunLoopMode];
    }
    return self;
}

- (void) shutdown
{
    [NSObject cancelPreviousPerformRequestsWithTarget: self];
    namingSlot = -1;
    [self dropRetired];
    if (nameField)
    {
        [nameField setDelegate: nil];
        [nameField setTarget: nil];
        [nameField removeFromSuperview];
        [nameField release];
        nameField = nil;
    }
    if (timer) { [timer invalidate]; [timer release]; timer = nil; }
    host = 0;
}

- (void) dealloc
{
    [self shutdown];
    [super dealloc];
}

- (BOOL) isFlipped { return YES; }
- (BOOL) isOpaque { return YES; }
- (BOOL) acceptsFirstMouse: (NSEvent*) e { (void) e; return YES; }

// Host-side changes (automation, presets, session reload) redraw the panel.
- (void) tick: (NSTimer*) t
{
    (void) t;
    if (! host) return;
    bool changed = false;
    for (int i = 0; i < kNumParams; ++i)
    {
        const float v = host->getParam (i);
        if (v != shown[i]) { shown[i] = v; changed = true; }
    }
    if (changed) [self setNeedsDisplay: YES];
}

//------------------------------------------------------------------------------
// Drawing

- (void) drawScrewAt: (NSPoint) c
{
    NSBezierPath* p = [NSBezierPath bezierPathWithOvalInRect: NSMakeRect (c.x - 5.5, c.y - 5.5, 11, 11)];
    NSGradient* g = [[[NSGradient alloc] initWithStartingColor: rgb (240, 241, 243) endingColor: rgb (120, 123, 128)] autorelease];
    [g drawInBezierPath: p angle: -60.0];
    [rgb (70, 72, 76) set];
    [p setLineWidth: 0.7];
    [p stroke];
    strokeLine (c.x - 3.8, c.y + 1.2, c.x + 3.8, c.y - 1.2, 1.3);
}

- (void) drawBackground
{
    const NSRect b = [self bounds];
    NSColor* ink = [NSColor blackColor];

    // Black rack ears with their mounting slots
    [rgb (22, 22, 24) set];
    NSRectFill (NSMakeRect (0, 0, kCheek, kStripTop));
    NSRectFill (NSMakeRect (b.size.width - kCheek, 0, kCheek, kStripTop));
    NSGradient* cheekShine = [[[NSGradient alloc] initWithStartingColor: rgba (255, 255, 255, 0.16)
                                                            endingColor: rgba (255, 255, 255, 0.0)] autorelease];
    [cheekShine drawInRect: NSMakeRect (6, 0, 12, kStripTop) angle: 0.0];
    [cheekShine drawInRect: NSMakeRect (b.size.width - kCheek + 6, 0, 12, kStripTop) angle: 0.0];
    for (int s = 0; s < 2; ++s)
    {
        const CGFloat cx = s ? b.size.width - kCheek * 0.5 : kCheek * 0.5;
        for (int k = 0; k < 2; ++k)
        {
            const CGFloat cy = k ? 206.0 : 56.0;
            NSBezierPath* slot = [NSBezierPath bezierPathWithRoundedRect: NSMakeRect (cx - 8, cy - 5, 16, 10) xRadius: 5 yRadius: 5];
            [rgb (6, 6, 7) set];
            [slot fill];
            [rgba (255, 255, 255, 0.12) set];
            [slot setLineWidth: 0.8];
            [slot stroke];
        }
    }

    // Brushed silver faceplate
    const CGFloat x0 = kCheek, w = b.size.width - 2.0 * kCheek;
    NSGradient* face = [[[NSGradient alloc] initWithStartingColor: rgb (220, 222, 224)
                                                      endingColor: rgb (188, 191, 195)] autorelease];
    [face drawInRect: NSMakeRect (x0, 0, w, kStripTop) angle: 90.0];
    for (CGFloat y = 3.0; y < kStripTop; y += 3.0)
    {
        [rgba (255, 255, 255, (((int) y / 3) % 3 == 0) ? 0.10 : 0.04) set];
        NSRectFill (NSMakeRect (x0, y, w, 1.0));
    }
    [rgb (60, 62, 65) set];
    NSRectFill (NSMakeRect (x0, 0, w, 2.0));
    NSRectFill (NSMakeRect (x0, 0, 1.0, kStripTop));
    NSRectFill (NSMakeRect (x0 + w - 1.0, 0, 1.0, kStripTop));

    // Plugin strip
    NSGradient* strip = [[[NSGradient alloc] initWithStartingColor: rgb (196, 199, 203)
                                                       endingColor: rgb (166, 170, 175)] autorelease];
    [strip drawInRect: NSMakeRect (0, kStripTop, b.size.width, b.size.height - kStripTop) angle: 90.0];
    [rgb (30, 30, 32) set];
    NSRectFill (NSMakeRect (0, kStripTop, b.size.width, 2.0));
    [rgb (238, 240, 242) set];
    NSRectFill (NSMakeRect (0, kStripTop + 2.0, b.size.width, 1.0));

    // Screws: top centre, above and below the MASTER CONTROL
    [self drawScrewAt: NSMakePoint (600, 16)];
    [self drawScrewAt: NSMakePoint (1050, 76)];
    [self drawScrewAt: NSMakePoint (1050, 184)];

    // The TB electronic logo where the unit has its maker's name
    tblogo::drawTBLogo (NSMakeRect (328.0, 40.0, 140.0, 62.0));

    // Nameplate: the plugin's own name in a thin frame
    {
        const NSRect plate = NSMakeRect (520.5, 38.5, 160.0, 62.0);
        NSGradient* g = [[[NSGradient alloc] initWithStartingColor: rgb (236, 237, 239) endingColor: rgb (204, 206, 209)] autorelease];
        [g drawInRect: plate angle: 90.0];
        [rgb (24, 24, 26) set];
        NSBezierPath* p = [NSBezierPath bezierPathWithRect: plate];
        [p setLineWidth: 2.0];
        [p stroke];
        NSBezierPath* q = [NSBezierPath bezierPathWithRect: NSInsetRect (plate, 4.0, 4.0)];
        [q setLineWidth: 0.8];
        [q stroke];
        drawText ("LEVEL-LOC", lightFont (25.0), ink, NSMidX (plate), NSMidY (plate));
    }
    drawText ("AUDIO LEVEL CONTROLLER", lightFont (15.0), ink, 826, 70);

    // DISTANCE SELECTOR legends and leader lines
    [ink set];
    strokeLine (612 - kSlidePitch - 8, 192, kLegendX[0] + 6, kLegendY - 9, 1.0);
    strokeLine (612, 194, 612, kLegendY - 9, 1.0);
    strokeLine (612 + kSlidePitch + 8, 192, kLegendX[2] - 6, kLegendY - 9, 1.0);
    drawText ("DISTANCE SELECTOR", boldFont (10.5), ink, 612, 242);
    // Chrome grommet beside the slide, as on the unit
    {
        NSBezierPath* g = [NSBezierPath bezierPathWithOvalInRect: NSMakeRect (690, 172, 13, 13)];
        NSGradient* gg = [[[NSGradient alloc] initWithStartingColor: rgb (250, 250, 252) endingColor: rgb (130, 133, 138)] autorelease];
        [gg drawInBezierPath: g angle: -60.0];
        [rgb (70, 72, 76) set];
        [g setLineWidth: 0.7];
        [g stroke];
        [rgb (40, 41, 44) set];
        [[NSBezierPath bezierPathWithOvalInRect: NSMakeRect (694, 176, 5, 5)] fill];
    }

    // INPUT LEVEL title under its knob, MASTER CONTROL under its switch
    drawText ("INPUT LEVEL", boldFont (11.0), ink, 192, 240);
    drawText ("MASTER", boldFont (10.0), ink, 1050, 220);
    drawText ("CONTROL", boldFont (10.0), ink, 1050, 234);

    // Strip group titles
    drawText ("IMPEDANCE", boldFont (9.0), ink, 96, 281);
    [ink set];
    strokeLine (30, 286.5, 30, 281.5, 1.0);  strokeLine (30, 281.5, 64, 281.5, 1.0);
    strokeLine (128, 281.5, 162, 281.5, 1.0); strokeLine (162, 281.5, 162, 286.5, 1.0);
}

- (void) drawScaleForCtl: (const Ctl&) c
{
    NSColor* ink = [NSColor blackColor];
    const CGFloat numR = c.r + 18.0;
    for (int i = 0; i < 11; ++i)
    {
        const CGFloat a = valueAngle (i / 10.0);
        NSBezierPath* t = [NSBezierPath bezierPath];
        [t moveToPoint: polar (c.cx, c.cy, c.r + 3.0, a)];
        [t lineToPoint: polar (c.cx, c.cy, c.r + 9.0, a)];
        [t setLineWidth: 2.8];
        [ink set];
        [t stroke];
        char num[4];
        std::snprintf (num, sizeof (num), "%d", i);
        const NSPoint p = polar (c.cx, c.cy, numR, a);
        drawText (num, plainFont (10.0), ink, p.x, p.y);
    }
}

// Gold-capped knob with a dark grey knurled skirt and a black pointer line.
- (void) drawKnobAt: (NSPoint) ctr radius: (CGFloat) r value: (CGFloat) v
{
    [NSGraphicsContext saveGraphicsState];
    NSShadow* sh = [[[NSShadow alloc] init] autorelease];
    [sh setShadowOffset: NSMakeSize (1.5, -2.5)];
    [sh setShadowBlurRadius: 4.0];
    [sh setShadowColor: [NSColor colorWithCalibratedWhite: 0.0 alpha: 0.45]];
    [sh set];
    [rgb (90, 93, 97) set];
    [[NSBezierPath bezierPathWithOvalInRect: NSMakeRect (ctr.x - r, ctr.y - r, 2 * r, 2 * r)] fill];
    [NSGraphicsContext restoreGraphicsState];

    const int ridges = 40;
    for (int k = 0; k < ridges; ++k)
    {
        const CGFloat a0 = (CGFloat) (2.0 * M_PI * k / ridges);
        const CGFloat a1 = (CGFloat) (2.0 * M_PI * (k + 0.5) / ridges);
        NSBezierPath* w = [NSBezierPath bezierPath];
        [w moveToPoint: ctr];
        [w lineToPoint: polar (ctr.x, ctr.y, r, a0)];
        [w lineToPoint: polar (ctr.x, ctr.y, r, a1)];
        [w closePath];
        const CGFloat lit = 0.5 + 0.5 * std::cos (a0 + 0.8);
        [[NSColor colorWithCalibratedWhite: 0.26 + 0.20 * lit alpha: 1.0] set];
        [w fill];
    }
    {
        NSBezierPath* rim = [NSBezierPath bezierPathWithOvalInRect: NSMakeRect (ctr.x - r, ctr.y - r, 2 * r, 2 * r)];
        [rgb (40, 41, 44) set];
        [rim setLineWidth: 0.8];
        [rim stroke];
    }

    const CGFloat rc = r * 0.74;
    NSBezierPath* capPath = [NSBezierPath bezierPathWithOvalInRect: NSMakeRect (ctr.x - rc, ctr.y - rc, 2 * rc, 2 * rc)];
    NSGradient* cap = [[[NSGradient alloc] initWithColorsAndLocations:
                           rgb (255, 244, 196), 0.0, rgb (226, 190, 104), 0.45, rgb (160, 122, 48), 1.0, nil] autorelease];
    [cap drawInBezierPath: capPath relativeCenterPosition: NSMakePoint (-0.35, -0.45)];
    for (int k = 1; k <= 4; ++k)
    {
        const CGFloat rr = rc * k / 5.0;
        NSBezierPath* ring = [NSBezierPath bezierPathWithOvalInRect: NSMakeRect (ctr.x - rr, ctr.y - rr, 2 * rr, 2 * rr)];
        [rgba (120, 86, 30, 0.18) set];
        [ring setLineWidth: 0.6];
        [ring stroke];
    }
    [rgb (120, 88, 32) set];
    [capPath setLineWidth: 0.8];
    [capPath stroke];

    const CGFloat a = valueAngle (v);
    NSBezierPath* line = [NSBezierPath bezierPath];
    [line moveToPoint: polar (ctr.x, ctr.y, r * 0.10, a)];
    [line lineToPoint: polar (ctr.x, ctr.y, r * 0.96, a)];
    [line setLineWidth: r > 24.0 ? 3.2 : 2.4];
    [line setLineCapStyle: NSRoundLineCapStyle];
    [rgb (16, 14, 12) set];
    [line stroke];
}

// Rocker: the pressed-in end is the engaged position, and it glows red.
- (void) drawRockerAt: (NSPoint) c width: (CGFloat) w height: (CGFloat) h on: (bool) on
{
    const NSRect bezel = NSMakeRect (c.x - w * 0.5 - 4, c.y - h * 0.5 - 4, w + 8, h + 8);
    NSBezierPath* bz = [NSBezierPath bezierPathWithRoundedRect: bezel xRadius: 4 yRadius: 4];
    [rgb (30, 31, 33) set];
    [bz fill];

    const NSRect top = NSMakeRect (c.x - w * 0.5, c.y - h * 0.5, w, h * 0.5);
    const NSRect bot = NSMakeRect (c.x - w * 0.5, c.y, w, h * 0.5);
    const NSRect pressed = on ? top : bot, raised = on ? bot : top;

    NSGradient* raisedG = [[[NSGradient alloc] initWithStartingColor: rgb (104, 106, 110) endingColor: rgb (52, 54, 57)] autorelease];
    [raisedG drawInRect: raised angle: on ? 90.0 : -90.0];

    // Engaged half: lit
    [NSGraphicsContext saveGraphicsState];
    NSShadow* sh = [[[NSShadow alloc] init] autorelease];
    [sh setShadowOffset: NSMakeSize (0.0, 0.0)];
    [sh setShadowBlurRadius: 7.0];
    [sh setShadowColor: rgba (255, 60, 40, 0.9)];
    [sh set];
    [rgb (232, 40, 26) set];
    NSRectFill (NSInsetRect (pressed, 1.0, 1.0));
    [NSGraphicsContext restoreGraphicsState];
    NSGradient* litG = [[[NSGradient alloc] initWithStartingColor: rgb (255, 156, 132) endingColor: rgb (214, 30, 18)] autorelease];
    [litG drawInRect: pressed relativeCenterPosition: NSMakePoint (0.0, 0.0)];

    // Legend marks: I on the top, O on the bottom
    [[NSColor colorWithCalibratedWhite: on ? 0.98 : 0.9 alpha: 1.0] set];
    NSRectFill (NSMakeRect (c.x - 1.0, c.y - h * 0.5 + 4, 2.0, h * 0.22));
    NSBezierPath* ring = [NSBezierPath bezierPathWithOvalInRect: NSMakeRect (c.x - 3.5, c.y + h * 0.5 - 4 - 7, 7, 7)];
    [ring setLineWidth: 1.5];
    [ring stroke];
    [rgb (20, 20, 22) set];
    NSRectFill (NSMakeRect (c.x - w * 0.5, c.y - 0.5, w, 1.0));
}

- (void) drawRocker: (const Ctl&) c
{
    NSColor* ink = [NSColor blackColor];
    const bool on = isOn (shown[c.param]);
    const CGFloat w = 20.0, h = 32.0;
    [self drawRockerAt: NSMakePoint (c.cx, c.cy) width: w height: h on: on];
    drawText (c.label, boldFont (9.5), ink, c.cx, c.cy - h * 0.5 - 13.0);
    drawTextLeft (c.posB, boldFont (8.5), on ? rgb (190, 20, 12) : ink, c.cx + w * 0.5 + 7.0, c.cy - h * 0.25);
    drawTextLeft (c.posA, boldFont (8.5), on ? ink : rgb (190, 20, 12), c.cx + w * 0.5 + 7.0, c.cy + h * 0.25);
}

// MASTER CONTROL: a bigger rocker, LEVEL-LOC up, BYPASS down, legends to its left
- (void) drawMaster: (const Ctl&) c
{
    NSColor* ink = [NSColor blackColor];
    const bool bypassed = isOn (shown[c.param]);
    const CGFloat w = 26.0, h = 50.0;
    [self drawRockerAt: NSMakePoint (c.cx, c.cy) width: w height: h on: ! bypassed];
    drawTextRight (c.posB, boldFont (10.0), bypassed ? ink : rgb (190, 20, 12), c.cx - w * 0.5 - 14.0, c.cy - h * 0.25);
    drawTextRight (c.posA, boldFont (10.0), bypassed ? rgb (190, 20, 12) : ink, c.cx - w * 0.5 - 14.0, c.cy + h * 0.25);
}

// Three-position slide: knob at 6" / 12" / 18", the engaged legend's LED lit
- (void) drawSlide3: (const Ctl&) c
{
    NSColor* ink = [NSColor blackColor];
    const int pos = stepIndex (shown[c.param], kDistCount);
    const NSRect body = NSMakeRect (c.cx - kSlideW * 0.5, c.cy - kSlideH * 0.5, kSlideW, kSlideH);
    // chrome escutcheon
    NSBezierPath* esc = [NSBezierPath bezierPathWithRoundedRect: NSInsetRect (body, -5, -4) xRadius: 3 yRadius: 3];
    NSGradient* eg = [[[NSGradient alloc] initWithStartingColor: rgb (246, 247, 249) endingColor: rgb (150, 153, 158)] autorelease];
    [eg drawInBezierPath: esc angle: -90.0];
    [rgb (90, 92, 96) set];
    [esc setLineWidth: 0.7];
    [esc stroke];
    NSBezierPath* bp = [NSBezierPath bezierPathWithRoundedRect: body xRadius: 2 yRadius: 2];
    [rgb (14, 14, 16) set];
    [bp fill];
    const CGFloat kw = 22.0;
    const CGFloat kx = c.cx + (pos - 1) * kSlidePitch;
    const NSRect knob = NSMakeRect (kx - kw * 0.5, NSMinY (body) + 2.0, kw, kSlideH - 4.0);
    NSGradient* g = [[[NSGradient alloc] initWithStartingColor: rgb (100, 102, 106) endingColor: rgb (36, 37, 40)] autorelease];
    [g drawInRect: knob angle: -90.0];
    [rgba (255, 255, 255, 0.28) set];
    for (int k = 1; k < 5; ++k) NSRectFill (NSMakeRect (NSMinX (knob) + 4.4 * k, NSMinY (knob) + 2.0, 1.0, knob.size.height - 4.0));

    for (int k = 0; k < 3; ++k)
    {
        const bool lit = k == pos;
        drawLed (kLegendX[k], kLegendY - 7.0, 4.2, lit);
        drawText (kLegend[k], boldFont (9.0), lit ? rgb (190, 20, 12) : ink, kLegendX[k], kLegendY + 6.0);
    }
}

// Power toggle: chrome bat on a hex nut, up = ON; the lamp above shows the unit is on
- (void) drawToggle: (const Ctl&) c
{
    NSColor* ink = [NSColor blackColor];
    const bool on = isOn (shown[c.param]);
    // hex nut
    NSBezierPath* nut = [NSBezierPath bezierPath];
    for (int k = 0; k < 6; ++k)
    {
        const NSPoint p = polar (c.cx, c.cy, 11.0, (CGFloat) (M_PI / 6.0 + k * M_PI / 3.0));
        if (k == 0) [nut moveToPoint: p]; else [nut lineToPoint: p];
    }
    [nut closePath];
    NSGradient* ng = [[[NSGradient alloc] initWithStartingColor: rgb (246, 247, 249) endingColor: rgb (120, 123, 128)] autorelease];
    [ng drawInBezierPath: nut angle: -60.0];
    [rgb (70, 72, 76) set];
    [nut setLineWidth: 0.7];
    [nut stroke];
    [rgb (30, 31, 33) set];
    [[NSBezierPath bezierPathWithOvalInRect: NSMakeRect (c.cx - 5, c.cy - 5, 10, 10)] fill];
    // bat
    const CGFloat dir = on ? -1.0 : 1.0, len = 20.0;
    NSBezierPath* bat = [NSBezierPath bezierPath];
    [bat moveToPoint: NSMakePoint (c.cx - 2.6, c.cy)];
    [bat lineToPoint: NSMakePoint (c.cx - 3.4, c.cy + dir * len)];
    [bat lineToPoint: NSMakePoint (c.cx + 3.4, c.cy + dir * len)];
    [bat lineToPoint: NSMakePoint (c.cx + 2.6, c.cy)];
    [bat closePath];
    NSGradient* bg = [[[NSGradient alloc] initWithStartingColor: rgb (250, 250, 252) endingColor: rgb (110, 113, 118)] autorelease];
    [bg drawInBezierPath: bat angle: 0.0];
    NSBezierPath* tip = [NSBezierPath bezierPathWithOvalInRect: NSMakeRect (c.cx - 4.5, c.cy + dir * len - 4.5, 9, 9)];
    [bg drawInBezierPath: tip angle: -45.0];
    [rgb (80, 82, 86) set];
    [tip setLineWidth: 0.6];
    [tip stroke];
    drawTextLeft (c.posB, boldFont (8.5), on ? rgb (190, 20, 12) : ink, c.cx + 15.0, c.cy - 12.0);
    drawTextLeft (c.posA, boldFont (8.5), on ? ink : rgb (190, 20, 12), c.cx + 15.0, c.cy + 12.0);
}

// The red jewel lamp: lit while the unit is powered and switched to LEVEL-LOC
// (the MASTER CONTROL switch carries the battery feed, as on the drawing)
- (void) drawLamp
{
    const bool lit = isOn (shown[kPower]) && ! isOn (shown[kBypass]);
    const NSRect r = kLampRect;
    NSBezierPath* bezel = [NSBezierPath bezierPathWithOvalInRect: NSInsetRect (r, -4, -4)];
    NSGradient* bzg = [[[NSGradient alloc] initWithStartingColor: rgb (246, 247, 249) endingColor: rgb (120, 123, 128)] autorelease];
    [bzg drawInBezierPath: bezel angle: -60.0];
    NSBezierPath* p = [NSBezierPath bezierPathWithOvalInRect: r];
    if (lit)
    {
        [NSGraphicsContext saveGraphicsState];
        NSShadow* sh = [[[NSShadow alloc] init] autorelease];
        [sh setShadowOffset: NSMakeSize (0.0, 0.0)];
        [sh setShadowBlurRadius: 12.0];
        [sh setShadowColor: rgba (255, 50, 30, 1.0)];
        [sh set];
        [rgb (240, 40, 24) set];
        [p fill];
        [NSGraphicsContext restoreGraphicsState];
    }
    NSGradient* g = lit
        ? [[[NSGradient alloc] initWithStartingColor: rgb (255, 190, 170) endingColor: rgb (226, 30, 20)] autorelease]
        : [[[NSGradient alloc] initWithStartingColor: rgb (150, 50, 46) endingColor: rgb (70, 16, 14)] autorelease];
    [g drawInBezierPath: p relativeCenterPosition: NSMakePoint (-0.3, -0.35)];
    // jewel facets
    [rgba (255, 255, 255, lit ? 0.35 : 0.15) set];
    strokeLine (NSMidX (r), NSMinY (r) + 3, NSMidX (r), NSMaxY (r) - 3, 0.6);
    strokeLine (NSMinX (r) + 3, NSMidY (r), NSMaxX (r) - 3, NSMidY (r), 0.6);
}

- (void) drawReadout
{
    const NSRect box = kReadoutRect;
    NSBezierPath* p = [NSBezierPath bezierPathWithRoundedRect: box xRadius: 4 yRadius: 4];
    NSGradient* glow = [[[NSGradient alloc] initWithStartingColor: rgb (206, 255, 120)
                                                      endingColor: rgb (150, 232, 70)] autorelease];
    [glow drawInBezierPath: p relativeCenterPosition: NSMakePoint (0.0, 0.0)];
    [rgb (60, 62, 65) set];
    [p setLineWidth: 1.0];
    [p stroke];

    const CGFloat maxW = NSWidth (kReadoutRect) - 14.0;
    if (status[0])
    {
        drawText (status, boldFont (fitFontSize (status, 14.0, maxW)), [NSColor blackColor], NSMidX (box), NSMidY (box));
    }
    else if (readoutParam >= 0 && host)
    {
        char disp[16] = { 0 };
        host->getParamDisplay (readoutParam, disp);
        const char* name = 0;
        for (int i = 0; i < kNumCtls; ++i)
            if (kCtls[i].param == readoutParam) { name = kCtls[i].label; break; }
        const char* unit = "";
        char text[96];
        switch (readoutParam)
        {
            case kInImp:  name = "INPUT IMPEDANCE"; break;
            case kOutImp: name = "OUTPUT IMPEDANCE"; break;
            case kOutput: unit = " DB"; break;
            default: break;
        }
        if (readoutParam == kDistanceSel)
            std::snprintf (text, sizeof (text), "DISTANCE   %s", kLegend[stepIndex (shown[kDistanceSel], kDistCount)]);
        else if (readoutParam == kBypass)
            std::snprintf (text, sizeof (text), "%s", isOn (shown[kBypass]) ? "BYPASS" : "LEVEL-LOC");
        else
            std::snprintf (text, sizeof (text), "%s   %s%s", name ? name : "", disp, unit);
        for (char* q = text; *q; ++q) if (*q >= 'a' && *q <= 'z') *q = (char) (*q - 'a' + 'A');
        drawText (text, boldFont (fitFontSize (text, 14.0, maxW)), [NSColor blackColor], NSMidX (box), NSMidY (box));
    }
    else
    {
        drawText ("TB LEVEL-LOC", boldFont (14.0), [NSColor blackColor], NSMidX (box), NSMidY (box));
    }
}

- (void) drawPresets
{
    NSColor* ink = [NSColor blackColor];
    drawText ("PRESETS", boldFont (9.5), ink, (NSMinX (kSaveRect) + NSMaxX (slotRect (kNumPresetSlots - 1))) * 0.5, NSMinY (kSaveRect) - 13.0);

    NSBezierPath* sp = [NSBezierPath bezierPathWithRoundedRect: kSaveRect xRadius: 3 yRadius: 3];
    if (saveMode)
    {
        [rgb (200, 30, 30) set];
        [sp fill];
    }
    else
    {
        NSGradient* g = [[[NSGradient alloc] initWithStartingColor: rgb (232, 234, 236) endingColor: rgb (160, 163, 167)] autorelease];
        [g drawInBezierPath: sp angle: -90.0];
    }
    [rgb (40, 41, 43) set];
    [sp setLineWidth: 1.0];
    [sp stroke];
    drawText ("SAVE", boldFont (11.0), saveMode ? [NSColor whiteColor] : ink, NSMidX (kSaveRect), NSMidY (kSaveRect));

    for (int k = 0; k < kNumPresetSlots; ++k)
    {
        const NSRect r = slotRect (k);
        NSBezierPath* bp = [NSBezierPath bezierPathWithRoundedRect: r xRadius: 3 yRadius: 3];
        NSColor* fill = (k == activePreset) ? rgb (255, 150, 40) : (presetUsed[k] ? rgb (46, 47, 50) : rgb (214, 216, 219));
        NSColor* text = (k == activePreset) ? ink : (presetUsed[k] ? [NSColor whiteColor] : rgb (120, 122, 126));
        [fill set];
        [bp fill];
        [rgb (40, 41, 43) set];
        [bp setLineWidth: 1.0];
        [bp stroke];
        char num[4];
        std::snprintf (num, sizeof (num), "%d", k + 1);
        drawText (num, boldFont (12.0), text, NSMidX (r), NSMidY (r));
    }
}

- (void) drawRect: (NSRect) dirty
{
    (void) dirty;
    NSColor* ink = [NSColor blackColor];
    [self drawBackground];
    [self drawLamp];

    for (int i = 0; i < kNumCtls; ++i)
    {
        const Ctl& c = kCtls[i];
        switch (c.type)
        {
            case kCtlKnob:
                [self drawScaleForCtl: c];
                [self drawKnobAt: NSMakePoint (c.cx, c.cy) radius: c.r value: shown[c.param]];
                break;
            case kCtlSmallKnob:
                [self drawKnobAt: NSMakePoint (c.cx, c.cy) radius: c.r value: shown[c.param]];
                drawText (c.label, boldFont (9.5), ink, c.cx, c.cy - c.r - 13.0);
                drawText (c.posA, plainFont (8.5), ink, c.cx - c.r - 15.0, c.cy + c.r - 2.0);
                drawText (c.posB, plainFont (8.5), ink, c.cx + c.r + 15.0, c.cy + c.r - 2.0);
                break;
            case kCtlRocker: [self drawRocker: c]; break;
            case kCtlMaster: [self drawMaster: c]; break;
            case kCtlSlide3: [self drawSlide3: c]; break;
            case kCtlToggle: [self drawToggle: c]; break;
            default: break;
        }
    }
    [self drawPresets];
    [self drawReadout];
}

//------------------------------------------------------------------------------
// Mouse

- (int) ctlAtPoint: (NSPoint) p
{
    for (int i = 0; i < kNumCtls; ++i)
    {
        const Ctl& c = kCtls[i];
        switch (c.type)
        {
            case kCtlRocker:
                if (std::fabs (p.x - c.cx) < 18 && std::fabs (p.y - c.cy) < 22) return i;
                break;
            case kCtlMaster:
                if (std::fabs (p.x - c.cx) < 20 && std::fabs (p.y - c.cy) < 32) return i;
                break;
            case kCtlToggle:
                if (std::fabs (p.x - c.cx) < 16 && std::fabs (p.y - c.cy) < 26) return i;
                break;
            case kCtlSlide3:
                // the slide itself, or a legend under it
                if (std::fabs (p.x - c.cx) < kSlideW * 0.5 + 8 && std::fabs (p.y - c.cy) < kSlideH * 0.5 + 6) return i;
                if (p.y > kLegendY - 12 && p.y < kLegendY + 14 && p.x > kLegendX[0] - 34 && p.x < kLegendX[2] + 38) return i;
                break;
            default:
            {
                const CGFloat dx = p.x - c.cx, dy = p.y - c.cy;
                if (dx * dx + dy * dy < (c.r + 8) * (c.r + 8)) return i;
                break;
            }
        }
    }
    return -1;
}

- (void) setParam: (int) param value: (float) v
{
    if (! host) return;
    if (v < 0.0f) v = 0.0f;
    if (v > 1.0f) v = 1.0f;
    host->guiSetParam (param, v);
    shown[param] = host->getParam (param);
    readoutParam = param;
    [self setNeedsDisplay: YES];
}

//------------------------------------------------------------------------------
// Preset names: after a save, or a click on the readout while a preset is in
// use, the readout becomes a text box. Return keeps the name, Esc leaves the
// old one, a click elsewhere keeps what was typed. The text shrinks to fit.

- (void) showPreset: (int) slot verb: (const char*) verb
{
    char name[kMaxPresetName + 8] = { 0 };
    if (host) host->presetName (slot, name, (int) sizeof (name));
    if (name[0]) std::snprintf (status, sizeof (status), "%d   %s", slot + 1, name);
    else         std::snprintf (status, sizeof (status), "PRESET %d %s", slot + 1, verb);
    [self setNeedsDisplay: YES];
}

- (void) dropRetired
{
    if (! retiredField) return;
    [retiredField setDelegate: nil];
    [retiredField setTarget: nil];
    [retiredField removeFromSuperview];
    [retiredField release];
    retiredField = nil;
    if (! nameField && [self window]) [[self window] makeFirstResponder: self];
    [self setNeedsDisplay: YES];
}

// Size the name box's font so everything typed (or the hint) fits
- (void) fitNameField
{
    if (! nameField) return;
    const CGFloat maxW = NSWidth ([nameField frame]) - 10.0;
    NSString* s = [nameField stringValue];
    if ([s length] == 0) s = [[nameField cell] placeholderString];
    const char* u = s ? [s UTF8String] : "";
    [nameField setFont: boldFont (fitFontSize (u, 14.0, maxW))];
}

- (void) startNaming: (int) slot
{
    if (! host || slot < 0) return;
    if (nameField) [self finishNaming: YES];
    namingSlot = slot;
    char name[kMaxPresetName + 8] = { 0 };
    host->presetName (slot, name, (int) sizeof (name));

    const CGFloat fh = (CGFloat) (14.0 * 1.35 + 4.0);
    const NSRect r = kReadoutRect;
    nameField = [[NSTextField alloc] initWithFrame: NSMakeRect (NSMinX (r) + 5.0, NSMidY (r) - fh * 0.5,
                                                                 NSWidth (r) - 10.0, fh)];
    [nameField setBezeled: NO];
    [nameField setBordered: NO];
    [nameField setDrawsBackground: YES];
    [nameField setBackgroundColor: rgb (190, 248, 100)];
    [nameField setTextColor: [NSColor blackColor]];
    [nameField setAlignment: NSCenterTextAlignment];
    [nameField setFocusRingType: NSFocusRingTypeNone];
    [nameField setStringValue: [NSString stringWithUTF8String: name]];
    char hint[64];
    std::snprintf (hint, sizeof (hint), "NAME PRESET %d, THEN RETURN", slot + 1);
    [[nameField cell] setPlaceholderString: [NSString stringWithUTF8String: hint]];
    [[nameField cell] setScrollable: YES];
    [nameField setTarget: self];
    [nameField setAction: @selector (nameEntered:)];
    [nameField setDelegate: self];
    [self fitNameField];
    [self addSubview: nameField];
    status[0] = 0;
    readoutParam = -1;
    [[self window] makeFirstResponder: nameField];
    [self setNeedsDisplay: YES];
}

- (void) finishNaming: (BOOL) keep
{
    const int slot = namingSlot;
    if (slot < 0) return;
    namingSlot = -1;                       // only once (Return, then end of editing)
    if (keep && host && nameField)
    {
        const char* utf8 = [[nameField stringValue] UTF8String];
        host->renamePreset (slot, utf8 ? utf8 : "");
    }
    [self showPreset: slot verb: "SAVED"];
    // the field may be in the middle of sending its action: take it away afterwards
    [self dropRetired];
    retiredField = nameField;
    nameField = nil;
    [retiredField setDelegate: nil];
    [retiredField setTarget: nil];
    [self performSelector: @selector (dropRetired) withObject: nil afterDelay: 0.0];
}

- (void) nameEntered: (id) sender
{
    (void) sender;
    [self finishNaming: YES];
}

- (void) controlTextDidChange: (NSNotification*) n
{
    (void) n;
    [self fitNameField];
}

- (void) controlTextDidEndEditing: (NSNotification*) n
{
    (void) n;
    [self finishNaming: YES];
}

- (BOOL) control: (NSControl*) c textView: (NSTextView*) tv doCommandBySelector: (SEL) sel
{
    (void) c; (void) tv;
    if (sel == @selector (cancelOperation:)) { [self finishNaming: NO]; return YES; }
    return NO;
}

// SAVE button and preset slots. Returns YES if the click was handled here.
- (BOOL) presetClick: (NSPoint) p
{
    if (NSPointInRect (p, kSaveRect))
    {
        saveMode = ! saveMode;
        std::snprintf (status, sizeof (status), "%s", saveMode ? "SAVE: CLICK A SLOT 1-8" : "");
        [self setNeedsDisplay: YES];
        return YES;
    }
    for (int k = 0; k < kNumPresetSlots; ++k)
    {
        if (! NSPointInRect (p, slotRect (k))) continue;
        if (saveMode)
        {
            const bool ok = host->savePreset (k);
            saveMode = false;
            host->refreshPresets();
            for (int j = 0; j < kNumPresetSlots; ++j) presetUsed[j] = host->presetExists (j);
            if (ok)
            {
                activePreset = k;
                std::snprintf (status, sizeof (status), "PRESET %d SAVED", k + 1);
                [self setNeedsDisplay: YES];
                [self startNaming: k];
                return YES;
            }
            std::snprintf (status, sizeof (status), "COULD NOT SAVE PRESET %d", k + 1);
        }
        else
        {
            host->refreshPresets();
            for (int j = 0; j < kNumPresetSlots; ++j) presetUsed[j] = host->presetExists (j);
            if (presetUsed[k] && host->loadPreset (k))
            {
                for (int j = 0; j < kNumParams; ++j) shown[j] = host->getParam (j);
                activePreset = k;
                [self showPreset: k verb: "LOADED"];
            }
            else
                std::snprintf (status, sizeof (status), "PRESET %d IS EMPTY", k + 1);
        }
        [self setNeedsDisplay: YES];
        return YES;
    }
    return NO;
}

- (void) mouseDown: (NSEvent*) e
{
    const NSPoint p = [self convertPoint: [e locationInWindow] fromView: nil];
    if (! host) return;
    if (nameField) [self finishNaming: YES];
    if (NSPointInRect (p, kReadoutRect) && activePreset >= 0)
    {
        [self startNaming: activePreset];
        return;
    }
    if ([self presetClick: p]) return;
    const int i = [self ctlAtPoint: p];
    if (i < 0) return;
    const Ctl& c = kCtls[i];
    readoutParam = c.param;
    status[0] = 0;
    if (c.param != kBypass) activePreset = -1;     // settings are being changed away from the preset

    switch (c.type)
    {
        case kCtlRocker:
        case kCtlMaster:
        {
            // Press the top half for the top position, the bottom half for the bottom one
            const bool top = p.y < c.cy;
            const float v = c.type == kCtlMaster ? (top ? 0.0f : 1.0f) : (top ? 1.0f : 0.0f);
            host->guiBeginEdit (c.param);
            [self setParam: c.param value: v];
            host->guiEndEdit (c.param);
            return;
        }
        case kCtlToggle:
            host->guiBeginEdit (c.param);
            [self setParam: c.param value: isOn (host->getParam (c.param)) ? 0.0f : 1.0f];
            host->guiEndEdit (c.param);
            return;
        case kCtlSlide3:
        {
            int pos;
            if (p.y > kLegendY - 12)
            {
                pos = 0;
                for (int k = 1; k < 3; ++k)
                    if (std::fabs (p.x - kLegendX[k]) < std::fabs (p.x - kLegendX[pos])) pos = k;
            }
            else
            {
                const CGFloat f = (p.x - c.cx) / kSlidePitch;
                pos = f < -0.5 ? 0 : (f > 0.5 ? 2 : 1);
            }
            host->guiBeginEdit (c.param);
            [self setParam: c.param value: stepValue (pos, kDistCount)];
            host->guiEndEdit (c.param);
            return;
        }
        default:
            break;
    }

    host->guiBeginEdit (c.param);
    if ([e clickCount] == 2)
        [self setParam: c.param value: kDefaults[c.param]];   // double-click: back to default
    dragCtl = i;
    dragStartY = p.y;
    shown[c.param] = host->getParam (c.param);     // start from where the plugin is now (automation)
    dragStartValue = shown[c.param];
    [self setNeedsDisplay: YES];
}

- (void) mouseDragged: (NSEvent*) e
{
    if (dragCtl < 0 || ! host) return;
    const Ctl& c = kCtls[dragCtl];
    const NSPoint p = [self convertPoint: [e locationInWindow] fromView: nil];
    const bool fine = ([e modifierFlags] & NSShiftKeyMask) != 0;
    const CGFloat perPixel = fine ? 1.0 / 1000.0 : 1.0 / 200.0;
    const CGFloat v = dragStartValue + (dragStartY - p.y) * perPixel;
    [self setParam: c.param value: (float) v];
}

- (void) mouseUp: (NSEvent*) e
{
    (void) e;
    if (dragCtl >= 0 && host) host->guiEndEdit (kCtls[dragCtl].param);
    dragCtl = -1;
}

- (void) scrollWheel: (NSEvent*) e
{
    const NSPoint p = [self convertPoint: [e locationInWindow] fromView: nil];
    const int i = [self ctlAtPoint: p];
    if (i < 0 || ! host) return;
    const Ctl& c = kCtls[i];
    if (c.type != kCtlKnob && c.type != kCtlSmallKnob) return;
    const CGFloat d = [e deltaY];
    if (d == 0.0) return;
    status[0] = 0;
    activePreset = -1;
    host->guiBeginEdit (c.param);
    [self setParam: c.param value: (float) (host->getParam (c.param) + d * 0.01)];
    host->guiEndEdit (c.param);
}

@end

//==============================================================================
namespace tbll
{

// Both calls use their own autorelease pool, so nothing of this plugin's is
// left waiting in the host's pool when the editor closes or the plugin unloads.
void* editorOpen (void* parentView, EditorHost* host)
{
    NSView* parent = (NSView*) parentView;
    if (! parent || ! host) return 0;
    NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init];
    TBLevelLoc2026PanelView* v = [[TBLevelLoc2026PanelView alloc]
                                  initWithFrame: NSMakeRect (0, 0, kEditorWidth, kEditorHeight) host: host];
    if (v) [parent addSubview: v];
    [pool release];
    return (void*) v;    // retained until editorClose
}

void editorClose (void* handle)
{
    TBLevelLoc2026PanelView* v = (TBLevelLoc2026PanelView*) handle;
    if (! v) return;
    NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init];
    [v shutdown];
    [v removeFromSuperview];
    [v release];
    [pool release];
}

} // namespace tbll
