/* GPL-2.0-only. Actual shared discovery predicate/config guard, no hardware. */
#include "../checks.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
  UINT32 c[64]={0};GU_CAPS caps;
  c[1]=0x00100002;c[2]=0x030200a1;c[13]=0x40;
  c[0x40/4]=0x00034801;c[0x48/4]=0x00020010;c[0x4c/4]=0x10000000;
  const UINT32 ids[]={0x249c10de,0x24dc10de,0x248410de};
  const UINT32 subs[]={0x22e117aa,0x3a5817aa,0x12341043};
  for(UINTN i=0;i<3;i++) {
    c[0]=ids[i];c[11]=subs[i];
    assert(GuDiscoveryCandidate(c));
    assert(GuCheckConfig(c,0,3+i,0,0,&caps));
  }
  c[0]=0x46888086;assert(!GuDiscoveryCandidate(c));
  c[0]=0x249c10de;c[2]=0x040300a1;assert(!GuDiscoveryCandidate(c));
  c[2]=0x030200a1;c[3]=0x00010000;assert(!GuDiscoveryCandidate(c));
  c[3]=0;c[0]=0xffff10de;assert(!GuDiscoveryCandidate(c));
  c[0]=0x000010de;assert(!GuDiscoveryCandidate(c));
  c[0]=0x24dc10de;c[1]|=4;assert(!GuCheckConfig(c,0,5,0,0,&caps));
  assert(!GuDiscoveryCandidate(NULL));
  puts("Adaptive NVIDIA discovery: alternate PCI/subsystem/BDF accepted; non-display/invalid identities and BME refused");
  return 0;
}