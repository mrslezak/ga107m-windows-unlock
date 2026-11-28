/* GPL-2.0-only. Exercise actual FindTarget against a mocked PCI inventory. */
#define efi_main static GuUnusedEfiMain
#include "../app.c"
#undef efi_main
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

GU_PLATFORM Gu;
static EFI_PCI_IO_PROTOCOL devices[3];
static EFI_BOOT_SERVICES bs;
static UINT32 configs[3][64];
static UINTN count;
static BOOLEAN broken;
static UINTN index_of(EFI_PCI_IO_PROTOCOL *pci) {return (UINTN)(pci-devices);}
static EFI_STATUS EFIAPI pci_read(EFI_PCI_IO_PROTOCOL *pci,EFI_PCI_IO_PROTOCOL_WIDTH width,UINT32 offset,UINTN n,VOID *value) {
  if(broken && index_of(pci)==0)return EFI_DEVICE_ERROR;
  memcpy(value,&configs[index_of(pci)][offset/4],n*4);return EFI_SUCCESS;
}
static EFI_STATUS EFIAPI location(EFI_PCI_IO_PROTOCOL *pci,UINTN *s,UINTN *b,UINTN *d,UINTN *f) {
  *s=0;*b=3+index_of(pci);*d=0;*f=0;return EFI_SUCCESS;
}
static EFI_STATUS EFIAPI enumerate(EFI_LOCATE_SEARCH_TYPE type,EFI_GUID *guid,VOID *key,UINTN *n,EFI_HANDLE **handles) {
  *n=count;*handles=malloc(count*sizeof(EFI_HANDLE));
  for(UINTN i=0;i<count;i++)(*handles)[i]=(EFI_HANDLE)&devices[i];
  return EFI_SUCCESS;
}
static EFI_STATUS EFIAPI protocol(EFI_HANDLE handle,EFI_GUID *guid,VOID **result) {*result=handle;return EFI_SUCCESS;}
EFI_STATUS GuConfigRead(EFI_PCI_IO_PROTOCOL_WIDTH width,UINT32 offset,VOID *value) {
  return pci_read(Gu.pci,width,offset,1,value);
}
VOID GuFree(VOID *p) {free(p);}
VOID GuLog(const char *format,...) {}
VOID GuLogText(const char *text) {}
BOOLEAN GuLogReady(VOID) {return TRUE;}
static void setup(void) {
  memset(&Gu,0,sizeof(Gu));memset(&bs,0,sizeof(bs));memset(configs,0,sizeof(configs));
  Gu.bs=&bs;bs.LocateHandleBuffer=enumerate;bs.HandleProtocol=protocol;count=3;broken=FALSE;
  for(UINTN i=0;i<3;i++){devices[i].Pci.Read=pci_read;devices[i].GetLocation=location;}
  configs[0][0]=0x46888086;configs[0][2]=0x030000a1;
  configs[1][0]=0x24dc10de;configs[1][1]=0x00100002;configs[1][2]=0x030200a1;
  configs[1][11]=0x3a5817aa;configs[1][13]=0x40;
  configs[1][0x40/4]=0x00034801;configs[1][0x48/4]=0x00020010;configs[1][0x4c/4]=0x10000000;
  configs[2][0]=0x228b10de;configs[2][2]=0x040300a1; /* NVIDIA audio, not a GPU candidate. */
}
int main(void) {
  setup();assert(FindTarget()==EFI_SUCCESS && Gu.pci==&devices[1]);
  assert(InitialConfig[0]==0x24dc10de && InitialConfig[11]==0x3a5817aa);
  setup();configs[1][0]=0x248410de;configs[1][11]=0x12341043;
  assert(FindTarget()==EFI_SUCCESS && InitialConfig[0]==0x248410de);
  setup();configs[2][2]=0x030000a1;
  assert(EFI_ERROR(FindTarget()) && !Gu.pci && !Gu.handle);
  setup();configs[1][2]=0x040300a1;assert(EFI_ERROR(FindTarget()) && !Gu.pci);
  setup();broken=TRUE;assert(EFI_ERROR(FindTarget()) && !Gu.pci);
  puts("Actual adaptive FindTarget: alternate identities discovered; ambiguity/missing/incomplete inventory refused");
  return 0;
}