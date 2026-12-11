/* Host harness for the HolyOffice.HC expression engine.
   The evaluator + sheet callback code is extracted VERBATIM from the
   HolyC file and type-translated (I64->LL, F64->D, U8->UC, Bool->BOOL,
   Str2F64->strtod, StrCmp->strcmp).  This tests parser logic, which is
   the part most likely to be wrong. */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

typedef long long LL;
typedef double D;
typedef unsigned char UC;
typedef int BOOL;
#define TRUE 1
#define FALSE 0

#define OFF_COLS 10
#define OFF_ROWS 50

static inline D tt_strtod(UC *s, UC **e) { return strtod((char*)s, (char**)e); }
#define Str2F64 tt_strtod
#define StrCmp strcmp
#define MAlloc malloc
#define MemCpy memcpy

/* The extracted code expects these globals. */
BOOL se_cb_err;
UC *sht_cell[OFF_ROWS][OFF_COLS];
BOOL sht_work[OFF_ROWS][OFF_COLS];

BOOL se_cb_err;			//Set by the cell callback on failure.

D OffEvalExpr(UC **sp,BOOL *ok,D (*cb)(LL,LL));
D OffEvalTerm(UC **sp,BOOL *ok,D (*cb)(LL,LL));
D OffEvalFactor(UC **sp,BOOL *ok,D (*cb)(LL,LL));

D OffEvalPrimary(UC **sp,BOOL *ok,D (*cb)(LL,LL))
{
  UC *st,*end,*fun_name,buf[16];
  UC ch;
  D v,res;
  LL col,row,i,c1,c2,r1,r2,rc,cc,arg_cnt;
  BOOL range;
  while (**sp==' ' || **sp=='\t')
    (*sp)++;
  ch=**sp;
  if (ch>='0' && ch<='9' || ch=='.') {
    v=Str2F64(*sp,&end);
    *sp=end;
    return v;
  } else if (ch>='A' && ch<='Z' || ch>='a' && ch<='z') {
    //Read an identifier: either a function name or a cell ref.
    st=*sp;
    i=0;
    while (**sp>='A' && **sp<='Z' || **sp>='a' && **sp<='z') {
      if (i<15)
	buf[i++]=**sp;
      (*sp)++;
    }
    buf[i]=0;
    if (**sp=='(') {
      //Function call.
      fun_name=buf;
      for (i=0;fun_name[i];i++)
	if (fun_name[i]>='a' && fun_name[i]<='z')
	  fun_name[i]=fun_name[i]-'a'+'A';
      (*sp)++;			//Skip '('.
      while (**sp==' ' || **sp=='\t')
	(*sp)++;
      res=0;
      arg_cnt=0;
      //Handle the aggregate functions.
      if (!StrCmp(fun_name,"SUM") || !StrCmp(fun_name,"AVG") ||
	  !StrCmp(fun_name,"MIN") || !StrCmp(fun_name,"MAX")) {
	BOOL have_min=FALSE;
	D sum=0,val,min_val=0,max_val=0;
	LL cnt_sum=0,cnt_cells=0;
	while (**sp && **sp!=')') {
	  while (**sp==' ' || **sp=='\t')
	    (*sp)++;
	  if (!cb) {
	    *ok=FALSE;
	    return 0;
	  }
	  //Try a range like A1:B3.
	  range=FALSE;
	  if (**sp>='A' && **sp<='Z' || **sp>='a' && **sp<='z') {
	    //Lookahead for col ':' row.
	    st=*sp;
	    if ((*sp)[1]>='A' && (*sp)[1]<='Z' ||
		(*sp)[1]>='a' && (*sp)[1]<='z')
	      range=FALSE;	//Two-letter prefix -- can't be a ref.
	    else {
	      col=0;
	      if (**sp>='a' && **sp<='z')
		col=**sp-'a';
	      else
		col=**sp-'A';
	      (*sp)++;
	      row=0;
	      while (**sp>='0' && **sp<='9') {
		row=row*10+**sp-'0';
		(*sp)++;
	      }
	      while (**sp==' ' || **sp=='\t')
		(*sp)++;
	      if (**sp==':' && row>0) {
		(*sp)++;
		while (**sp==' ' || **sp=='\t')
		  (*sp)++;
		if (**sp>='A' && **sp<='Z' || **sp>='a' && **sp<='z') {
		  if (**sp>='a' && **sp<='z')
		    c2=**sp-'a';
		  else
		    c2=**sp-'A';
		  (*sp)++;
		  r2=0;
		  while (**sp>='0' && **sp<='9') {
		    r2=r2*10+**sp-'0';
		    (*sp)++;
		  }
		  if (r2>0 && col<=c2) {
		    //It was a real range.
		    range=TRUE;
		    for (rc=r1=row;rc<=r2 && rc<=OFF_ROWS;rc++)
		      for (cc=col;cc<=c2 && cc<OFF_COLS;cc++) {
			se_cb_err=FALSE;
			val=cb(cc,rc-1);
			if (se_cb_err) {
			  *ok=FALSE;
			  return 0;
			}
			sum+=val;
			cnt_cells++;
			if (!have_min || val<min_val)
			  min_val=val;
			if (!have_min || val>max_val)
			  max_val=val;
			have_min=TRUE;
		      }
		  } else {
		    *ok=FALSE;	//Bad range endpoint.
		    return 0;
		  }
		}
	      } else {
		//Single cell.
		se_cb_err=FALSE;
		val=cb(col,row-1);
		if (se_cb_err) {
		  *ok=FALSE;
		  return 0;
		}
		sum+=val;
		cnt_sum++;
		if (!have_min || val<min_val)
		  min_val=val;
		if (!have_min || val>max_val)
		  max_val=val;
		have_min=TRUE;
	      }
	    }
	  } else {
	    //Plain expression argument.
	    val=OffEvalExpr(sp,ok,cb);
	    if (!*ok)
	      return 0;
	    sum+=val;
	    cnt_sum++;
	    if (!have_min || val<min_val)
	      min_val=val;
	    if (!have_min || val>max_val)
	      max_val=val;
	    have_min=TRUE;
	  }
	  arg_cnt++;
	  while (**sp==' ' || **sp=='\t')
	    (*sp)++;
	  if (**sp==',')
	    (*sp)++;
	  else
	    break;
	}
	if (**sp!=')') {
	  *ok=FALSE;
	  return 0;
	}
	(*sp)++;
	if (arg_cnt==0) {
	  *ok=FALSE;
	  return 0;
	}
	if (!StrCmp(fun_name,"SUM"))
	  return sum;
	else if (!StrCmp(fun_name,"AVG")) {
	  if (!cnt_sum && !cnt_cells) {
	    *ok=FALSE;
	    return 0;
	  }
	  return sum/(cnt_sum+cnt_cells);
	}
	else if (!StrCmp(fun_name,"MIN")) {
	  if (!have_min) {
	    *ok=FALSE;
	    return 0;
	  }
	  return min_val;
	}
	else
	  return max_val;
      } else {
	//ABS / INT and friends: single argument.
	if (StrCmp(fun_name,"ABS") && StrCmp(fun_name,"INT")) {
	  *ok=FALSE;
	  return 0;
	}
	v=OffEvalExpr(sp,ok,cb);
	if (!*ok)
	  return 0;
	while (**sp==' ' || **sp=='\t')
	  (*sp)++;
	if (**sp!=')') {
	  *ok=FALSE;
	  return 0;
	}
	(*sp)++;
	if (!StrCmp(fun_name,"ABS"))
	  return v<0?-v:v;
	else
	  return (D)(LL)v;
      }
    } else {
      //Cell reference.
      if (!cb) {
	*ok=FALSE;
	return 0;
      }
      if (i!=1) {
	*ok=FALSE;	//Only single-letter columns exist.
	return 0;
      }
      if (buf[0]>='a' && buf[0]<='z')
	col=buf[0]-'a';
      else
	col=buf[0]-'A';
      row=0;
      while (**sp>='0' && **sp<='9') {
	row=row*10+**sp-'0';
	(*sp)++;
      }
      if (row<=0 || col>=OFF_COLS || row>OFF_ROWS) {
	*ok=FALSE;
	return 0;
      }
      se_cb_err=FALSE;
      v=cb(col,row-1);
      if (se_cb_err) {
	*ok=FALSE;
	return 0;
      }
      return v;
    }
  } else if (ch=='(') {
    (*sp)++;
    v=OffEvalExpr(sp,ok,cb);
    if (*ok) {
      while (**sp==' ' || **sp=='\t')
	(*sp)++;
      if (**sp==')')
	(*sp)++;
      else
	*ok=FALSE;
    }
    return v;
  } else {
    *ok=FALSE;
    return 0;
  }
}

D OffEvalFactor(UC **sp,BOOL *ok,D (*cb)(LL,LL))
{
  D v;
  if (**sp=='-') {
    (*sp)++;
    v=OffEvalFactor(sp,ok,cb);
    return -v;
  }
  return OffEvalPrimary(sp,ok,cb);
}

D OffEvalTerm(UC **sp,BOOL *ok,D (*cb)(LL,LL))
{
  UC op;
  D res,v;
  res=OffEvalFactor(sp,ok,cb);
  while (*ok && (**sp=='*' || **sp=='/')) {
    op=**sp;
    (*sp)++;
    v=OffEvalFactor(sp,ok,cb);
    if (op=='*')
      res*=v;
    else {
      if (v==0) {
	*ok=FALSE;
	return 0;
      }
      res/=v;
    }
  }
  return res;
}

D OffEvalExpr(UC **sp,BOOL *ok,D (*cb)(LL,LL))
{
  UC op;
  D res,v;
  res=OffEvalTerm(sp,ok,cb);
  while (*ok && (**sp=='+' || **sp=='-')) {
    op=**sp;
    (*sp)++;
    v=OffEvalTerm(sp,ok,cb);
    if (op=='+')
      res+=v;
    else
      res-=v;
  }
  return res;
}

D OffEval(UC *st,BOOL *ok,D (*cb)(LL,LL))
{//Top-level: evaluate a whole string.
  UC *sp;
  D res;
  *ok=TRUE;
  sp=st;
  res=OffEvalExpr(&sp,ok,cb);
  while (*sp==' ' || *sp=='\t')
    sp++;
  if (*ok && *sp)
    *ok=FALSE;		//Trailing garbage.
  return res;
}


BOOL OffIsNumStr(UC *st)
{//TRUE if the whole string is a plain number.
  UC *end;
  if (!st || !*st)
    return FALSE;
  Str2F64(st,&end);
  while (*end==' ' || *end=='\t')
    end++;
  return !*end;
}

UC *OffStrNN(UC *src,LL n)
{//Copy exactly n bytes into a new NUL-terminated string.
  UC *res;
  res=MAlloc(n+1);
  MemCpy(res,src,n);
  res[n]=0;
  return res;
}


D SheetCellVal(LL col,LL row)
{//Cell callback for the expression engine.
  UC *st,*end;
  D v;
  if (sht_work[row][col]) {
    se_cb_err=TRUE;	//Circular reference.
    return 0;
  }
  st=sht_cell[row][col];
  if (!st) {
    se_cb_err=FALSE;
    return 0;		//Empty cell == 0.
  }
  if (*st=='=') {
    BOOL ok;
    sht_work[row][col]=TRUE;
    v=OffEval(st+1,&ok,&SheetCellVal);
    sht_work[row][col]=FALSE;
    if (!ok) {
      se_cb_err=TRUE;
      return 0;
    }
    se_cb_err=FALSE;
    return v;
  }
  se_cb_err=FALSE;
  v=Str2F64(st,&end);
  while (*end==' ' || *end=='\t')
    end++;
  if (*end) {
    se_cb_err=TRUE;	//Not numeric.
    return 0;
  }
  return v;
}

void SheetGetVal(LL col,LL row,D *v,BOOL *err)
{//Numeric value of a cell for rendering.
  UC *st,*end;
  st=sht_cell[row][col];
  sht_work[row][col]=TRUE;
  *err=FALSE;
  if (!st) {
    *v=0;
    sht_work[row][col]=FALSE;
    return;
  }
  if (*st=='=') {
    BOOL ok;
    *v=OffEval(st+1,&ok,&SheetCellVal);
    sht_work[row][col]=FALSE;
    if (!ok)
      *err=TRUE;
    return;
  }
  *err=!OffIsNumStr(st);
  if (*err)
    *v=0;
  else
    *v=Str2F64(st,&end);
  sht_work[row][col]=FALSE;
}



static int ntests, nfail;

static void chk(const char *expr, D expect, BOOL expect_ok, const char *what)
{
  BOOL ok;
  D v;
  ntests++;
  v = OffEval((UC*)expr, &ok, &SheetCellVal);
  if (ok != expect_ok || (ok && fabs(v - expect) > 1e-9)) {
    nfail++;
    printf("FAIL %s: got v=%.6f ok=%d  (want v=%.6f ok=%d)\n",
	   what, v, ok, expect, expect_ok);
  }
}

static void set(char *ref, char *val)
{
  LL col = ref[0] - 'A', row = 0, i;
  for (i = 1; ref[i] >= '0' && ref[i] <= '9'; i++)
    row = row * 10 + ref[i] - '0';
  sht_cell[row-1][col] = (UC*)val;
}

int main(void)
{
  /* Plain arithmetic */
  chk("1+2*3", 7, TRUE, "1+2*3");
  chk("(1+2)*3", 9, TRUE, "(1+2)*3");
  chk("-5*-2", 10, TRUE, "-5*-2");
  chk("10/4", 2.5, TRUE, "10/4");
  chk("1/0", 0, FALSE, "1/0 (div by zero)");
  chk("  5  ", 5, TRUE, "whitespace");
  chk("1+", 0, FALSE, "1+ (dangling op)");
  chk("2^3", 0, FALSE, "2^3 (no pow op)");
  chk("(1+2)*(3+4)", 21, TRUE, "nested parens");
  chk("1.5*2", 3, TRUE, "decimals");
  chk("-3", -3, TRUE, "unary minus");

  /* Cell refs */
  set("A1", "10"); set("B1", "20"); set("A2", "30"); set("B2", "40");
  chk("A1+B2", 50, TRUE, "A1+B2 refs");
  chk("A1*B1", 200, TRUE, "A1*B1");
  chk("A0", 0, FALSE, "A0 (bad row)");
  chk("AB1", 0, FALSE, "AB1 (two-letter col)");
  chk("J9", 0, TRUE, "J9 (empty col, in-grid)");

  /* Ranges + aggregates */
  set("A3", "5"); set("B3", "6"); set("C3", "7");
  chk("SUM(A1:B2)", 100, TRUE, "SUM 2x2 range");
  chk("SUM(A3:C3)", 18, TRUE, "SUM row range");
  chk("SUM(A1:A3)", 45, TRUE, "SUM col range");
  chk("SUM(1,2,A1)", 13, TRUE, "SUM mixed list");
  chk("AVG(1,2,4)", 7.0/3.0, TRUE, "AVG list");
  chk("MIN(5,3,9)", 3, TRUE, "MIN list");
  chk("MAX(5,3,9)", 9, TRUE, "MAX list");
  chk("SUM()", 0, FALSE, "SUM() empty");
  chk("MIN(A1:B2)", 10, TRUE, "MIN range");
  chk("MAX(A1:B2)", 40, TRUE, "MAX range");
  chk("AVG(A1:B2)", 25, TRUE, "AVG range");
  chk("ABS(-7)", 7, TRUE, "ABS");
  chk("INT(3.9)", 3, TRUE, "INT");
  chk("FOO(1)", 0, FALSE, "unknown function");

  /* Text cell inside a numeric range must error. */
  set("C4", "hello");
  chk("SUM(B3:C4)", 0, FALSE, "text in range");

  /* Formula cell referenced from outside */
  set("D1", "=B2+1");
  chk("D1*A1", 410, TRUE, "formula cell ref");
  chk("SUM(D1:D1)", 41, TRUE, "SUM over formula cell");

  /* Circular reference */
  set("E1", "=E2"); set("E2", "=E1");
  chk("E1", 0, FALSE, "circular ref");

  /* Self-reference */
  set("F1", "=F1*2");
  chk("F1", 0, FALSE, "self ref");

  printf("%d tests, %d failed\n", ntests, nfail);
  return nfail ? 1 : 0;
}