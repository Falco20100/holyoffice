/* Host harness for the SlidesLoad() parser from HolyOffice.HC.
   The parser walker is extracted VERBATIM and type-translated. */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef long long LL;
typedef double D;
typedef unsigned char UC;
typedef int BOOL;
#define TRUE 1
#define FALSE 0

#define MAlloc malloc
#define MemCpy memcpy
#define Free free
#define StrLen strlen
#define StrNew strdup

#define SLD_MAX 40
#define SLD_LINES 8

/* OffStrNN from the suite's helper section (extracted verbatim, translated). */
UC *OffStrNN(UC *src, LL n)
{
  UC *res;
  res=MAlloc(n+1);
  MemCpy(res,src,n);
  res[n]=0;
  return res;
}

UC *sld_title[SLD_MAX];
UC *sld_body[SLD_MAX][SLD_LINES];
LL sld_cnt,sld_cur;

void SlidesFree()
{//Free the deck AND NULL every slot, so later loads never
  //stumble on stale pointers.
  LL i,j;
  for (i=0;i<sld_cnt;i++) {
    Free(sld_title[i]);
    sld_title[i]=NULL;
    for (j=0;j<SLD_LINES;j++) {
      Free(sld_body[i][j]);
      sld_body[i][j]=NULL;
    }
  }
  sld_cnt=0;
}

void SlidesLoad()
{
  UC *buf,*full,*st,*end;
  LL size,i,line_len;
  { FILE *f=fopen("testdeck.sl","rb"); long n;
      fseek(f,0,SEEK_END); n=ftell(f); fseek(f,0,SEEK_SET);
      buf=MAlloc(n+1); fread(buf,1,n,f); fclose(f); buf[n]=0; size=n; }
  SlidesFree();
  if (!buf)
    return;
  st=buf;
  i=0;
  while (*st && sld_cnt<=SLD_MAX) {
    if (*st=='\n' || *st=='\r') {
      st++;
      continue;
    }
    if (*st=='#' && st[1]=='S' && st[2]=='L' && st[3]=='I' &&
	st[4]=='D' && st[5]=='E') {
      st+=6;
      if (sld_cnt)
	i=0;
      else {
	sld_cnt=1;
	i=0;
      }
      while (*st=='\r' || *st=='\n')
	st++;
      //Title = first non-empty line.
      end=st;
      while (*end && *end!='\n' && *end!='\r')
	end++;
      line_len=end-st;
      if (line_len>0) {
	sld_title[sld_cnt-1]=OffStrNN(st,line_len);
	st=end;
	i=0;
	while (*st && *st!='\n' && *st!='\r')
	  st++;
      }
      while (*st) {
	while (*st=='\r' || *st=='\n')
	  st++;
	if (!*st)
	  break;
	if (*st=='#' && st[1]=='S' && st[2]=='L' && st[3]=='I' &&
	    st[4]=='D' && st[5]=='E')
	  break;		//That's the next slide.
	end=st;
	while (*end && *end!='\n' && *end!='\r')
	  end++;
	line_len=end-st;
	if (line_len>0) {
	  if (i<SLD_LINES)
	    sld_body[sld_cnt-1][i++]=OffStrNN(st,line_len);
	  else
	    break;		//Too many lines -- skip the rest.
	}
	st=end;
	while (*st && *st!='\n' && *st!='\r')
	  st++;
      }
      if (++sld_cnt>SLD_MAX)
	break;
    } else {
      //Skip the rest of this line.
      while (*st && *st!='\n' && *st!='\r')
	st++;
    }
  }
  Free(buf);
  if (sld_cnt)
    sld_cnt--;		//The final increment overshoots.
}

UC *SlidesDefaultDeck()
{
  return StrNew(
    "#SLIDE\n"
    "WELCOME TO HOLYOFFICE\n"
    "AN OFFICE SUITE WRITTEN IN HOLYC FOR TEMPLEOS\n"
    "USE IT TO CREATE, CALCULATE AND PRESENT\n"
    "#SLIDE\n"
    "SPREADSHEET\n"
    "TYPE =SUM(A1:B4) AND LET THE GRID DO THE MATH\n"
    "FORMULAS, CELL REFS, RANGES, SUM AVG MIN MAX\n"
    "#SLIDE\n"
    "PRESENTATION\n"
    "EDIT THIS DECK (ENTER) AND SHOW IT (F5)\n"
    "KEEP IT SIMPLE, LIKE THE C64 DAYS\n");
}



static void deck_write(const char *content)
{
  FILE *f = fopen("testdeck.sl", "wb");
  fwrite(content, 1, strlen(content), f);
  fclose(f);
}

static int ntests, nfail;

static void chk_slide(LL idx, const char *title, const char *b0, const char *b1)
{
  ntests++;
  if (idx >= sld_cnt ||
      (title && (!sld_title[idx] || strcmp((char*)sld_title[idx], title))) ||
      (b0 && (!sld_body[idx][0] || strcmp((char*)sld_body[idx][0], b0))) ||
      (b1 && (!sld_body[idx][1] || strcmp((char*)sld_body[idx][1], b1)))) {
    nfail++;
    printf("FAIL slide %lld: cnt=%lld title=%s b0=%s b1=%s (want %s|%s|%s)\n",
	   idx, sld_cnt,
	   sld_title[idx] ? (char*)sld_title[idx] : "(null)",
	   sld_body[idx][0] ? (char*)sld_body[idx][0] : "(null)",
	   sld_body[idx][1] ? (char*)sld_body[idx][1] : "(null)",
	   title ? title : "-", b0 ? b0 : "-", b1 ? b1 : "-");
  }
}

static void chk_cnt(LL want)
{
  ntests++;
  if (sld_cnt != want) {
    nfail++;
    printf("FAIL count: got %lld want %lld\n", sld_cnt, want);
  }
}

int main(void)
{
  const char *deck =
    "#SLIDE\n"
    "Welcome to TempleOffice\n"
    "An office suite written in HolyC for TempleOS\n"
    "Use it to create, calculate and present\n"
    "#SLIDE\n"
    "Spreadsheet\n"
    "Type =SUM(A1:B4) and let the grid do the math\n"
    "Formulas, cell refs, ranges, SUM AVG MIN MAX\n"
    "#SLIDE\n"
    "Presentation\n"
    "Edit this deck (ENTER) and show it (F5)\n";
  deck_write(deck);
  SlidesLoad();
  chk_cnt(3);
  chk_slide(0, "Welcome to TempleOffice",
	    "An office suite written in HolyC for TempleOS",
	    "Use it to create, calculate and present");
  chk_slide(1, "Spreadsheet",
	    "Type =SUM(A1:B4) and let the grid do the math",
	    "Formulas, cell refs, ranges, SUM AVG MIN MAX");
  chk_slide(2, "Presentation", "Edit this deck (ENTER) and show it (F5)", NULL);

  /* Blank lines between slides. */
  deck_write("#SLIDE\n\n\nTitle A\nbody1\n\n#SLIDE\n\nTitle B\nbody2\n");
  SlidesLoad();
  chk_cnt(2);
  chk_slide(0, "Title A", "body1", NULL);
  chk_slide(1, "Title B", "body2", NULL);

  /* A slide with more than 8 body lines is truncated at 8. */
  deck_write("#SLIDE\nTitle\n1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n");
  SlidesLoad();
  chk_cnt(1);
  chk_slide(0, "Title", "1", "2");
  { int i; for (i = 0; i < 8; i++)
      if (!sld_body[0][i]) { nfail++; printf("FAIL body[0][%d] missing\n", i); }
    if (sld_body[0][8]) { nfail++; printf("FAIL body[0][8] not truncated\n"); }
    ntests += 2; }

  /* No #SLIDE marker: empty deck. */
  deck_write("just some text\nno markers here\n");
  SlidesLoad();
  chk_cnt(0);

  /* Junk before the first marker is ignored. */
  deck_write("garbage line\n#SLIDE\nReal Title\nReal Body\n");
  SlidesLoad();
  chk_cnt(1);
  chk_slide(0, "Real Title", "Real Body", NULL);

  /* '#' at line start that isn't '#SLIDE' must be skipped. */
  deck_write("#SLIDE\nTitle\n#NOTAMARKER\nbody\n#SLIDE\nSecond\nb2\n");
  SlidesLoad();
  chk_cnt(2);
  chk_slide(1, "Second", "b2", NULL);

  /* Too many slides are capped. */
  { char big[2000]; int k;
    big[0] = 0;
    for (k = 0; k < 45; k++) {
      char line[64];
      snprintf(line, sizeof line, "#SLIDE\nSlide %d\n", k + 1);
      strcat(big, line);
    }
    deck_write(big);
  }
  SlidesLoad();
  chk_cnt(40);

  /* CRLF line endings. */
  deck_write("#SLIDE\r\nCR Title\r\ncr body\r\n#SLIDE\r\nSecond\r\nb2\r\n");
  SlidesLoad();
  chk_cnt(2);
  chk_slide(0, "CR Title", "cr body", NULL);

  printf("%d tests, %d failed\n", ntests, nfail);
  return nfail ? 1 : 0;
}