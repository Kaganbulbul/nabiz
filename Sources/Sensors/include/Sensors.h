#ifndef NABIZ_SENSORS_H
#define NABIZ_SENSORS_H

#include <stdint.h>

/// Opens the AppleSMC connection. Returns 0 on success.
int nabiz_smc_open(void);
/// Reads a float SMC key (e.g. "PSTR", "Tp01"). Returns NaN when missing.
double nabiz_smc_read(const char *key);

/// One HID temperature reading.
typedef struct {
    char name[64];
    double celsius;
} nabiz_hid_temp;

/// Fills `out` with up to `max` HID temperature sensors. Returns count.
int nabiz_hid_temps(nabiz_hid_temp *out, int max);

#endif
