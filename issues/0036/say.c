#include <os/log.h>
#include <mach/mach_time.h>
#include <unistd.h>
int main(int c,char**v){ os_log_t l=os_log_create("com.example.clocktest","t");
 os_log(l,"%{public}s absolute=%{public}llu", v[1], mach_absolute_time()); usleep(300000); }
