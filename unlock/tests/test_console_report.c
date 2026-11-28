/* Exercise production console/report IO with firmware services mocked. */
#include "../app_io.c"
#include <assert.h>
#include <stdio.h>

GU_PLATFORM Gu;
/* Unused asset/service entrypoints in the included translation unit must never
  run in this console-only test; satisfy host linker references explicitly. */
GU_ASSET GuAssets[5];
VOID *GuAlloc(size_t bytes) {assert(0);return NULL;}
VOID GuFree(VOID *memory) {assert(0);}
BOOLEAN GuSafeToReturn(VOID) {assert(0);return FALSE;}
BOOLEAN GuHashMatches(const VOID *data,UINTN size,const char *hex) {assert(0);return FALSE;}
static EFI_SIMPLE_TEXT_OUTPUT_MODE mode;
static EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL console;
static EFI_SYSTEM_TABLE table;
static EFI_FILE_PROTOCOL report;
static UINTN width,height,writes,flushes,positions;
static BOOLEAN output_fail,cursor_fail,query_fail,write_fail,flush_fail,short_write;
static char captured[32768];
static CHAR16 screen[50][200];
static UINTN captured_size;
static EFI_STATUS EFIAPI query(EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL *self,UINTN m,UINTN *c,UINTN *r) {
  *c=width;*r=height;return query_fail?EFI_DEVICE_ERROR:EFI_SUCCESS;
}
static EFI_STATUS EFIAPI position(EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL *self,UINTN c,UINTN r) {
  assert(c<width-1 && r<height-1);positions++;
  if(cursor_fail)return EFI_DEVICE_ERROR;
  mode.CursorColumn=(INT32)c;mode.CursorRow=(INT32)r;return EFI_SUCCESS;
}
static EFI_STATUS EFIAPI output(EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL *self,CHAR16 *text) {
  if(output_fail)return EFI_DEVICE_ERROR;
  while(*text) {
    assert(*text!='\n' && *text!='\r' && *text!='\t');
    assert(mode.CursorRow>=0 && (UINTN)mode.CursorRow<height-1);
    assert(mode.CursorColumn>=0 && (UINTN)mode.CursorColumn<width-1);
    screen[mode.CursorRow][mode.CursorColumn]=*text++;
    mode.CursorColumn++;
  }
  return EFI_SUCCESS;
}
static EFI_STATUS EFIAPI write_report(EFI_FILE_PROTOCOL *self,UINTN *size,VOID *data) {
  writes++;
  if(write_fail)return EFI_DEVICE_ERROR;
  if(short_write && *size)(*size)--;
  assert(captured_size+*size<sizeof(captured));
  memcpy(captured+captured_size,data,*size);captured_size+=*size;
  return EFI_SUCCESS;
}
static EFI_STATUS EFIAPI flush_report(EFI_FILE_PROTOCOL *self) {
  flushes++;return flush_fail?EFI_DEVICE_ERROR:EFI_SUCCESS;
}
static void setup(UINTN c,UINTN r) {
  memset(&Gu,0,sizeof(Gu));memset(&mode,0,sizeof(mode));
  memset(&console,0,sizeof(console));memset(&table,0,sizeof(table));
  memset(&report,0,sizeof(report));memset(captured,0,sizeof(captured));
  memset(screen,0,sizeof(screen));
  width=c;height=r;writes=flushes=positions=captured_size=0;
  output_fail=cursor_fail=query_fail=write_fail=flush_fail=short_write=FALSE;
  console.Mode=&mode;console.QueryMode=query;console.OutputString=output;
  console.SetCursorPosition=position;table.ConOut=&console;Table=&table;
  report.Write=write_report;report.Flush=flush_report;Report=&report;LogFault=FALSE;
}
int main(void) {
  const char *message="long progress message with\ttab\r\nnext line\n";
  const UINTN sizes[][2]={{80,25},{8,3},{2,2},{200,50}};
  for(UINTN s=0;s<sizeof(sizes)/sizeof(sizes[0]);s++) {
    setup(sizes[s][0],sizes[s][1]);
    /* Start on the firmware's bottom row, then repeatedly cycle the display. */
    mode.CursorRow=(INT32)height-1;
    for(UINTN i=0;i<200;i++)GuLogText(message);
    assert(GuLogReady() && !Gu.fault && positions>0);
    assert(writes==200 && flushes==200 && captured_size==200*strlen(message));
    for(UINTN i=0;i<200;i++)assert(!memcmp(captured+i*strlen(message),message,strlen(message)));
  }
  setup(80,25);GuLogText("partial");GuLogText(" continues\n");
  assert(!strcmp(captured,"partial continues\n") && GuLogReady());
  setup(80,25);GuLogText("visible\r\n");
  assert(screen[0][0]=='v' && screen[0][6]=='e' && screen[0][7]==' ');
  /* A shorter replacement clears stale characters from the overwritten row. */
  setup(8,3);GuLogText("abcdef\nsecond\nxy\n");
  assert(screen[0][0]=='x' && screen[0][1]=='y' && screen[0][2]==' ' && screen[0][6]==' ');
  for(UINTN failure=0;failure<6;failure++) {
    setup(80,25);Gu.armed=TRUE;
    switch(failure) {
      case 0:output_fail=TRUE;break;
      case 1:cursor_fail=TRUE;break;
      case 2:query_fail=TRUE;break;
      case 3:write_fail=TRUE;break;
      case 4:flush_fail=TRUE;break;
      case 5:short_write=TRUE;break;
    }
    GuLogText("progress\n");assert(!GuLogReady() && Gu.fault);
  }
  setup(1,1);Gu.armed=TRUE;GuLogText("progress\n");assert(!GuLogReady() && Gu.fault);
  puts("PASS non-scrolling console: narrow/wide screens, long lines, repeated updates; full report and per-message flush preserved; IO failures contained");
  return 0;
}