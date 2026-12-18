// levelloc_test.cpp
// DSP tests for TB Level-Loc: levelling, INPUT LEVEL, DISTANCE SELECTOR, program-dependent
// release, smoothness, distortion over the whole dial, the impedance switches,
// stability over settings, levels, frequencies and sample rates, automation, CPU, and
// demo renders (WAV) of a synthetic drum loop.
//
//   levelloc_test [render folder]

#include "../Source/DSP/LevelLoc.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <vector>
#include <algorithm>

using namespace tbll;

static int failures = 0;
static void check (bool ok, const char* what)
{
    std::printf ("  %s  %s\n", ok ? "ok  " : "FAIL", what);
    if (! ok) ++failures;
}

static const double kTwoPi = 6.283185307179586;

static double peakDb (const std::vector<float>& x, size_t a, size_t b)
{
    double p = 0.0;
    for (size_t i = a; i < b; ++i) if (std::fabs (x[i]) > p) p = std::fabs (x[i]);
    return p > 1e-12 ? 20.0 * std::log10 (p) : -240.0;
}

static double harmonic (const std::vector<float>& x, size_t a, size_t b, double f, double fs)
{
    double re = 0.0, im = 0.0;
    for (size_t i = a; i < b; ++i) { re += x[i] * std::cos (kTwoPi * f * i / fs); im += x[i] * std::sin (kTwoPi * f * i / fs); }
    return std::sqrt (re * re + im * im) / (double) (b - a);
}

static bool finite (const std::vector<float>& x, double limit)
{
    for (size_t i = 0; i < x.size(); ++i) if (! (x[i] == x[i]) || std::fabs (x[i]) > limit) return false;
    return true;
}

struct Settings
{
    double input, out;
    int dist;
    bool inHi, outHi;
    Settings() : input (0.5), out (0.5), dist (kDist12), inHi (false), outHi (false) {}
};

static void apply (LevelLoc& u, const Settings& s, double fs)
{
    u.setInputLevel (s.input); u.setDistance (s.dist); u.setInputImpedance (s.inHi); u.setOutputImpedance (s.outHi);
    u.setOutput (s.out);
    u.prepare (fs);
}

static std::vector<float> runSine (const Settings& s, double fs, double dbfs, double hz, double secs, LevelLoc* keep = 0)
{
    LevelLoc local;
    LevelLoc& u = keep ? *keep : local;
    apply (u, s, fs);
    const size_t n = (size_t) (secs * fs);
    std::vector<float> x (n), y (n), y2 (n);
    const double a = std::pow (10.0, dbfs / 20.0);
    for (size_t i = 0; i < n; ++i) x[i] = (float) (a * std::sin (kTwoPi * hz * i / fs));
    u.process (&x[0], &x[0], &y[0], &y2[0], (int) n, false);
    return y;
}

// ---- WAV writer (16-bit stereo)
static void put32 (FILE* f, unsigned v) { unsigned char b[4] = { (unsigned char) v, (unsigned char) (v >> 8), (unsigned char) (v >> 16), (unsigned char) (v >> 24) }; std::fwrite (b, 1, 4, f); }
static void put16 (FILE* f, unsigned v) { unsigned char b[2] = { (unsigned char) v, (unsigned char) (v >> 8) }; std::fwrite (b, 1, 2, f); }
static void writeWav (const char* path, const std::vector<float>& l, const std::vector<float>& r, int fs)
{
    FILE* f = std::fopen (path, "wb");
    if (! f) return;
    const unsigned n = (unsigned) l.size();
    std::fwrite ("RIFF", 1, 4, f); put32 (f, 36 + n * 4); std::fwrite ("WAVEfmt ", 1, 8, f);
    put32 (f, 16); put16 (f, 1); put16 (f, 2); put32 (f, (unsigned) fs); put32 (f, (unsigned) fs * 4); put16 (f, 4); put16 (f, 16);
    std::fwrite ("data", 1, 4, f); put32 (f, n * 4);
    for (unsigned i = 0; i < n; ++i)
    {
        float s[2] = { l[i], r[i] };
        for (int c = 0; c < 2; ++c)
        {
            float v = s[c] > 1.0f ? 1.0f : (s[c] < -1.0f ? -1.0f : s[c]);
            put16 (f, (unsigned) (short) (v * 32767.0f) & 0xffff);
        }
    }
    std::fclose (f);
}

// A synthetic drum loop (kick, snare, hats, a room tail), 120 bpm, stereo
static void drumLoop (std::vector<float>& l, std::vector<float>& r, int fs, double secs)
{
    const size_t n = (size_t) (secs * fs);
    l.assign (n, 0.0f); r.assign (n, 0.0f);
    unsigned seed = 12345;
    const double beat = 0.5 * fs;
    for (size_t i = 0; i < n; ++i)
    {
        const double t8 = std::fmod ((double) i, beat * 0.5) / fs;    // eighth notes
        const int step = (int) (i / (beat * 0.5));
        const double tb = std::fmod ((double) i, beat * 2.0) / fs;    // bar of two beats
        double k = 0.0, sn = 0.0, hh = 0.0;
        // kick on 1 and the "and" of 2
        if (tb < 0.4) k = 0.9 * std::exp (-tb * 9.0) * std::sin (kTwoPi * (48.0 + 90.0 * std::exp (-tb * 30.0)) * tb);
        const double tk2 = tb - 0.75; if (tk2 >= 0.0 && tk2 < 0.4) k += 0.7 * std::exp (-tk2 * 9.0) * std::sin (kTwoPi * (48.0 + 90.0 * std::exp (-tk2 * 30.0)) * tk2);
        seed = seed * 1664525u + 1013904223u;
        const double noise = ((seed >> 9) & 0xffff) / 32768.0 - 1.0;
        const double ts = tb - 0.5;
        if (ts >= 0.0 && ts < 0.5) sn = std::exp (-ts * 14.0) * (0.45 * noise + 0.3 * std::sin (kTwoPi * 190.0 * ts));
        hh = (step % 2 ? 0.08 : 0.14) * std::exp (-t8 * 60.0) * noise;
        const double m = 0.5 * (k + sn);
        l[i] = (float) (m + hh * 0.8);
        r[i] = (float) (m + hh * 1.0);
    }
}

int main (int argc, char** argv)
{
    const char* renderDir = argc > 1 ? argv[1] : 0;
    const double fs = 48000.0;

    std::printf ("Levelling (12\", INPUT LEVEL 8)\n");
    {
        Settings s; s.input = 0.8;
        const std::vector<float> a = runSine (s, fs, -24.0, 200.0, 2.0);
        const std::vector<float> b = runSine (s, fs, 0.0, 200.0, 2.0);
        const double da = peakDb (a, 72000, 96000), db = peakDb (b, 72000, 96000);
        std::printf ("  -24 dBFS in -> %.1f dBFS out; 0 dBFS in -> %.1f dBFS out\n", da, db);
        check (db - da < 4.0 && db - da > 0.0, "24 dB more input gives less than 4 dB more output");
        Settings q; q.input = 0.5;
        LevelLoc u;
        runSine (q, fs, -40.0, 200.0, 1.0, &u);
        check (u.grDb() < 0.3, "no gain reduction on quiet signals");
    }

    std::printf ("\nINPUT LEVEL sets how hard it limits\n");
    {
        double last = -1.0; bool mono = true;
        for (int k = 1; k <= 10; ++k)
        {
            Settings s; s.input = k / 10.0;
            LevelLoc u;
            runSine (s, fs, -12.0, 200.0, 1.5, &u);
            const double gr = u.grDb();
            std::printf ("  %2d: GR %.1f dB\n", k, gr);
            if (gr < last - 0.05) mono = false;
            last = gr;
        }
        check (mono, "gain reduction rises with INPUT LEVEL");
        check (last > 20.0, "INPUT LEVEL 10 crushes (> 20 dB on a -12 dBFS tone)");
        Settings s; s.input = 0.0;
        const std::vector<float> y = runSine (s, fs, 0.0, 200.0, 0.5);
        check (peakDb (y, 12000, 24000) < -100.0, "INPUT LEVEL 0 is off");
    }

    std::printf ("\nDISTANCE SELECTOR\n");
    {
        double lv[3];
        for (int d = 0; d < 3; ++d)
        {
            Settings s; s.input = 0.7; s.dist = d;
            const std::vector<float> y = runSine (s, fs, -12.0, 200.0, 2.0);
            lv[d] = peakDb (y, 72000, 96000);
        }
        std::printf ("  held level: 6\" %.1f, 12\" %.1f, 18\" %.1f dBFS\n", lv[0], lv[1], lv[2]);
        check (lv[0] > lv[1] && lv[1] > lv[2], "a closer mic setting holds a higher level");
        check (lv[0] - lv[2] > 5.0 && lv[0] - lv[2] < 12.0, "6\" to 18\" spans about the inverse-square 9.5 dB");
    }

    std::printf ("\nRelease (program dependent)\n");
    double relNormal = 0, relOver = 0;
    for (int h = 0; h < 2; ++h)
    {
        Settings s; s.input = h ? 1.0 : 0.5;
        LevelLoc u; apply (u, s, fs);
        const double hold = h ? 10.0 : 0.3, amp = h ? 1.0 : 0.5;
        const size_t n = (size_t) ((hold + 30.0) * fs), hn = (size_t) (hold * fs);
        std::vector<float> x (n), y (n), y2 (n);
        for (size_t i = 0; i < n; ++i) x[i] = (float) ((i < hn ? amp : 0.0005) * std::sin (kTwoPi * 200.0 * i / fs));
        double t = -1.0;
        for (size_t i = 0; i + 480 <= n; i += 480)
        {
            u.process (&x[i], &x[i], &y[i], &y2[i], 480, false);
            if (i >= hn && t < 0.0 && u.grDb() < 3.0) t = (double) (i - hn) / fs;
        }
        std::printf ("  %s: back within 3 dB in %.2f s\n", h ? "after 10 s of gross overdrive (INPUT 10, 0 dBFS)" : "after a short burst (INPUT 5)", t);
        if (h) relOver = t; else relNormal = t;
    }
    check (relNormal > 0.15 && relNormal < 0.8, "crushing releases fast enough to pump (under 0.8 s)");
    check (relOver > 2.0, "gross overdrive holds the gain down for seconds");

    std::printf ("\nAttack\n");
    {
        Settings s;
        LevelLoc u; apply (u, s, fs);
        const size_t n = (size_t) fs;
        std::vector<float> x (n), y (n), y2 (n);
        for (size_t i = 0; i < n; ++i) x[i] = (float) ((i > 24000 ? 0.5 : 0.0) * std::sin (kTwoPi * 200.0 * i / fs));
        u.process (&x[0], &x[0], &y[0], &y2[0], (int) n, false);
        const double first = peakDb (y, 24000, 24000 + 480), later = peakDb (y, 40000, 48000);
        std::printf ("  first 10 ms %.1f dBFS, settled %.1f dBFS\n", first, later);
        check (first > later, "transients get through before the detector catches them");
        check (peakDb (y, 24000 + 2400, 24000 + 4800) - later < 3.0, "caught within 50 ms");
    }

    std::printf ("\nDistortion over the whole dial (1 kHz and 60 Hz, -24 to 0 dBFS)\n");
    {
        double worst = 0.0; int wd = 0; double wi = 0, wl = 0, wf = 0;
        for (int d = 0; d < 3; ++d)
            for (int k = 1; k <= 10; ++k)
                for (int lv = -24; lv <= 0; lv += 12)
                    for (int fi = 0; fi < 2; ++fi)
                    {
                        const double f = fi ? 60.0 : 1000.0;
                        Settings s; s.input = k / 10.0; s.dist = d;
                        const std::vector<float> y = runSine (s, fs, lv, f, 1.5);
                        const size_t a0 = 48000, b0 = 72000;
                        const double h1 = harmonic (y, a0, b0, f, fs);
                        double hs = 0.0;
                        for (int m = 2; m <= 7; ++m) { const double h = harmonic (y, a0, b0, f * m, fs); hs += h * h; }
                        const double thd = std::sqrt (hs) / h1;
                        if (thd > worst) { worst = thd; wd = d; wi = k; wl = lv; wf = f; }
                    }
        std::printf ("  worst THD %.1f%% (distance %d, input %.0f, %.0f dBFS, %.0f Hz)\n", 100.0 * worst, wd, wi, wl, wf);
        check (worst < 0.12, "never breaks up into hard clipping (THD under 12% everywhere)");
    }

    std::printf ("\nCrushing a drum loop (hits vs the quiet between them, 10 ms windows)\n");
    {
        std::vector<float> x, y;
        drumLoop (x, y, (int) fs, 6.0);
        std::vector<double> spread (11, 0.0);
        double worstPeak = -999.0;
        for (int k = 0; k <= 10; ++k)
        {
            std::vector<float> o (x.size()), o2 (x.size());
            if (k == 0) o = x;
            else
            {
                Settings s; s.input = k / 10.0;
                LevelLoc u; apply (u, s, fs);
                for (size_t pos = 0; pos + 48 <= x.size(); pos += 48)
                    u.process (&x[pos], &y[pos], &o[pos], &o2[pos], 48, true);
                worstPeak = std::max (worstPeak, peakDb (o, x.size() / 3, x.size()));
            }
            std::vector<double> w;
            for (size_t i = x.size() / 2; i + 480 <= x.size(); i += 480)
            {
                double r = 0.0;
                for (size_t j = i; j < i + 480; ++j) r += o[j] * o[j];
                w.push_back (10.0 * std::log10 (r / 480.0 + 1e-20));
            }
            std::sort (w.begin(), w.end());
            spread[k] = w[w.size() * 9 / 10] - w[w.size() / 5];
            std::printf ("  %s %2d: %.1f dB\n", k ? "INPUT" : "dry  ", k, spread[k]);
        }
        bool gradual = true;
        for (int k = 2; k <= 7; ++k) if (spread[k] > spread[k - 1] + 0.3) gradual = false;
        check (gradual && spread[1] > spread[0] - 3.0 && spread[4] < spread[0] - 8.0, "the crushing builds steadily from 1 to 7");
        check (spread[0] - spread[7] > 13.0, "INPUT 7 crushes heavily (hits and room over 13 dB closer than dry)");
        std::printf ("  loudest drum peak %.1f dBFS\n", worstPeak);
        check (worstPeak < 0.0, "drum hits stay under 0 dBFS");
    }

    std::printf ("\nImpedance switches\n");
    {
        Settings s; s.input = 0.15;
        const double lo = peakDb (runSine (s, fs, -40.0, 500.0, 1.0), 24000, 48000);
        Settings h = s; h.inHi = true;
        const double hi = peakDb (runSine (h, fs, -40.0, 500.0, 1.0), 24000, 48000);
        Settings o = s; o.outHi = true;
        const double ohi = peakDb (runSine (o, fs, -40.0, 500.0, 1.0), 24000, 48000);
        std::printf ("  below threshold: LO/LO %.1f, IN HI %.1f, OUT HI %.1f dBFS\n", lo, hi, ohi);
        check (lo - hi > 9.0, "INPUT HI: less step-up (about 12 dB less drive)");
        check (ohi - lo > 4.0, "OUTPUT HI: a hotter output winding");
    }

    std::printf ("\nStability\n");
    {
        unsigned seed = 7;
        int bad = 0, runs = 0;
        const double rates[6] = { 1200.0, 8000.0, 44100.0, 48000.0, 192000.0, 384000.0 };
        for (int r = 0; r < 6; ++r)
            for (int k = 0; k < 10; ++k)
            {
                Settings s;
                seed = seed * 1664525u + 1013904223u; s.input = (seed >> 8 & 1023) / 1023.0;
                seed = seed * 1664525u + 1013904223u; s.out = (seed >> 8 & 1023) / 1023.0;
                seed = seed * 1664525u + 1013904223u; s.dist = (int) (seed >> 8) % 3;
                s.inHi = (k & 1) != 0; s.outHi = (k & 2) != 0;
                if (k == 8) { s.input = 1.0; s.out = 1.0; s.dist = 0; }
                if (k == 9) { s.input = 1.0; s.out = 1.0; s.dist = 2; }
                const double lvl = (k % 3 == 0) ? 4.0 : ((k % 3 == 1) ? 0.01 : 1.0);
                const double hz = 41.0 + (15000.0 - 41.0) * (k / 9.0);
                LevelLoc u; apply (u, s, rates[r]);
                const size_t n = (size_t) (rates[r] * 0.5) + 64;
                std::vector<float> x (n), y (n), y2 (n);
                for (size_t i = 0; i < n; ++i)
                {
                    seed = seed * 1664525u + 1013904223u;
                    const double nz = (k == 5) ? 3.0 * (((seed >> 9) & 0xffff) / 32768.0 - 1.0) : 0.0;
                    x[i] = (float) (lvl * std::sin (kTwoPi * std::min (hz, 0.45 * rates[r]) * i / rates[r]) + nz);
                    y2[i] = (float) (0.5 * x[i]);
                }
                std::vector<float> ol (n), orr (n);
                u.process (&x[0], &y2[0], &ol[0], &orr[0], (int) n, true);
                ++runs;
                if (! finite (ol, 10.0) || ! finite (orr, 10.0)) ++bad;
            }
        char what[96]; std::snprintf (what, sizeof (what), "%d runs over settings, levels, frequencies and 1.2-384 kHz: no NaNs, bounded", runs);
        check (bad == 0, what);
    }

    std::printf ("\nAutomation while playing\n");
    {
        LevelLoc u; Settings s; apply (u, s, fs);
        const size_t n = (size_t) (fs * 2);
        std::vector<float> x (n), y (n), y2 (n), o (n), o2 (n);
        drumLoop (x, y, (int) fs, 2.0);
        double maxStep = 0.0;
        for (size_t pos = 0; pos < n; pos += 64)
        {
            const double t = (double) pos / n;
            u.setInputLevel (0.5 + 0.5 * std::sin (kTwoPi * 1 * t));
            u.setDistance ((int) (t * 7) % 3);
            u.setOutput (0.5 + 0.5 * std::sin (kTwoPi * 5 * t));
            u.setInputImpedance (((int) (t * 9)) & 1);
            u.setOutputImpedance (((int) (t * 11)) & 1);
            u.process (&x[pos], &y[pos], &o[pos], &o2[pos], 64, (pos / 6400) & 1);
        }
        for (size_t i = 1; i < n; ++i) maxStep = std::max (maxStep, std::fabs ((double) o[i] - o[i - 1]));
        check (finite (o, 10.0) && finite (o2, 10.0), "every control moved while a drum loop plays, mono / stereo switching");
        std::printf ("  largest sample-to-sample step %.3f\n", maxStep);
    }

    std::printf ("\nCPU\n");
    {
        LevelLoc u; Settings s; apply (u, s, 44100.0);
        std::vector<float> x, y;
        drumLoop (x, y, 44100, 10.0);
        std::vector<float> o (x.size()), o2 (x.size());
        std::clock_t t0 = std::clock();
        for (size_t pos = 0; pos < x.size(); pos += 512)
            u.process (&x[pos], &y[pos], &o[pos], &o2[pos], (int) std::min ((size_t) 512, x.size() - pos), true);
        const double secs = (double) (std::clock() - t0) / CLOCKS_PER_SEC;
        std::printf ("  stereo at 44.1 kHz: %.1f%% of one core\n", 100.0 * secs / 10.0);
        check (secs / 10.0 < 0.25, "well under a quarter of a core");
    }

    if (renderDir)
    {
        std::printf ("\nDemo renders in %s\n", renderDir);
        std::vector<float> x, y;
        drumLoop (x, y, 44100, 8.0);
        char path[512];
        std::snprintf (path, sizeof (path), "%s/00_dry_drums.wav", renderDir);
        writeWav (path, x, y, 44100);
        struct { const char* name; Settings s; } demos[6];
        demos[0].name = "01_default";
        demos[1].name = "02_input7"; demos[1].s.input = 0.7;
        demos[2].name = "03_input10"; demos[2].s.input = 1.0;
        demos[3].name = "04_input8_18in"; demos[3].s.input = 0.8; demos[3].s.dist = kDist18;
        demos[4].name = "05_input8_6in"; demos[4].s.input = 0.8; demos[4].s.dist = kDist6;
        demos[5].name = "06_input8_output6"; demos[5].s.input = 0.8; demos[5].s.out = 0.75;
        for (int d = 0; d < 6; ++d)
        {
            LevelLoc u; apply (u, demos[d].s, 44100.0);
            std::vector<float> o (x.size()), o2 (x.size());
            for (size_t pos = 0; pos < x.size(); pos += 512)
                u.process (&x[pos], &y[pos], &o[pos], &o2[pos], (int) std::min ((size_t) 512, x.size() - pos), true);
            std::snprintf (path, sizeof (path), "%s/%s.wav", renderDir, demos[d].name);
            writeWav (path, o, o2, 44100);
            std::printf ("  %s: peak %.1f dBFS\n", demos[d].name, peakDb (o, 0, o.size()));
        }
    }

    std::printf ("\n%s (%d failure%s)\n", failures ? "FAILED" : "ALL DSP CHECKS PASSED", failures, failures == 1 ? "" : "s");
    return failures ? 1 : 0;
}
