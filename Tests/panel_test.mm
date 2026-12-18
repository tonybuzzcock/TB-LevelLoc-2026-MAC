// panel_test.mm  (macOS only)
// Loads the built CLAP, opens its panel through the CLAP GUI extension in an
// offscreen window, renders screenshots, drives the controls with synthetic
// mouse events, checks that edits reach the host as gesture/value events,
// tests presets, and closes everything again.
//
//   panel_test <path to the .clap binary> <output dir for PNGs>

#import <Cocoa/Cocoa.h>

#include <clap/clap.h>

#include "Params.h"
#include "Editor.h"

#include <dlfcn.h>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <algorithm>

static int failures = 0;
static void check (bool ok, const char* what)
{
    std::printf ("  %s  %s\n", ok ? "ok  " : "FAIL", what);
    if (! ok) ++failures;
}

static int flushRequests = 0;
static void hpRescan (const clap_host_t*, clap_param_rescan_flags) {}
static void hpClear (const clap_host_t*, clap_id, clap_param_clear_flags) {}
static void hpRequestFlush (const clap_host_t*) { ++flushRequests; }
static const clap_host_params_t hostParams = { hpRescan, hpClear, hpRequestFlush };
static const void* hGetExt (const clap_host_t*, const char* id) { return ! std::strcmp (id, CLAP_EXT_PARAMS) ? &hostParams : nullptr; }
static void hNoop (const clap_host_t*) {}
static const clap_host_t host = { CLAP_VERSION_INIT, nullptr, "panel_test", "TB", "", "1.0", hGetExt, hNoop, hNoop, hNoop };

struct OutEvents
{
    int values = 0, begins = 0, ends = 0;
    clap_output_events_t list;
    OutEvents() { list.ctx = this; list.try_push = &sPush; }
    static bool sPush (const clap_output_events_t* l, const clap_event_header_t* h)
    {
        OutEvents* o = (OutEvents*) l->ctx;
        if (h->type == CLAP_EVENT_PARAM_VALUE) ++o->values;
        if (h->type == CLAP_EVENT_PARAM_GESTURE_BEGIN) ++o->begins;
        if (h->type == CLAP_EVENT_PARAM_GESTURE_END) ++o->ends;
        return true;
    }
};
static uint32_t noEvents (const clap_input_events_t*) { return 0; }
static const clap_event_header_t* noGet (const clap_input_events_t*, uint32_t) { return nullptr; }

static NSData* renderPNG (NSView* v, const std::string& path)
{
    const NSRect b = [v bounds];
    NSBitmapImageRep* rep = [v bitmapImageRepForCachingDisplayInRect: b];
    [v cacheDisplayInRect: b toBitmapImageRep: rep];
    NSData* png = [rep representationUsingType: NSBitmapImageFileTypePNG properties: [NSDictionary dictionary]];
    [png writeToFile: [NSString stringWithUTF8String: path.c_str()] atomically: YES];
    std::printf ("  wrote %s (%lu bytes)\n", path.c_str(), (unsigned long) [png length]);
    return png;
}

static void mouse (NSWindow* w, NSView* v, NSEventType type, NSPoint panelPt, int clicks = 1, NSEventModifierFlags mods = 0)
{
    const NSPoint wp = [v convertPoint: panelPt toView: nil];
    NSEvent* e = [NSEvent mouseEventWithType: type location: wp modifierFlags: mods timestamp: 0
                                windowNumber: [w windowNumber] context: nil eventNumber: 0
                                  clickCount: clicks pressure: 1.0f];
    if (type == NSEventTypeLeftMouseDown) [v mouseDown: e];
    else if (type == NSEventTypeLeftMouseDragged) [v mouseDragged: e];
    else [v mouseUp: e];
}
static void click (NSWindow* w, NSView* v, NSPoint pt, int clicks = 1, NSEventModifierFlags mods = 0)
{
    mouse (w, v, NSEventTypeLeftMouseDown, pt, clicks, mods);
    mouse (w, v, NSEventTypeLeftMouseUp, pt, clicks, mods);
}
static void pump (double secs) { [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: secs]]; }

static double val (const clap_plugin_t* p, const clap_plugin_params_t* pp, int id)
{
    double v = -1; pp->get_value (p, (clap_id) id, &v); return v;
}

// One processing block, so queued panel edits reach the "host".
static void processBlock (const clap_plugin_t* p, OutEvents& out)
{
    std::vector<float> l (256, 0.0f), r (256, 0.0f), ol (256), orr (256);
    float* ins[2] = { &l[0], &r[0] };
    float* outs[2] = { &ol[0], &orr[0] };
    clap_audio_buffer_t ib; std::memset (&ib, 0, sizeof (ib)); ib.data32 = ins; ib.channel_count = 2;
    clap_audio_buffer_t ob; std::memset (&ob, 0, sizeof (ob)); ob.data32 = outs; ob.channel_count = 2;
    clap_input_events_t in = { nullptr, noEvents, noGet };
    clap_process_t pr; std::memset (&pr, 0, sizeof (pr));
    pr.steady_time = -1; pr.frames_count = 256;
    pr.audio_inputs = &ib; pr.audio_inputs_count = 1; pr.audio_outputs = &ob; pr.audio_outputs_count = 1;
    pr.in_events = &in; pr.out_events = &out.list;
    p->process (p, &pr);
}

// Play a sine through the plugin (so the VU meter follows a real signal)
static void playSine (const clap_plugin_t* p, double amp, int blocks)
{
    static double phase = 0.0;
    std::vector<float> l (256), r (256), ol (256), orr (256);
    for (int b = 0; b < blocks; ++b)
    {
        for (int i = 0; i < 256; ++i) { l[i] = r[i] = (float) (amp * std::sin (phase)); phase += 2.0 * 3.14159265358979 * 1000.0 / 44100.0; }
        float* ins[2] = { &l[0], &r[0] };
        float* outs[2] = { &ol[0], &orr[0] };
        clap_audio_buffer_t ib; std::memset (&ib, 0, sizeof (ib)); ib.data32 = ins; ib.channel_count = 2;
        clap_audio_buffer_t ob; std::memset (&ob, 0, sizeof (ob)); ob.data32 = outs; ob.channel_count = 2;
        clap_input_events_t in = { nullptr, noEvents, noGet };
        OutEvents out;
        clap_process_t pr; std::memset (&pr, 0, sizeof (pr));
        pr.steady_time = -1; pr.frames_count = 256;
        pr.audio_inputs = &ib; pr.audio_inputs_count = 1; pr.audio_outputs = &ob; pr.audio_outputs_count = 1;
        pr.in_events = &in; pr.out_events = &out.list;
        p->process (p, &pr);
    }
}

static void setParam (const clap_plugin_t* p, const clap_plugin_params_t* pp, int id, double v)
{
    clap_event_param_value_t ev; std::memset (&ev, 0, sizeof (ev));
    ev.header.size = sizeof (ev); ev.header.space_id = CLAP_CORE_EVENT_SPACE_ID; ev.header.type = CLAP_EVENT_PARAM_VALUE;
    ev.param_id = (clap_id) id; ev.value = v; ev.note_id = -1; ev.port_index = -1; ev.channel = -1; ev.key = -1;
    struct L { static uint32_t size (const clap_input_events_t*) { return 1; }
               static const clap_event_header_t* get (const clap_input_events_t* l, uint32_t) { return (const clap_event_header_t*) l->ctx; } };
    clap_input_events_t in = { &ev, L::size, L::get };
    OutEvents o; pp->flush (p, &in, &o.list);
}

int main (int argc, char** argv)
{
    if (argc < 3) { std::printf ("usage: %s <clap binary> <png dir>\n", argv[0]); return 2; }
    setvbuf (stdout, 0, _IONBF, 0);
    NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init];
    [NSApplication sharedApplication];
    const std::string dir = argv[2];

    const std::string presetFile = dir + "/test_presets/Presets.txt";
    setenv ("TBLL_PRESET_FILE", presetFile.c_str(), 1);
    std::remove (presetFile.c_str());

    void* lib = dlopen (argv[1], RTLD_NOW | RTLD_LOCAL);
    if (! lib) { std::printf ("dlopen failed: %s\n", dlerror()); return 1; }
    const clap_plugin_entry_t* entry = (const clap_plugin_entry_t*) dlsym (lib, "clap_entry");
    entry->init (argv[1]);
    const clap_plugin_factory_t* f = (const clap_plugin_factory_t*) entry->get_factory (CLAP_PLUGIN_FACTORY_ID);
    const clap_plugin_t* p = f->create_plugin (f, &host, f->get_plugin_descriptor (f, 0)->id);
    p->init (p);
    p->activate (p, 44100.0, 1, 4096);
    p->start_processing (p);
    const clap_plugin_params_t* pp = (const clap_plugin_params_t*) p->get_extension (p, CLAP_EXT_PARAMS);

    std::printf ("Panel\n");
    const clap_plugin_gui_t* gui = (const clap_plugin_gui_t*) p->get_extension (p, CLAP_EXT_GUI);
    check (gui && gui->is_api_supported (p, CLAP_WINDOW_API_COCOA, false), "supports an embedded Cocoa panel");
    uint32_t w = 0, h = 0;
    check (gui->create (p, CLAP_WINDOW_API_COCOA, false) && gui->get_size (p, &w, &h) && w == (uint32_t) tbll::kEditorWidth && h == (uint32_t) tbll::kEditorHeight, "panel size as declared (1200 x 384)");

    NSWindow* win = [[NSWindow alloc] initWithContentRect: NSMakeRect (0, 0, w, h) styleMask: NSWindowStyleMaskBorderless
                                                  backing: NSBackingStoreBuffered defer: NO];
    NSView* parent = [win contentView];
    clap_window_t cw; cw.api = CLAP_WINDOW_API_COCOA; cw.cocoa = parent;
    check (gui->set_parent (p, &cw) && gui->show (p), "panel attaches to the host's view");
    check ([[parent subviews] count] == 1, "panel view added");
    NSView* panel = [[parent subviews] count] ? [[parent subviews] objectAtIndex: 0] : nil;
    if (! panel) return 1;
    NSData* pngDefault = renderPNG (panel, dir + "/panel_default.png");
    check ([pngDefault length] > 10000, "panel renders");

    std::printf ("\nControls\n");
    using namespace tbll;
    OutEvents out;
    setParam (p, pp, kInputLevel, 0.5);
    pump (0.1);
    const double g0 = val (p, pp, kInputLevel);
    flushRequests = 0;
    mouse (win, panel, NSEventTypeLeftMouseDown,    NSMakePoint (192, 124));
    mouse (win, panel, NSEventTypeLeftMouseDragged, NSMakePoint (192, 149));
    mouse (win, panel, NSEventTypeLeftMouseDragged, NSMakePoint (192, 174));
    mouse (win, panel, NSEventTypeLeftMouseUp,      NSMakePoint (192, 174));
    const double g1 = val (p, pp, kInputLevel);
    std::printf ("  Input Level %.2f -> %.2f\n", g0, g1);
    check (std::fabs (g1 - (g0 - 0.25)) < 0.02, "dragging a knob down turns it down");
    check (flushRequests > 0, "the host is asked to collect the edit");
    processBlock (p, out);
    check (out.begins == 1 && out.ends == 1 && out.values >= 1, "edit reaches the host as begin / value / end");

    click (win, panel, NSMakePoint (192, 124), 2);
    check (std::fabs (val (p, pp, kInputLevel) - kDefaults[kInputLevel]) < 1e-6, "double-click resets a knob");
    {
        const int knobs[2] = { kInputLevel, kOutput };
        const CGFloat kx[2] = { 192, 240 };
        const CGFloat ky[2] = { 124, 328 };
        bool all = true;
        for (int k = 0; k < 2; ++k)
        {
            for (int j = 0; j < 2; ++j) setParam (p, pp, knobs[j], 0.5);
            mouse (win, panel, NSEventTypeLeftMouseDown,    NSMakePoint (kx[k], ky[k]));
            mouse (win, panel, NSEventTypeLeftMouseDragged, NSMakePoint (kx[k], ky[k] - 20));
            mouse (win, panel, NSEventTypeLeftMouseUp,      NSMakePoint (kx[k], ky[k] - 20));
            bool others = true;
            for (int j = 0; j < 2; ++j) if (j != k && val (p, pp, knobs[j]) != 0.5) others = false;
            if (! (val (p, pp, knobs[k]) > 0.55) || ! others) { all = false; std::printf ("  knob %d did not turn alone\n", knobs[k]); }
        }
        for (int j = 0; j < 2; ++j) setParam (p, pp, knobs[j], kDefaults[knobs[j]]);
        check (all, "INPUT LEVEL and OUTPUT each turn on their own");
    }

    // DISTANCE SELECTOR: each slide position, then each legend
    {
        const CGFloat sx[3] = { 590, 612, 634 }, lx[3] = { 552, 612, 676 };
        bool ok = true;
        for (int k = 2; k >= 0; --k)
        {
            click (win, panel, NSMakePoint (sx[k], 184));
            if (val (p, pp, kDistanceSel) != (double) k) ok = false;
        }
        check (ok, "DISTANCE slide moves to the clicked position");
        ok = true;
        for (int k = 0; k < 3; ++k)
        {
            click (win, panel, NSMakePoint (lx[k], 218));
            if (val (p, pp, kDistanceSel) != (double) k) ok = false;
        }
        check (ok, "clicking a legend (6\" / 12\" / 18\") selects it");
        pump (0.1);
        renderPNG (panel, dir + "/panel_distance_18.png");
        setParam (p, pp, kDistanceSel, 1.0);
    }

    // Impedance rockers: top half HI, bottom half LO
    {
        const int ps[2] = { kInImp, kOutImp };
        const CGFloat xs[2] = { 60, 132 };
        bool ok = true;
        for (int k = 0; k < 2; ++k)
        {
            click (win, panel, NSMakePoint (xs[k], 322));
            if (val (p, pp, ps[k]) != 1.0) ok = false;
            click (win, panel, NSMakePoint (xs[k], 342));
            if (val (p, pp, ps[k]) != 0.0) ok = false;
        }
        check (ok, "INPUT / OUTPUT IMPEDANCE rockers switch both ways");
    }

    // POWER toggle and lamp
    click (win, panel, NSMakePoint (912, 170));
    check (val (p, pp, kPower) == 0.0, "POWER toggle switches off");
    pump (0.1);
    renderPNG (panel, dir + "/panel_power_off.png");
    click (win, panel, NSMakePoint (912, 170));
    check (val (p, pp, kPower) == 1.0, "and on again");

    // MASTER CONTROL = BYPASS (this plugin only)
    click (win, panel, NSMakePoint (1050, 146));
    check (val (p, pp, kBypass) == 1.0, "MASTER CONTROL down: BYPASS");
    pump (0.1);
    renderPNG (panel, dir + "/panel_bypassed.png");
    click (win, panel, NSMakePoint (1050, 112));
    check (val (p, pp, kBypass) == 0.0, "MASTER CONTROL up: LEVEL-LOC");

    mouse (win, panel, NSEventTypeLeftMouseDown,    NSMakePoint (240, 328));
    mouse (win, panel, NSEventTypeLeftMouseDragged, NSMakePoint (240, 298));
    mouse (win, panel, NSEventTypeLeftMouseUp,      NSMakePoint (240, 298));
    renderPNG (panel, dir + "/panel_readout.png");
    setParam (p, pp, kOutput, kDefaults[kOutput]);

    std::printf ("\nPresets\n");
    #define SLOT(k) NSMakePoint (728.0 + (k) * 27.0 + 12.0, 332.0)
    setParam (p, pp, kInputLevel, 0.3);
    setParam (p, pp, kDistanceSel, 2.0);
    pump (0.1);
    click (win, panel, NSMakePoint (693, 332));   // SAVE
    click (win, panel, SLOT (2));                  // slot 3
    FILE* pf = std::fopen (presetFile.c_str(), "r");
    check (pf != nullptr, "SAVE then a slot writes the preset file");
    if (pf) std::fclose (pf);

    // Saving opens a name box over the readout
    NSTextField* field = nil;
    for (NSView* sv in [panel subviews]) if ([sv isKindOfClass: [NSTextField class]]) field = (NSTextField*) sv;
    check (field != nil, "saving opens a box to name the preset");
    renderPNG (panel, dir + "/panel_naming.png");
    if (field)
    {
        [field setStringValue: @"Drum room smash, 18 in"];
        [field sendAction: [field action] to: [field target]];       // Return
        pump (0.2);
    }
    auto fileHasName = [&] () {
        bool named = false;
        FILE* nf = std::fopen (presetFile.c_str(), "r");
        if (nf)
        {
            char ln[256];
            while (std::fgets (ln, sizeof (ln), nf)) if (std::strstr (ln, "name 3: Drum room smash, 18 in")) named = true;
            std::fclose (nf);
        }
        return named;
    };
    check (fileHasName(), "Return saves the name with the preset");
    bool gone = false;
    for (int tries = 0; tries < 40 && ! gone; ++tries)     // removed on a later run-loop pass; a busy runner can be slow
    {
        gone = true;
        for (NSView* sv in [panel subviews]) if ([sv isKindOfClass: [NSTextField class]]) gone = false;
        if (! gone) pump (0.05);
    }
    check (gone, "and the name box goes away");
    renderPNG (panel, dir + "/panel_preset_saved.png");

    setParam (p, pp, kInputLevel, 0.9);
    setParam (p, pp, kDistanceSel, 0.0);
    setParam (p, pp, kBypass, 1.0);
    OutEvents rec;
    click (win, panel, SLOT (2));
    processBlock (p, rec);
    check (std::fabs (val (p, pp, kInputLevel) - 0.3) < 1e-5 && val (p, pp, kDistanceSel) == 2.0,
           "clicking the slot recalls the saved settings");
    check (rec.values >= kNumParams - 1, "recall tells the host about every parameter");
    check (val (p, pp, kBypass) == 1.0, "recalling a preset leaves BYPASS alone");
    setParam (p, pp, kBypass, 0.0);
    renderPNG (panel, dir + "/panel_preset_loaded.png");

    // Clicking the readout renames the preset in use; Esc keeps the old name
    click (win, panel, NSMakePoint (1069, 332));
    field = nil;
    for (NSView* sv in [panel subviews]) if ([sv isKindOfClass: [NSTextField class]]) field = (NSTextField*) sv;
    check (field != nil && [[field stringValue] isEqualToString: @"Drum room smash, 18 in"], "clicking the readout opens the name to edit");
    if (field)
    {
        [field setStringValue: @"Something else"];
        [(id) panel control: field textView: nil doCommandBySelector: @selector (cancelOperation:)];   // Esc
        pump (0.2);
    }
    check (fileHasName(), "Esc keeps the old name");

    const double before = val (p, pp, kInputLevel);
    click (win, panel, SLOT (5));
    check (val (p, pp, kInputLevel) == before, "an empty slot changes nothing");
    setParam (p, pp, kDistanceSel, 1.0);
    setParam (p, pp, kInputLevel, kDefaults[kInputLevel]);

    std::printf ("\nHost changes show on the panel\n");
    NSData* pngBefore = renderPNG (panel, dir + "/panel_before_host.png");
    setParam (p, pp, kOutput, 1.0);
    setParam (p, pp, kDistanceSel, 0.0);
    pump (0.3);
    NSData* pngAfter = renderPNG (panel, dir + "/panel_changed.png");
    check (! [pngAfter isEqualToData: pngBefore], "panel redraws after host changes");
    for (int i = 0; i < kNumParams; ++i)
    {
        clap_param_info_t inf; pp->get_info (p, (uint32_t) i, &inf);
        setParam (p, pp, i, inf.default_value);
    }

    std::printf ("\nClose\n");
    gui->hide (p);
    gui->destroy (p);
    check ([[parent subviews] count] == 0, "destroying the GUI removes the panel");
    check (gui->create (p, CLAP_WINDOW_API_COCOA, false) && gui->set_parent (p, &cw) && [[parent subviews] count] == 1, "reopens");
    {
        NSView* v2 = [[parent subviews] objectAtIndex: 0];
        setParam (p, pp, kInputLevel, 0.65);
        setParam (p, pp, kOutput, 0.62);
        playSine (p, 0.3, 172);
        pump (0.6);
        playSine (p, 0.3, 16);
        click (win, v2, NSMakePoint (192, 124));         // readout shows INPUT LEVEL
        renderPNG (v2, dir + "/panel_showcase.png");
    }
    gui->destroy (p);
    p->stop_processing (p);
    p->deactivate (p);
    p->destroy (p);
    entry->deinit();
    [win release];
    [pool release];
    dlclose (lib);

    std::printf ("\n%s (%d failure%s)\n", failures ? "FAILED" : "ALL PANEL CHECKS PASSED", failures, failures == 1 ? "" : "s");
    return failures ? 1 : 0;
}
