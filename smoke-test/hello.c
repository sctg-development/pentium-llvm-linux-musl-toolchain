/* C smoke test for the i586 (no SSE) toolchain bundle.
 *
 * It exercises what the analyser's C drivers rely on and what is most likely
 * to break on a Pentium-class target: x87 floating point, 64-bit integer
 * division (a compiler-rt helper on 32-bit x86), stdio, and the Linux UAPI
 * headers of the devices (keypad, watchdog). Exit code 0 means every check
 * passed, so the smoke script can run the binary where the host allows it. */
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include <linux/input.h>
#include <linux/watchdog.h>

/* volatile: stops the optimiser from folding the operations at compile time,
 * which would hide a missing runtime helper (__udivdi3 / __umoddi3). */
static volatile uint64_t big = 0x123456789abcdefULL;
static volatile uint64_t divisor = 1000003ULL;
static volatile double side = 3.0;

int main(void) {
  char text[64];
  uint64_t q = big / divisor;
  uint64_t r = big % divisor;
  double hyp = sqrt(side * side + 4.0 * 4.0);
  double sine = sin(M_PI / 6.0);

  snprintf(text, sizeof text, "%.3f", hyp);
  int ok = q * divisor + r == big && strcmp(text, "5.000") == 0
           && fabs(sine - 0.5) < 1e-12
           /* Presence checks of the kernel headers: they must compile and
            * carry sensible values, not just be found. */
           && sizeof(struct input_event) >= 16 && WDIOC_KEEPALIVE != 0;
  puts(ok ? "smoke-c ok" : "smoke-c FAILED");
  return ok ? 0 : 1;
}
