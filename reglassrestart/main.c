// Userspace reboot, for the slider in Control Center. SpringBoard may not ask for it, root may: this is all this tool does, and
// only for SpringBoard.
#include <dlfcn.h>
#include <limits.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

extern int proc_pidpath(int pid, void *buffer, uint32_t size);

int main(void) {
    char who[4 * PATH_MAX] = {0};
    const char *end = "/SpringBoard.app/SpringBoard";
    int n = proc_pidpath(getppid(), who, sizeof who - 1);
    if (n < (int)strlen(end) || strcmp(who + strlen(who) - strlen(end), end)) return 4;
    setgid(0); setuid(0);
    if (getuid() != 0) return 2;
    int (*again)(uint64_t, ...) = (int (*)(uint64_t, ...))dlsym(RTLD_DEFAULT, "reboot3");
    if (!again) return 5;
    return again(0x2000000000000000ULL) ? 3 : 0;   // RB2_USERREBOOT
}
