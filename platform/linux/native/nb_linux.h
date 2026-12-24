#pragma once
#include "../../common/nb_host_core.h"

#ifdef NB_LINUX_TEST
void nb_test_lose_device(int64_t app);
uint64_t nb_test_damage(int64_t target);
#endif
