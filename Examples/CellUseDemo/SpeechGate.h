#pragma once
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

// Reply audio, 48 kHz mono. One producer (the main actor) and one consumer (the
// playback callback). Indexes only grow, so flushing never races with a read.
enum { SpeechCapacity = 1 << 21 };
typedef struct {
    int16_t *samples;
    _Atomic(uint64_t) written, read, flushed;
} SpeechRing;

static inline uint64_t speechStart(SpeechRing *r) {
    uint64_t read = atomic_load(&r->read), flushed = atomic_load(&r->flushed);
    return read > flushed ? read : flushed;
}
static inline uint64_t speechPending(SpeechRing *r) {
    uint64_t start = speechStart(r), end = atomic_load(&r->written);
    return end > start ? end - start : 0;
}
static inline void speechFlush(SpeechRing *r) { atomic_store(&r->flushed,atomic_load(&r->written)); }
static inline size_t speechWrite(SpeechRing *r, const int16_t *in, size_t count) {
    uint64_t end = atomic_load(&r->written);
    // Bounded by the consumer's own index: a flushed slot may still be in use.
    size_t space = SpeechCapacity - (size_t)(end - atomic_load(&r->read));
    if (count > space) count = space;
    for (size_t i = 0; i < count; i++) r->samples[(end+i) & (SpeechCapacity-1)] = in[i];
    atomic_store(&r->written,end+count);
    return count;
}
// Adds reply audio to what is already in the buffer. Returns samples mixed.
static inline size_t speechMix(SpeechRing *r, int16_t *out, size_t count, bool drop) {
    uint64_t start = speechStart(r), end = atomic_load(&r->written);
    size_t n = end > start ? (size_t)(end - start) : 0;
    if (n > count) n = count;
    if (!drop) for (size_t i = 0; i < n; i++) {
        int32_t v = out[i] + r->samples[(start+i) & (SpeechCapacity-1)];
        out[i] = (int16_t)(v > 32767 ? 32767 : v < -32768 ? -32768 : v);
    }
    atomic_store(&r->read,start+n);
    return drop ? 0 : n;
}

// Microphone gate. While a reply plays the service hears silence. When the user
// talks over it, playback is cut and the last 400 ms are replayed so that the
// first word is not lost. Live audio resumes at the next short pause.
enum { GateWindow = 960, GateDelay = 19200, GateTail = 16800 };
typedef enum { GateLive, GateHeld, GateDelayed } GateMode;
typedef struct {
    int16_t history[GateDelay];
    uint32_t position, count, tail, quiet, windows;
    uint64_t energy;
    uint32_t votes;
    float floor;
    GateMode mode;
} SpeechGate;

static inline bool gateProcess(SpeechGate *g, int16_t *pcm, size_t count, bool speaking, bool interruptible) {
    bool cut = false;
    for (size_t i = 0; i < count; i++) {
        int32_t in = pcm[i];
        int16_t old = g->history[g->position];
        g->history[g->position] = (int16_t)in;
        g->position = (g->position + 1) % GateDelay;
        if (speaking && !cut) {
            if (g->mode != GateHeld) { g->mode = GateHeld; g->votes = 0; g->windows = 0; g->floor = 120; }
            g->tail = GateTail;
        } else if (g->mode == GateHeld) {
            if (g->tail) g->tail--; else g->mode = GateLive;
        }
        g->energy += (uint64_t)((int64_t)in*in);
        if (++g->count == GateWindow) {
            float power = (float)g->energy / GateWindow;
            g->count = 0; g->energy = 0;
            if (g->mode == GateHeld) {
                // Residual echo sets the floor. Speech must clear it by 10 dB
                // and an absolute level, in 9 of 12 consecutive 20 ms windows.
                float limit = g->floor*g->floor*10;
                if (limit < 600.f*600.f) limit = 600.f*600.f;
                bool loud = power > limit;
                g->votes = ((g->votes << 1) | loud) & 0xfff;
                if (!loud) { float target = power; g->floor += 0.1f*((target > g->floor*g->floor ? 1.15f*g->floor+1 : 0.9f*g->floor) - g->floor); }
                g->windows++;
                if (interruptible && g->windows > 15 && __builtin_popcount(g->votes) >= 9) {
                    cut = true; g->mode = GateDelayed; g->quiet = 0; g->tail = 0;
                }
            } else if (g->mode == GateDelayed) {
                g->quiet = power < 300.f*300.f ? g->quiet + 1 : 0;
                if (g->quiet >= GateDelay/GateWindow) g->mode = GateLive;
            }
        }
        pcm[i] = g->mode == GateLive ? (int16_t)in : g->mode == GateDelayed ? old : 0;
    }
    return cut;
}
