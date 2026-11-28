/* GPL-2.0-only. Exercise the actual application cold gate, hardware IO mocked. */
/* Make the unused EFI entry local so the compiler omits its service graph. */
#define efi_main static GuUnusedEfiMain
#include "../app.c"
#undef efi_main
#include <assert.h>
#include <stdio.h>
#include <string.h>

GU_PLATFORM Gu;
static UINT32 sample[9];
static UINT32 entry0,entry1;
static const UINT32 offsets[]={0,0x118128,0x118234,0x110100,0x1fa828,0x823804,0x1183a4,0x82381c,0x823820};
static BOOLEAN log_ok=TRUE,latched;
UINT32 GuRead32(UINT32 offset) {
  for(UINTN i=0;i<9;i++)if(offsets[i]==offset)return sample[i];
  assert(0);return 0xffffffffU;
}
EFI_STATUS GuConfigRead(EFI_PCI_IO_PROTOCOL_WIDTH width,UINT32 offset,VOID *value) {
  *(UINT32 *)value=2;return EFI_SUCCESS;
}
VOID GuLog(const char *format,...) {}
VOID GuLogText(const char *text) {}
BOOLEAN GuLogReady(VOID) {return log_ok;}
BOOLEAN GuGetEntrySelectors(UINT32 *a,UINT32 *b) {
  if(!latched)return FALSE;*a=entry0;*b=entry1;return TRUE;
}
BOOLEAN GuLatchEntrySelectors(UINT32 a,UINT32 b) {
  if(Gu.fault || !Gu.prom_verified || Gu.started || a==0xffffffffU ||
     (a&0xffff0000U)==0xbadf0000U || a==0x88888888U || b>0xfU)return FALSE;
  if(latched)return a==entry0 && b==entry1;
  entry0=a;entry1=b;latched=TRUE;return TRUE;
}
static void setup(void) {
  const UINT32 good[]={0xb74000a1,0x8b8f,0x3ff,0x10,0,0xffffff8f,0x4000,GU_EXPECTED_ENTRY_SS0,GU_EXPECTED_ENTRY_SS1};
  memcpy(sample,good,sizeof(sample));memset(&Gu,0,sizeof(Gu));
  entry0=entry1=0;
  Gu.prom_verified=TRUE;Gu.pci=(EFI_PCI_IO_PROTOCOL *)(UINTN)1;latched=FALSE;log_ok=TRUE;
}
int main(void) {
  setup();assert(ColdCheck()==EFI_SUCCESS && Gu.profile_verified && latched);
  for(UINTN i=0;i<7;i++) {
    setup();sample[i]^=1;
    assert(EFI_ERROR(ColdCheck()) && !Gu.profile_verified && !latched);
  }
  /* Report values do not gate the first validated live entry. */
  setup();sample[7]^=0x100U;
  assert(ColdCheck()==EFI_SUCCESS && Gu.profile_verified && latched);
  assert(entry0==sample[7] && entry1==sample[8]);
  assert(ColdCheck()==EFI_SUCCESS);
  /* A change after latching still fails within the same attempt. */
  sample[7]^=0x100U;assert(ColdCheck()==EFI_NOT_READY);
  setup();sample[8]^=1U;assert(ColdCheck()==EFI_SUCCESS && entry1==sample[8]);
  sample[8]^=1U;assert(ColdCheck()==EFI_NOT_READY);
  const UINT32 invalid0[]={0xffffffffU,0xbadf0000U,0x88888888U};
  for(UINTN i=0;i<sizeof(invalid0)/sizeof(invalid0[0]);i++) {
    setup();sample[7]=invalid0[i];assert(ColdCheck()==EFI_NOT_READY && !latched);
  }
  setup();sample[8]=0x10U;assert(ColdCheck()==EFI_NOT_READY && !latched);
  setup();Gu.prom_verified=FALSE;assert(EFI_ERROR(ColdCheck()) && !latched);
  setup();Gu.fault=TRUE;assert(EFI_ERROR(ColdCheck()) && !latched);
  setup();log_ok=FALSE;assert(EFI_ERROR(ColdCheck()) && !Gu.profile_verified);
  puts("GA104 actual ColdCheck: live entry accepted; same-attempt changes, invalid selectors, cold pins and PROM/fault/log refused (mocked IO)");
  return 0;
}