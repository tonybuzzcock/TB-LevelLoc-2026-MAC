// clap_host_test.cpp
// A minimal CLAP host: loads the built plugin binary, then checks the
// descriptor, parameters, text conversion, processing, automation events,
// state save/restore, latency and tail.
//
//   clap_host_test <path to the .clap binary>
// On macOS pass the binary inside the bundle:
//   "TB Level-Loc.clap/Contents/MacOS/TB Level-Loc"

#include <clap/clap.h>

#include "Params.h"
#include "LevelLoc.h"

#include <dlfcn.h>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <algorithm>
#include <string>
#include <vector>

static int failures = 0;
static void check (bool ok, const char* what)
{
    std::printf ("  %s  %s\n", ok ? "ok  " : "FAIL", what);
    if (! ok) ++failures;
}

// ---- Host ----
static int flushRequests = 0, rescans = 0;
static void hpRescan (const clap_host_t*, clap_param_rescan_flags) { ++rescans; }
static void hpClear (const clap_host_t*, clap_id, clap_param_clear_flags) {}
static void hpRequestFlush (const clap_host_t*) { ++flushRequests; }
static const clap_host_params_t hostParams = { hpRescan, hpClear, hpRequestFlush };

static const void* hGetExt (const clap_host_t*, const char* id)
{
    return ! std::strcmp (id, CLAP_EXT_PARAMS) ? &hostParams : nullptr;
}
static void hNoop (const clap_host_t*) {}
static const clap_host_t host = { CLAP_VERSION_INIT, nullptr, "clap_host_test", "TB", "", "1.0",
                                  hGetExt, hNoop, hNoop, hNoop };

// ---- Event lists ----
struct InEvents
{
    std::vector<clap_event_param_value_t> ev;
    clap_input_events_t list;
    InEvents() { list.ctx = this; list.size = &sSize; list.get = &sGet; }
    static uint32_t sSize (const clap_input_events_t* l) { return (uint32_t) ((InEvents*) l->ctx)->ev.size(); }
    static const clap_event_header_t* sGet (const clap_input_events_t* l, uint32_t i) { return &((InEvents*) l->ctx)->ev[i].header; }
    void add (clap_id id, double v)
    {
        clap_event_param_value_t e;
        std::memset (&e, 0, sizeof (e));
        e.header.size = sizeof (e); e.header.space_id = CLAP_CORE_EVENT_SPACE_ID; e.header.type = CLAP_EVENT_PARAM_VALUE;
        e.param_id = id; e.note_id = -1; e.port_index = -1; e.channel = -1; e.key = -1; e.value = v;
        ev.push_back (e);
    }
};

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

// ---- Streams ----
struct OStream { std::string data; clap_ostream_t s; OStream() { s.ctx = this; s.write = &w; }
    static int64_t w (const clap_ostream_t* st, const void* b, uint64_t n) { ((OStream*) st->ctx)->data.append ((const char*) b, (size_t) n); return (int64_t) n; } };
struct IStream { std::string data; size_t pos = 0; clap_istream_t s; IStream() { s.ctx = this; s.read = &r; }
    static int64_t r (const clap_istream_t* st, void* b, uint64_t n)
    {
        IStream* is = (IStream*) st->ctx;
        // Hand the data over a few bytes at a time to prove partial reads work
        size_t k = std::min ((size_t) n, std::min ((size_t) 37, is->data.size() - is->pos));
        std::memcpy (b, is->data.data() + is->pos, k); is->pos += k; return (int64_t) k;
    } };

static bool finite (const std::vector<float>& x, float lim)
{
    for (size_t i = 0; i < x.size(); ++i) if (! (x[i] == x[i]) || std::fabs (x[i]) > lim) return false;
    return true;
}

// Run audio through the plugin in blocks.
static void run (const clap_plugin_t* p, std::vector<float>& l, std::vector<float>& r,
                 std::vector<float>& ol, std::vector<float>& orr, uint32_t block,
                 InEvents* in = nullptr, OutEvents* out = nullptr)
{
    InEvents emptyIn; OutEvents sink;
    for (size_t pos = 0; pos < l.size(); pos += block)
    {
        const uint32_t n = (uint32_t) std::min ((size_t) block, l.size() - pos);
        float* ins[2] = { &l[pos], &r[pos] };
        float* outs[2] = { &ol[pos], &orr[pos] };
        clap_audio_buffer_t ib; std::memset (&ib, 0, sizeof (ib)); ib.data32 = ins; ib.channel_count = 2;
        clap_audio_buffer_t ob; std::memset (&ob, 0, sizeof (ob)); ob.data32 = outs; ob.channel_count = 2;
        clap_process_t pr; std::memset (&pr, 0, sizeof (pr));
        pr.steady_time = -1; pr.frames_count = n;
        pr.audio_inputs = &ib; pr.audio_inputs_count = 1;
        pr.audio_outputs = &ob; pr.audio_outputs_count = 1;
        pr.in_events = (in && pos == 0) ? &in->list : &emptyIn.list;
        pr.out_events = out ? &out->list : &sink.list;
        p->process (p, &pr);
    }
}

int main (int argc, char** argv)
{
    if (argc < 2) { std::printf ("usage: %s <plugin binary>\n", argv[0]); return 2; }
    std::printf ("Loading %s\n", argv[1]);
    void* lib = dlopen (argv[1], RTLD_NOW | RTLD_LOCAL);
    if (! lib) { std::printf ("dlopen failed: %s\n", dlerror()); return 1; }
    const clap_plugin_entry_t* entry = (const clap_plugin_entry_t*) dlsym (lib, "clap_entry");
    check (entry != nullptr, "exports clap_entry");
    if (! entry) return 1;
    check (entry->init (argv[1]), "entry init");
    const clap_plugin_factory_t* f = (const clap_plugin_factory_t*) entry->get_factory (CLAP_PLUGIN_FACTORY_ID);
    check (f && f->get_plugin_count (f) == 1, "one plugin in the factory");
    const clap_plugin_descriptor_t* d = f->get_plugin_descriptor (f, 0);
    std::printf ("  %s by %s, id %s, version %s\n", d->name, d->vendor, d->id, d->version);
    check (! std::strcmp (d->name, "TB Level-Loc"), "plugin name");

    const clap_plugin_t* p = f->create_plugin (f, &host, d->id);
    check (p && p->init (p), "create and init");
    if (! p) return 1;

    using namespace tbll;
    std::printf ("\nParameters\n");
    const clap_plugin_params_t* pp = (const clap_plugin_params_t*) p->get_extension (p, CLAP_EXT_PARAMS);
    check (pp && pp->count (p) == kNumParams && kNumParams == 7, "7 parameters");
    const char* order[kNumParams] = { "Input Level", "Distance Selector", "Power", "Input Impedance", "Output Impedance", "Output", "Bypass" };
    bool namesOk = true, defaultsOk = true;
    for (uint32_t i = 0; i < pp->count (p); ++i)
    {
        clap_param_info_t info;
        pp->get_info (p, i, &info);
        double v = -1; pp->get_value (p, info.id, &v);
        char txt[64] = { 0 }; pp->value_to_text (p, info.id, v, txt, sizeof (txt));
        std::printf ("  %-18s %-12s = %-10s (%.2f, %g..%g%s)\n", info.name, info.module, txt, v, info.min_value, info.max_value,
                     (info.flags & CLAP_PARAM_IS_STEPPED) ? ", stepped" : "");
        if (std::strcmp (info.name, order[i]) != 0) namesOk = false;
        if (std::fabs (v - info.default_value) > 1e-6) defaultsOk = false;
    }
    check (namesOk, "parameters in front-panel order");
    check (defaultsOk, "values start at their defaults");
    double tv = 0;
    check (pp->text_to_value (p, kInputLevel, "7", &tv) && std::fabs (tv - 0.7) < 1e-9, "text '7' -> INPUT LEVEL 7");
    check (pp->text_to_value (p, kDistanceSel, "18 in", &tv) && tv == 2.0, "text '18 in' -> DISTANCE 18\"");
    check (pp->text_to_value (p, kDistanceSel, "6", &tv) && tv == 0.0, "text '6' -> DISTANCE 6\"");
    check (pp->text_to_value (p, kPower, "off", &tv) && tv == 0.0, "text 'off' -> POWER off");
    check (pp->text_to_value (p, kInImp, "Hi", &tv) && tv == 1.0, "text 'Hi' -> INPUT IMPEDANCE HI");
    check (pp->text_to_value (p, kOutput, "-6", &tv) && std::fabs (tv - 0.25) < 1e-9, "text '-6' -> OUTPUT -6 dB");
    char txt[32];
    pp->value_to_text (p, kInputLevel, 0.5, txt, sizeof (txt));
    check (! std::strcmp (txt, "5.0"), "INPUT LEVEL reads 5.0");
    pp->value_to_text (p, kDistanceSel, 1.0, txt, sizeof (txt));
    check (! std::strcmp (txt, "12 in"), "DISTANCE 1 reads 12 in");
    pp->value_to_text (p, kOutput, 0.5, txt, sizeof (txt));
    check (! std::strcmp (txt, "+0.0 dB"), "OUTPUT reads +0.0 dB at centre");
    pp->value_to_text (p, kOutImp, 0.0, txt, sizeof (txt));
    check (! std::strcmp (txt, "Lo"), "OUTPUT IMPEDANCE reads Lo");
    {
        clap_param_info_t di; pp->get_info (p, kDistanceSel, &di);
        clap_param_info_t pi2; pp->get_info (p, kPower, &pi2);
        check (di.max_value == 2.0 && (di.flags & CLAP_PARAM_IS_STEPPED) && pi2.max_value == 1.0 && (pi2.flags & CLAP_PARAM_IS_STEPPED),
               "Distance is stepped 0..2, Power 0..1");
    }

    std::printf ("\nAudio\n");
    const clap_plugin_audio_ports_t* ap = (const clap_plugin_audio_ports_t*) p->get_extension (p, CLAP_EXT_AUDIO_PORTS);
    clap_audio_port_info_t pi;
    check (ap && ap->count (p, true) == 1 && ap->count (p, false) == 1 && ap->get (p, 0, false, &pi) && pi.channel_count == 2,
           "one stereo input and output");
    const clap_plugin_latency_t* lat = (const clap_plugin_latency_t*) p->get_extension (p, CLAP_EXT_LATENCY);
    const clap_plugin_tail_t* tail = (const clap_plugin_tail_t*) p->get_extension (p, CLAP_EXT_TAIL);
    check (p->activate (p, 44100.0, 1, 4096), "activate at 44.1 kHz");
    p->start_processing (p);
    const int L = LevelLoc::latencySamples();
    check (lat && lat->get (p) == (uint32_t) L && L > 0, "reports the oversampler's latency");
    check (tail && tail->get (p) > (uint32_t) L, "reports a tail");

    const int sr = 44100;
    std::vector<float> l (sr), r (sr), ol (sr), orr (sr);
    for (int i = 0; i < sr; ++i) l[i] = r[i] = (float) (0.2 * std::sin (2.0 * 3.14159265358979 * 196.0 * i / sr));

    // Reference: the DSP core directly, same settings as the defaults
    {
        LevelLoc* ref = new LevelLoc();
        ref->setInputLevel (kDefaults[kInputLevel]);
        ref->setDistance (stepIndex (kDefaults[kDistanceSel], kDistCount));
        ref->setInputImpedance (isOn (kDefaults[kInImp]));
        ref->setOutputImpedance (isOn (kDefaults[kOutImp]));
        ref->setOutput (kDefaults[kOutput]);
        ref->prepare (sr);
        std::vector<float> refOut (sr), refOutR (sr);
        // the plugin runs 512-sample blocks; a mono source takes the one-path route
        for (int pos = 0; pos < sr; pos += 512)
        {
            const int n = std::min (512, sr - pos);
            ref->process (&l[pos], &r[pos], &refOut[pos], &refOutR[pos], n, false);
        }
        delete ref;

        const std::clock_t t0 = std::clock();
        run (p, l, r, ol, orr, 512);
        const double secs = (double) (std::clock() - t0) / CLOCKS_PER_SEC;
        float pk = 0, lr = 0; double diff = 0;
        for (int i = 0; i < sr; ++i)
        {
            pk = std::max (pk, std::fabs (ol[i]));
            lr = std::max (lr, std::fabs (ol[i] - orr[i]));
            diff = std::max (diff, (double) std::fabs (ol[i] - refOut[i]));
        }
        std::printf ("  peak %.3f, max diff vs DSP core %.2g, CPU %.1f%% of one core\n", pk, diff, 100.0 * secs);
        check (pk > 0.02 && finite (ol, 10.0f), "produces output");
        check (diff < 1e-6, "matches the DSP core sample for sample (same as the 10.8.5 build)");
        check (lr == 0.0f, "a mono source gives identical sides");
    }

    // Latency: a small impulse (below the limiting) comes out L samples later
    {
        InEvents in; in.add (kInputLevel, 0.3);
        std::vector<float> a (8192, 0.0f), b (8192, 0.0f), oa (8192), ob (8192);
        run (p, a, b, oa, ob, 512, &in);
        a[1000] = b[1000] = 0.02f;
        run (p, a, b, oa, ob, 512);
        int at = 0; float best = 0;
        for (int i = 0; i < 8192; ++i) if (std::fabs (oa[i]) > best) { best = std::fabs (oa[i]); at = i; }
        std::printf ("  impulse in at 1000, out at %d (latency %d)\n", at, L);
        check (std::abs (at - 1000 - L) <= 3, "reported latency matches the signal delay");
        InEvents back; back.add (kInputLevel, kDefaults[kInputLevel]);
        run (p, a, b, oa, ob, 512, &back);
    }

    // Linked stereo: a hot left side pulls the quiet right side down too
    {
        std::vector<float> a (sr), b (sr), oa (sr), ob (sr);
        for (int i = 0; i < sr; ++i) b[i] = (float) (0.01 * std::sin (2.0 * 3.14159265358979 * 440.0 * i / sr));
        run (p, b, b, oa, ob, 256);
        float alone = 0; for (int i = sr / 2; i < sr; ++i) alone = std::max (alone, std::fabs (ob[i]));
        for (int i = 0; i < sr; ++i) a[i] = (float) (0.5 * std::sin (2.0 * 3.14159265358979 * 330.0 * i / sr));
        run (p, a, b, oa, ob, 256);
        float linked = 0; for (int i = sr / 2; i < sr; ++i) linked = std::max (linked, std::fabs (ob[i]));
        std::printf ("  quiet right side: alone %.4f, next to a hot left %.4f\n", alone, linked);
        check (linked < 0.5f * alone, "the two sides share one control voltage");
    }

    run (p, l, r, l, r, 64);
    check (finite (l, 10.0f) && finite (r, 10.0f), "in-place buffers");
    for (int i = 0; i < sr; ++i) l[i] = r[i] = (float) (0.2 * std::sin (2.0 * 3.14159265358979 * 196.0 * i / sr));

    std::printf ("\nBypass (MASTER CONTROL, this plugin only) and POWER\n");
    {
        clap_param_info_t bi; pp->get_info (p, kBypass, &bi);
        check ((bi.flags & CLAP_PARAM_IS_STEPPED) && ! (bi.flags & CLAP_PARAM_IS_BYPASS), "Bypass is the plugin's own switch, not the host's bypass");
        char bt[32]; double bv = -1;
        pp->value_to_text (p, kBypass, 1.0, bt, sizeof (bt));
        check (! std::strcmp (bt, "Bypass") && pp->text_to_value (p, kBypass, "In", &bv) && bv == 0.0, "Bypass reads Bypass / In");
        InEvents on; on.add (kOutput, 0.75); on.add (kBypass, 1.0);
        std::vector<float> a (l), b (r), oa (sr), ob (sr);
        run (p, a, b, oa, ob, 512, &on);
        bool exact = true;
        for (int i = sr / 4; i < sr; ++i) if (oa[i] != a[i - L] || ob[i] != b[i - L]) exact = false;
        check (exact, "Bypass passes the input bit for bit, delayed by the latency");
        std::vector<float> ia (l), ib2 (r);
        run (p, ia, ib2, ia, ib2, 37);
        bool exact2 = true;
        for (int i = sr / 4; i < sr; ++i) if (ia[i] != l[i - L] || ib2[i] != r[i - L]) exact2 = false;
        check (exact2, "and in place with odd block sizes");
        InEvents off; off.add (kBypass, 0.0);
        run (p, a, b, oa, ob, 512, &off);
        double d = 0;
        for (int i = sr / 4; i < sr; ++i) d += std::fabs (oa[i] - a[i - L]);
        check (d > 1.0, "effect back in after Bypass");
        InEvents pw; pw.add (kPower, 0.0);
        run (p, a, b, oa, ob, 512, &pw);
        bool exact3 = true;
        for (int i = sr / 4; i < sr; ++i) if (oa[i] != a[i - L] || ob[i] != b[i - L]) exact3 = false;
        check (exact3, "POWER off passes the input bit for bit too");
        InEvents back; back.add (kOutput, kDefaults[kOutput]); back.add (kPower, 1.0);
        run (p, a, b, oa, ob, 512, &back);
    }

    std::printf ("\nControls\n");
    {
        std::vector<float> a (sr), b (sr), oa (sr), ob (sr);
        for (int i = 0; i < sr; ++i) a[i] = b[i] = (float) (0.25 * std::sin (2.0 * 3.14159265358979 * 1000.0 * i / sr));
        double lv[3];
        for (int dd = 0; dd < 3; ++dd)
        {
            InEvents in; in.add (kInputLevel, 0.7); in.add (kDistanceSel, (double) dd);
            run (p, a, b, oa, ob, 512, &in);
            float pk = 0; for (int i = sr / 2; i < sr; ++i) pk = std::max (pk, std::fabs (oa[i]));
            lv[dd] = 20.0 * std::log10 (pk);
        }
        std::printf ("  held level: 6\" %.1f, 12\" %.1f, 18\" %.1f dBFS\n", lv[0], lv[1], lv[2]);
        check (lv[0] > lv[1] && lv[1] > lv[2], "DISTANCE: a closer setting holds a higher level");
        InEvents back; back.add (kInputLevel, kDefaults[kInputLevel]); back.add (kDistanceSel, 1.0);
        run (p, a, b, oa, ob, 512, &back);
    }

    std::printf ("\nAutomation\n");
    {
        InEvents in; in.add (kInputLevel, 0.9); in.add (kDistanceSel, 2.0); in.add (kOutImp, 1.0);
        std::vector<float> a (4096, 0.1f), b (4096, 0.1f), oa (4096), ob (4096);
        run (p, a, b, oa, ob, 512, &in);
        double v;
        pp->get_value (p, kInputLevel, &v);  check (std::fabs (v - 0.9) < 1e-6, "host automation sets INPUT LEVEL");
        pp->get_value (p, kDistanceSel, &v); check (v == 2.0, "host automation sets DISTANCE");
        check (finite (oa, 10.0f), "output stays finite while automated");
        // Every control swept while playing
        std::vector<float> c (sr), cr (sr), oc (sr), ocr (sr);
        for (int i = 0; i < sr; ++i) c[i] = cr[i] = (float) (0.3 * std::sin (2.0 * 3.14159265358979 * 110.0 * i / sr));
        bool ok = true;
        for (size_t pos = 0; pos < c.size(); pos += 64)
        {
            InEvents e;
            const double t = (double) pos / c.size();
            for (int k = 0; k < kNumParams; ++k) { clap_param_info_t inf; pp->get_info (p, (uint32_t) k, &inf); e.add ((clap_id) k, inf.max_value * (0.5 + 0.5 * std::sin (6.2831853 * (k + 1) * t))); }
            std::vector<float> a1 (c.begin() + pos, c.begin() + std::min (c.size(), pos + 64));
            std::vector<float> a2 (a1), o1 (a1.size()), o2 (a1.size());
            run (p, a1, a2, o1, o2, 64, &e);
            if (! finite (o1, 100.0f)) ok = false;
        }
        check (ok, "all parameters automated together");
    }

    std::printf ("\nState\n");
    {
        const clap_plugin_state_t* st = (const clap_plugin_state_t*) p->get_extension (p, CLAP_EXT_STATE);
        InEvents set; set.add (kInputLevel, 0.9); set.add (kOutput, 0.2); set.add (kDistanceSel, 0.0);
        std::vector<float> a0 (512, 0.0f), b0 (512, 0.0f), oa0 (512), ob0 (512);
        run (p, a0, b0, oa0, ob0, 512, &set);
        OStream os;
        check (st && st->save (p, &os.s) && os.data.size() > 20, "saves state");
        InEvents in; in.add (kInputLevel, 0.1); in.add (kDistanceSel, 2.0); in.add (kOutput, 0.8);
        std::vector<float> a (512, 0.0f), b (512, 0.0f), oa (512), ob (512);
        run (p, a, b, oa, ob, 512, &in);
        IStream is; is.data = os.data;
        rescans = 0;
        check (st->load (p, &is.s), "loads state");
        double g, t, su;
        pp->get_value (p, kInputLevel, &g); pp->get_value (p, kDistanceSel, &t); pp->get_value (p, kOutput, &su);
        check (std::fabs (g - 0.9) < 1e-6 && t == 0.0 && std::fabs (su - 0.2) < 1e-6, "state restores every value");
        check (rescans > 0, "host is told to re-read the values");
        IStream junk; junk.data = "not a state";
        check (! st->load (p, &junk.s), "rejects foreign data");
        InEvents on;
        for (int k = 0; k < kNumParams; ++k)
        {
            clap_param_info_t inf; pp->get_info (p, (uint32_t) k, &inf);
            on.add ((clap_id) k, inf.default_value);
        }
        run (p, a, b, oa, ob, 512, &on);
    }

    std::printf ("\nFlush while stopped\n");
    {
        p->stop_processing (p);
        InEvents in; in.add (kOutput, 0.25);
        OutEvents out;
        pp->flush (p, &in.list, &out.list);
        double v; pp->get_value (p, kOutput, &v);
        check (std::fabs (v - 0.25) < 1e-6, "flush applies host changes without audio running");
    }

    std::printf ("\nSample-rate change to 96 kHz\n");
    p->deactivate (p);
    check (p->activate (p, 96000.0, 1, 4096), "re-activate at 96 kHz");
    p->start_processing (p);
    {
        std::vector<float> a (96000), b (96000), oa (96000), ob (96000);
        for (int i = 0; i < 96000; ++i) { a[i] = (float) (0.2 * std::sin (2.0 * 3.14159265358979 * 196.0 * i / 96000)); b[i] = 0.5f * a[i]; }
        run (p, a, b, oa, ob, 1024);
        check (finite (oa, 10.0f) && finite (ob, 10.0f), "runs at 96 kHz");
    }
    // Silence settles to the noise floor
    {
        InEvents in; in.add (kOutput, 0.5);
        std::vector<float> z (96000 * 4, 0.0f), z2 (96000 * 4, 0.0f), oa (96000 * 4), ob (96000 * 4);
        run (p, z, z2, oa, ob, 1024, &in);
        float t = 0; for (size_t i = 96000 * 3; i < oa.size(); ++i) t = std::max (t, std::fabs (oa[i]));
        std::printf ("  residual after 3 s of silence: %.2g\n", t);
        check (t < 1e-6f, "silence settles to silence");
    }

    p->stop_processing (p);
    p->deactivate (p);
    p->destroy (p);
    entry->deinit();
    check (true, "destroy and deinit");
    dlclose (lib);

    std::printf ("\n%s (%d failure%s)\n", failures ? "FAILED" : "ALL CLAP HOST CHECKS PASSED", failures, failures == 1 ? "" : "s");
    return failures ? 1 : 0;
}
