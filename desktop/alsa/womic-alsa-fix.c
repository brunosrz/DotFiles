/*
 * Compatibility shim for the legacy WO Mic Linux client.
 *
 * The client leaves ALSA's `dir` argument uninitialized when setting the
 * sample rate and period size. ALSA only accepts -1, 0, or 1; the garbage
 * value prevents snd_pcm_hw_params() from succeeding. Normalize invalid
 * values while preserving valid directions.
 */
#define _GNU_SOURCE

#include <dlfcn.h>

typedef struct _snd_pcm snd_pcm_t;
typedef struct _snd_pcm_hw_params snd_pcm_hw_params_t;
typedef unsigned long snd_pcm_uframes_t;

typedef int (*set_rate_fn)(snd_pcm_t *, snd_pcm_hw_params_t *, unsigned int,
                           int);
typedef int (*set_period_size_fn)(snd_pcm_t *, snd_pcm_hw_params_t *,
                                  snd_pcm_uframes_t, int);

static int valid_direction(int direction) {
    return direction >= -1 && direction <= 1 ? direction : 0;
}

int snd_pcm_hw_params_set_rate(snd_pcm_t *pcm, snd_pcm_hw_params_t *params,
                               unsigned int rate, int direction) {
    static set_rate_fn real_function;
    if (real_function == 0) {
        real_function = (set_rate_fn)dlsym(RTLD_NEXT,
                                           "snd_pcm_hw_params_set_rate");
        if (real_function == 0) {
            return -1;
        }
    }
    return real_function(pcm, params, rate, valid_direction(direction));
}

int snd_pcm_hw_params_set_period_size(snd_pcm_t *pcm,
                                      snd_pcm_hw_params_t *params,
                                      snd_pcm_uframes_t frames, int direction) {
    static set_period_size_fn real_function;
    if (real_function == 0) {
        real_function = (set_period_size_fn)dlsym(
            RTLD_NEXT, "snd_pcm_hw_params_set_period_size");
        if (real_function == 0) {
            return -1;
        }
    }
    return real_function(pcm, params, frames, valid_direction(direction));
}
