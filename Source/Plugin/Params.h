// Params.h
// Parameter table shared by the VST wrapper, the editor and the preset store.
//
// Front-panel controls first, in the Level-Loc's left-to-right order (INPUT LEVEL,
// DISTANCE SELECTOR, the power toggle with its lamp), then the plugin strip (the
// rear INPUT / OUTPUT IMPEDANCE switches and an OUTPUT trim), then BYPASS: the unit's
// MASTER CONTROL LEVEL-LOC / BYPASS switch, which bypasses this plugin only (never
// the host's bypass) and which presets leave alone.

#ifndef TBLL_PARAMS_H
#define TBLL_PARAMS_H

namespace tbll
{

enum Param
{
    kInputLevel = 0, kDistanceSel, kPower,
    kInImp, kOutImp, kOutput,
    kBypass,
    kNumParams
};

enum Kind { kDial, kDistKind, kOnOff, kImpKind, kOutKind, kBypassSw };

const char* const kParamNames[kNumParams] = {
    "Input", "Distance", "Power",
    "In Imp", "Out Imp", "Output",
    "Bypass"
};

const int kParamKind[kNumParams] = {
    kDial, kDistKind, kOnOff,
    kImpKind, kImpKind, kOutKind,
    kBypassSw
};

const float kDefaults[kNumParams] = {
    0.5f,           // INPUT LEVEL 5
    0.5f,           // DISTANCE 12"
    1.0f,           // POWER on
    0.0f,           // INPUT IMPEDANCE LO
    0.0f,           // OUTPUT IMPEDANCE LO
    0.5f,           // OUTPUT 0 dB
    0.0f            // BYPASS off (LEVEL-LOC)
};

const int kDistCount = 3;

inline int stepIndex (float v, int count)
{
    const int r = (int) (v * (float) (count - 1) + 0.5f);
    return r < 0 ? 0 : (r > count - 1 ? count - 1 : r);
}
inline float stepValue (int i, int count) { return (float) i / (float) (count - 1); }

inline bool isOn (float v) { return v >= 0.5f; }

} // namespace tbll

#endif
