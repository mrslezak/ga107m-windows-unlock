/* GPL-2.0-only. Synthetic GA104 profile: real shared PCI guards, no hardware. */
#include "../checks.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

int main(void) {
  UINT32 c[64]={0};GU_CAPS caps;
  c[0]=GU_BOARD_ID;c[1]=0x00100002;c[2]=0x030200a1;
  c[11]=GU_BOARD_SUBSYSTEM;c[13]=0x40;
  c[0x40/4]=0x00034801;c[0x48/4]=0x00020010;c[0x4c/4]=0x10000000;
  assert(GuCheckConfig(c,0,3,0,0,&caps));
  assert(caps.pm==0x40 && caps.pcie==0x48 && caps.pcie_version==2);
  assert(!GuCheckConfig(c,0,1,0,0,&caps)); /* Old HP BDF is not authorized. */
  assert(!GuCheckConfig(c,1,3,0,0,&caps));
  assert(!GuCheckConfig(c,0,3,1,0,&caps));
  assert(!GuCheckConfig(c,0,3,0,1,&caps));
  c[0]^=1;assert(!GuCheckConfig(c,0,3,0,0,&caps));c[0]^=1;
  c[11]^=1;assert(!GuCheckConfig(c,0,3,0,0,&caps));c[11]^=1;
  c[1]|=4;assert(!GuCheckConfig(c,0,3,0,0,&caps));c[1]&=~4U;
  c[1]&=~2U;assert(!GuCheckConfig(c,0,3,0,0,&caps));c[1]|=2;
  c[0x4c/4]=0;assert(!GuCheckConfig(c,0,3,0,0,&caps));c[0x4c/4]=0x10000000;
  c[0x44/4]=3;assert(!GuCheckConfig(c,0,3,0,0,&caps));c[0x44/4]=0;
  c[0x50/4]=0x8000;assert(!GuCheckConfig(c,0,3,0,0,&caps));c[0x50/4]=0;
  c[0x48/4]|=0x4000;assert(!GuCheckConfig(c,0,3,0,0,&caps));
  puts("GA104 shared config guard checks passed (synthetic, no hardware)");
  return 0;
}