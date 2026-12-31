#pragma once

/// A sensor of the chip that controls the Mac, by its four-letter name. NAN when it does not exist.
double sensor_value(const char *name);

/// Real speed of the fast cores, in GHz. NAN when the measure only ran on the efficient cores.
double fast_core_speed(int slow_cores);

/// Heat level according to macOS: 0 normal, 1 moderate, 2 heavy, 3 and 4 critical. -1 when it cannot be read.
int heat_level(void);
