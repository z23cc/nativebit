#include <crt_externs.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>
#include <algorithm>
#include <filesystem>
#include <vector>

__asm__(".linker_option \"-lc++\"");
#include "../../common/nb_posix_process.h"
