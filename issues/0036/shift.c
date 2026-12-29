#include <mach/mach_time.h>
#include <stdint.h>
/* Within this image the original is called; everyone else gets a value 72,000,000 ticks (3 s) in the past. */
static uint64_t shifted(void){ return mach_continuous_time() - 72000000ull; }
__attribute__((used,section("__DATA,__interpose"))) static struct { const void *r,*o; } i = { (const void*)shifted, (const void*)mach_continuous_time };
