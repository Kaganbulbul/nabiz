#ifndef NABIZ_SENSORS_H
#define NABIZ_SENSORS_H

#include <stdint.h>

/// Opens the AppleSMC connection. Returns 0 on success.
int nabiz_smc_open(void);
/// Reads a float SMC key (e.g. "PSTR", "Tp01"). Returns NaN when missing.
double nabiz_smc_read(const char *key);

/// Lists SMC keys starting with `prefix` (e.g. "T") that read as a value. `out` gets 5-byte strings. Returns count.
int nabiz_smc_keys(const char *prefix, char (*out)[5], int max);

/// 64-bit byte counters summed over physical interfaces (en*). Returns 0 on success.
int nabiz_net_bytes(uint64_t *in, uint64_t *out);

/// One HID temperature reading.
typedef struct {
    char name[64];
    double celsius;
} nabiz_hid_temp;

/// Fills `out` with up to `max` HID temperature sensors. Returns count.
int nabiz_hid_temps(nabiz_hid_temp *out, int max);

#endif
