#define NB_ZONE_TEST
static int opens;
#include "../../packages/nativebit/platform/zone/zone.c"
#include <assert.h>
#include <stdio.h>
int main(void) {
    LARGE_INTEGER start, end, hz;
    QueryPerformanceFrequency(&hz);
    QueryPerformanceCounter(&start);
    for (int i=0;i<200;i++) {
        int s=nb_zone_offset(L"America/New_York",16,1767283200.0+3600*i);
        assert(s>-86400 && s<86400);
    }
    QueryPerformanceCounter(&end);
    printf("ICU 200 conversions %.3f ms, %d opens\n",1000.0*(double)(end.QuadPart-start.QuadPart)/(double)hz.QuadPart,opens);
    assert(opens==1);
    return 0;
}
