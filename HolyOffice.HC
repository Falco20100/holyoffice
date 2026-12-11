/*
HolyOffice -- an office suite for TempleOS, written in HolyC.
TempleOS 5.03.  Public domain.

Modules:
  [1] Writer ......... word processor.  Opens a .DD document with the
                       built-in DolDoc editor: fonts, colors, embedded
                       images, hyperlinks -- a real word processor.
  [2] Notes .......... plain text editor (.TXT) on the built-in editor.
  [3] Spreadsheet .... A1-style grid: formulas =1+2*3, cell refs =A1+B2,
                       ranges =SUM(A1:B3), functions SUM/AVG/MIN/MAX/ABS.
                       F2 edit, F5 recalc, F8 save, F9 load (Sheet1.SH).
  [4] Presentation ... slides deck (Slides.SL): F5 slideshow, edit the
                       deck text with ENTER (loads back when you quit
                       the editor), arrows/page-up/down navigate.
  [5] Calculator ..... the same expression engine as the spreadsheet,
                       line by line.
  [X] Exit

Keys (shared): ENTER pick, ESC back, arrows navigate.
Run it just like any HolyC file:
  HolyOffice.HC
*/

#help_index "Office"

#define OFF_COLS	10	//Spreadsheet columns A-J
#define OFF_ROWS	50	//Spreadsheet rows 1-50
#define OFF_VIS_ROWS	21	//Rows shown on screen

#define OFF_CELL_W	7	//Cell display width

#define SLD_MAX		40	//Max slides
#define SLD_LINES	8	//Body lines per slide

CDoc *off_doc;			//Suite UI document.

//--------------------------------------------------------------------
//Small string helpers.

Bool OffEndsWith(U8 *st,U8 *suf)
{
  I64 i,j;
  if (!st || !suf)
    return FALSE;
  i=StrLen(st)-StrLen(suf);
  if (i<0)
    return FALSE;
  j=0;
  while (suf[j]) {
    if (st[i+j]!=suf[j])
      return FALSE;
    j++;
  }
  return TRUE;
}

U8 *OffPath(U8 *name)
{//Absolute path for the current directory.
  if (*name==':')
    return StrNew(name);
  return MStrPrint("::%s/%s",Fs->cur_dir,name);
}

U0 OffNumToStr(F64 v,U8 *dst)
{//Compact number string: 3.000 -> "3", 2.5 -> "2.5".
  I64 len;
  if (v==(I64)v) {
    StrPrint(dst,"%d",(I64)v);
    return;
  }
  StrPrint(dst,"%.6f",v);
  len=StrLen(dst);
  while (len>1 && dst[len-1]=='0')
    dst[--len]=0;
  if (len>1 && dst[len-1]=='.')
    dst[--len]=0;
}

Bool OffIsNumStr(U8 *st)
{//TRUE if the whole string is a plain number.
  U8 *end;
  if (!st || !*st)
    return FALSE;
  Str2F64(st,&end);
  while (*end==' ' || *end=='\t')
    end++;
  return !*end;
}

U8 *OffStrNN(U8 *src,I64 n)
{//Copy exactly n bytes into a new NUL-terminated string.
  U8 *res;
  res=MAlloc(n+1);
  MemCpy(res,src,n);
  res[n]=0;
  return res;
}

U0 OffShowDoc()
{//(Re)install our doc as the display doc and repaint.
  Fs->put_doc=Fs->display_doc=off_doc;
  LBts(&Fs->display_flags,DISPLAYf_SHOW);
  DocRecalc(off_doc);
  WinZBufUpdate;
  Refresh;
}

//--------------------------------------------------------------------
//Expression engine.  Shared by spreadsheet and calculator.
//Grammar:
//  expr   := term (('+'|'-') term)*
//  term   := factor (('*'|'/') factor)*
//  factor := '-' factor | primary
//  primary:= number | cellref | func '(' args ')' | '(' expr ')'
//Cellrefs like A1 are only valid when a cell callback is supplied.

Bool se_cb_err;			//Set by the cell callback on failure.

F64 OffEvalExpr(U8 **sp,Bool *ok,F64 (*cb)(I64,I64));
F64 OffEvalTerm(U8 **sp,Bool *ok,F64 (*cb)(I64,I64));
F64 OffEvalFactor(U8 **sp,Bool *ok,F64 (*cb)(I64,I64));

F64 OffEvalPrimary(U8 **sp,Bool *ok,F64 (*cb)(I64,I64))
{
  U8 *st,*end,*fun_name,buf[16];
  U8 ch;
  F64 v,res;
  I64 col,row,i,c1,c2,r1,r2,rc,cc,arg_cnt;
  Bool range;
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
	Bool have_min=FALSE;
	F64 sum=0,val,min_val=0,max_val=0;
	I64 cnt_sum=0,cnt_cells=0;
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
	  return (F64)(I64)v;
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

F64 OffEvalFactor(U8 **sp,Bool *ok,F64 (*cb)(I64,I64))
{
  F64 v;
  if (**sp=='-') {
    (*sp)++;
    v=OffEvalFactor(sp,ok,cb);
    return -v;
  }
  return OffEvalPrimary(sp,ok,cb);
}

F64 OffEvalTerm(U8 **sp,Bool *ok,F64 (*cb)(I64,I64))
{
  U8 op;
  F64 res,v;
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

F64 OffEvalExpr(U8 **sp,Bool *ok,F64 (*cb)(I64,I64))
{
  U8 op;
  F64 res,v;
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

F64 OffEval(U8 *st,Bool *ok,F64 (*cb)(I64,I64))
{//Top-level: evaluate a whole string.
  U8 *sp;
  F64 res;
  *ok=TRUE;
  sp=st;
  res=OffEvalExpr(&sp,ok,cb);
  while (*sp==' ' || *sp=='\t')
    sp++;
  if (*ok && *sp)
    *ok=FALSE;		//Trailing garbage.
  return res;
}

//--------------------------------------------------------------------
//File picker.  Returns a malloc'd full path, or NULL on cancel.
//A "New File..." entry creates the file before returning.

U8 *OffPickFile(U8 *title,U8 *ext)
{
  CDirEntry *root,*tmpde;
  U8 *mask,*full,*name,*st;
  I64 num,i,sel;
  Bool show;

  root=NULL;
  mask=MStrPrint("%s/*",Fs->cur_dir);
  root=FilesFind(mask,FUF_JUST_FILES);
  Free(mask);

  name=NULL;
  sel=0;
  num=0;
  tmpde=root;
  while (tmpde) {
    if (OffEndsWith(tmpde->name,ext))
      num++;
    tmpde=tmpde->next;
  }

  DocClear(off_doc);
  DocPrint(off_doc,"$$TX+CX,\"%s\"$$\n\n",title);
  DocPrint(off_doc,"  NEW FILE...\n\n");
  tmpde=root;
  i=0;
  while (tmpde) {
    if (OffEndsWith(tmpde->name,ext)) {
      if (i==sel)
	DocPrint(off_doc,"$$BG,LTGRAY$$$$FG,BLACK$$> %s$$FG$$$$BG$$\n",tmpde->name);
      else
	DocPrint(off_doc,"  %s\n",tmpde->name);
      i++;
    }
    tmpde=tmpde->next;
  }
  DocPrint(off_doc,"\n\nENTER OPEN    ESC CANCEL");
  OffShowDoc;

  show=TRUE;
  while (TRUE) {
    I64 ch,sc;
    ch=GetKey(&sc,FALSE,TRUE);
    if (!ch) switch (sc.u8[0]) {
      case SC_CURSOR_UP:
	if (sel>0) {
	  sel--;
	  show=TRUE;
	}
	break;
      case SC_CURSOR_DOWN:
	if (sel<num) {
	  sel++;
	  show=TRUE;
	}
	break;
      case SC_HOME:
	sel=0;
	show=TRUE;
	break;
      case SC_END:
	sel=num;
	show=TRUE;
	break;
    } else switch (ch) {
      case '\n':
      case '\r':
	if (!sel) {
	  //New file.
	  name=GetStr("NEW FILE NAME: ","",0);
	  if (name && *name) {
	    if (!OffEndsWith(name,ext)) {
	      st=MStrPrint("%s%s",name,ext);
	      Free(name);
	      name=st;
	    }
	    full=OffPath(name);
	    FileWrite(full,"\n",1);
	    Free(name);
	    DirTreeDel(root);
	    return full;
	  }
	  Free(name);
	} else {
	  //Pick an existing file.
	  i=0;
	  tmpde=root;
	  while (tmpde) {
	    if (OffEndsWith(tmpde->name,ext)) {
	      if (i==sel-1) {
		full=OffPath(tmpde->name);
		DirTreeDel(root);
		return full;
	      }
	      i++;
	    }
	    tmpde=tmpde->next;
	  }
	}
	break;
      case CH_ESC:
      case CH_SHIFT_ESC:
	DirTreeDel(root);
	return NULL;
    }
    if (show) {
      //Rebuild the list (cheap; keeps it simple).
      show=FALSE;
      DocClear(off_doc);
      DocPrint(off_doc,"$$TX+CX,\"%s\"$$\n\n",title);
      DocPrint(off_doc,"  NEW FILE...\n\n");
      tmpde=root;
      i=0;
      while (tmpde) {
	if (OffEndsWith(tmpde->name,ext)) {
	  if (i==sel)
	    DocPrint(off_doc,"$$BG,LTGRAY$$$$FG,BLACK$$> %s$$FG$$$$BG$$\n",tmpde->name);
	  else
	    DocPrint(off_doc,"  %s\n",tmpde->name);
	  i++;
	}
	tmpde=tmpde->next;
      }
      DocPrint(off_doc,"\n\nENTER OPEN    ESC CANCEL");
      OffShowDoc;
    }
  }
}

//--------------------------------------------------------------------
//[1] Writer -- word processor on DolDoc documents.

U0 OffWriter()
{
  U8 *full;
  full=OffPickFile("WRITER -- WORD PROCESSOR","DD");
  if (full) {
    try
      Ed(full);
    catch
      PutExcept;
    Free(full);
    OffShowDoc;
  }
}

//--------------------------------------------------------------------
//[2] Notes -- plain text editor.

U0 OffNotes()
{
  U8 *full;
  full=OffPickFile("NOTES -- PLAIN TEXT","TXT");
  if (full) {
    try
      Plain(full);
    catch
      PutExcept;
    Free(full);
    OffShowDoc;
  }
}

//--------------------------------------------------------------------
//[3] Spreadsheet.

U8 *sht_cell[OFF_ROWS][OFF_COLS];
I64 sht_row,sht_col,sht_top;
Bool sht_work[OFF_ROWS][OFF_COLS];

F64 SheetCellVal(I64 col,I64 row)
{//Cell callback for the expression engine.
  U8 *st,*end;
  F64 v;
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
    Bool ok;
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

U0 SheetGetVal(I64 col,I64 row,F64 *v,Bool *err)
{//Numeric value of a cell for rendering.
  U8 *st,*end;
  st=sht_cell[row][col];
  sht_work[row][col]=TRUE;
  *err=FALSE;
  if (!st) {
    *v=0;
    sht_work[row][col]=FALSE;
    return;
  }
  if (*st=='=') {
    Bool ok;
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

U0 SheetRender()
{
  I64 r,c,i,val_col;
  U8 buf[32],disp[OFF_CELL_W+1];
  F64 v;
  Bool err,sel;
  U8 *st;

  DocClear(off_doc);
  DocPrint(off_doc,"$$TX+CX,\"SPREADSHEET -- SHEET1.SH      [F8 SAVE  F9 LOAD]\"$$\n");
  DocPrint(off_doc,"    ");
  for (c=0;c<OFF_COLS;c++) {
    StrPrint(buf,"%7c",'A'+c);
    DocPrint(off_doc,"%s",buf);
  }
  DocPrint(off_doc,"\n");
  for (r=sht_top;r<sht_top+OFF_VIS_ROWS && r<OFF_ROWS;r++) {
    DocPrint(off_doc,"%4d",r+1);
    for (c=0;c<OFF_COLS;c++) {
      st=sht_cell[r][c];
      sel=(r==sht_row && c==sht_col);
      StrPrint(disp,"%*s",OFF_CELL_W,"");
      if (st && *st=='=') {
	SheetGetVal(c,r,&v,&err);
	if (err)
	  StrCpy(disp,"  ERR  ");
	else {
	  OffNumToStr(v,buf);
	  StrPrint(disp,"%7s",buf);
	}
      } else if (st) {
	if (OffIsNumStr(st)) {
	  SheetGetVal(c,r,&v,&err);
	  OffNumToStr(v,buf);
	  StrPrint(disp,"%7s",buf);
	} else {
	  //Text, left justified, truncated.
	  for (i=0;i<OFF_CELL_W && st[i];i++)
	    disp[i]=st[i];
	  disp[i]=0;
	}
      }
      if (sel)
	DocPrint(off_doc,"$$BG,LTGRAY$$$$FG,BLACK$$%s$$FG$$$$BG$$",disp);
      else
	DocPrint(off_doc,"%s",disp);
    }
    DocPrint(off_doc,"\n");
  }
  DocPrint(off_doc,"\nCELL %c%d: ", 'A'+sht_col,sht_row+1);
  st=sht_cell[sht_row][sht_col];
  if (st)
    DocPrint(off_doc,"%s",st);
  else
    DocPrint(off_doc,"(EMPTY)");
  DocPrint(off_doc,"\n\nF2 EDIT    DEL CLEAR    F5 RECALC    ESC EXIT");
  OffShowDoc;
}

U0 SheetSave()
{
  I64 r,c;
  U8 *acc,*line,*newacc,*full;
  acc=StrNew("SH1\n");
  for (r=0;r<OFF_ROWS;r++)
    for (c=0;c<OFF_COLS;c++)
      if (sht_cell[r][c]) {
	line=MStrPrint("%c%d=%s\n",'A'+c,r+1,sht_cell[r][c]);
	newacc=MStrPrint("%s%s",acc,line);
	Free(acc);
	Free(line);
	acc=newacc;
      }
  full=OffPath("Sheet1.SH");
  FileWrite(full,acc,StrLen(acc));
  Free(full);
  Free(acc);
  DocPrint(off_doc,"\nSAVED SHEET1.SH.  (ANY KEY)");
  OffShowDoc;
  GetKey;
}

U0 SheetLoad()
{
  U8 *buf,*full,*st,*eq;
  I64 size,r,c,row;
  full=OffPath("Sheet1.SH");
  buf=FileRead(full,&size);
  Free(full);
  if (!buf)
    return;	//No file yet -- start empty.
  for (r=0;r<OFF_ROWS;r++)
    for (c=0;c<OFF_COLS;c++) {
      Free(sht_cell[r][c]);
      sht_cell[r][c]=NULL;
    }
  st=buf;
  if (size>=3 && !MemCmp(st,"SH1",3)) {
    st+=3;
    while (st && *st) {
      if (*st=='\n') {
	st++;
	continue;
      }
      if (*st>='A' && *st<='Z') {
	c=*st-'A';
	st++;
	row=0;
	while (*st>='0' && *st<='9') {
	  row=row*10+*st-'0';
	  st++;
	}
	if (row>0 && row<=OFF_ROWS && c<OFF_COLS && *st=='=') {
	  st++;
	  eq=st;
	  while (*st && *st!='\n')
	    st++;
	  if (c<OFF_COLS && row-1<OFF_ROWS) {
	    Free(sht_cell[row-1][c]);
	    sht_cell[row-1][c]=OffStrNN(eq,st-eq);
	  }
	}
      }
      while (*st && *st!='\n')
	st++;
      if (!*st)
	break;
    }
  }
  Free(buf);
  DocPrint(off_doc,"\nLOADED SHEET1.SH.  (ANY KEY)");
  OffShowDoc;
  GetKey;
}

U0 SheetRun()
{
  I64 r,c;
  Bool show;
  U8 *st;
  for (r=0;r<OFF_ROWS;r++)
    for (c=0;c<OFF_COLS;c++)
      sht_cell[r][c]=NULL;
  sht_row=sht_col=sht_top=0;
  SheetLoad;			//Load if present.
  show=TRUE;
  while (TRUE) {
    I64 ch,sc;
    if (show) {
      SheetRender;
      show=FALSE;
    }
    ch=GetKey(&sc,FALSE,TRUE);
    if (!ch) switch (sc.u8[0]) {
      case SC_CURSOR_UP:
	if (sht_row>0) {
	  sht_row--;
	  if (sht_row<sht_top)
	    sht_top=sht_row;
	  show=TRUE;
	}
	break;
      case SC_CURSOR_DOWN:
	if (sht_row<OFF_ROWS-1) {
	  sht_row++;
	  if (sht_row>=sht_top+OFF_VIS_ROWS)
	    sht_top=sht_row-OFF_VIS_ROWS+1;
	  show=TRUE;
	}
	break;
      case SC_CURSOR_LEFT:
	if (sht_col>0) {
	  sht_col--;
	  show=TRUE;
	}
	break;
      case SC_CURSOR_RIGHT:
	if (sht_col<OFF_COLS-1) {
	  sht_col++;
	  show=TRUE;
	}
	break;
      case SC_PAGE_UP:
	sht_row-=OFF_VIS_ROWS;
	if (sht_row<0)
	  sht_row=0;
	if (sht_row<sht_top)
	  sht_top=sht_row;
	show=TRUE;
	break;
      case SC_PAGE_DOWN:
	sht_row+=OFF_VIS_ROWS;
	if (sht_row>=OFF_ROWS)
	  sht_row=OFF_ROWS-1;
	if (sht_row>=sht_top+OFF_VIS_ROWS)
	  sht_top=sht_row-OFF_VIS_ROWS+1;
	show=TRUE;
	break;
      case SC_F2:
      case SC_ENTER:
	DocPrint(off_doc,"\nEDITING %c%d -- ENTER VALUE:",'A'+sht_col,sht_row+1);
	OffShowDoc;
	st=GetStr("VALUE (ENTER KEEPS, ESC CANCELS): ",
		   sht_cell[sht_row][sht_col]?sht_cell[sht_row][sht_col]:"",0);
	if (st && *st) {
	  Free(sht_cell[sht_row][sht_col]);
	  sht_cell[sht_row][sht_col]=StrNew(st);
	} else if (st) {
	  Free(sht_cell[sht_row][sht_col]);
	  sht_cell[sht_row][sht_col]=NULL;
	}
	Free(st);
	show=TRUE;
	break;
      case SC_DELETE:
	Free(sht_cell[sht_row][sht_col]);
	sht_cell[sht_row][sht_col]=NULL;
	show=TRUE;
	break;
      case SC_F5:
	DocPrint(off_doc,"\nRECALCULATED.");
	OffShowDoc;
	show=TRUE;
	break;
      case SC_F8:
	SheetSave;
	show=TRUE;
	break;
      case SC_F9:
	SheetLoad;
	show=TRUE;
	break;
    } else switch (ch) {
      case CH_ESC:
      case CH_SHIFT_ESC:
	//Save on exit.
	SheetSave;
	show=TRUE;
	return;
    }
  }
}

//--------------------------------------------------------------------
//[4] Presentation.

U8 *sld_title[SLD_MAX];
U8 *sld_body[SLD_MAX][SLD_LINES];
I64 sld_cnt,sld_cur;

U0 SlidesFree()
{//Free the deck AND NULL every slot, so later loads never
  //stumble on stale pointers.
  I64 i,j;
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

U0 SlidesLoad()
{
  U8 *buf,*full,*st,*end;
  I64 size,i,line_len;
  full=OffPath("Slides.SL");
  buf=FileRead(full,&size);
  Free(full);
  SlidesFree;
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

U8 *SlidesDefaultDeck()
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

U0 SlidesRender(Bool present)
{
  I64 i,n;
  DocClear(off_doc);
  if (present) {
    DocPrint(off_doc,"\n\n\n\n");
    DocPrint(off_doc,"$$TX+CX,\"$$FG,LTBLUE$$%s$$FG$$\"$$\n\n",sld_title[sld_cur]);
    for (i=0;i<SLD_LINES;i++)
      if (sld_body[sld_cur][i]) {
	DocPrint(off_doc,"\n");
	DocPrint(off_doc,"$$TX+CX,\"%s\"$$\n",sld_body[sld_cur][i]);
      }
    DocPrint(off_doc,"\n\n\n");
    DocPrint(off_doc,"$$TX+CX,\"SLIDE %d / %d    (ESC ENDS SHOW)\"$$\n",
	  sld_cur+1,sld_cnt);
  } else {
    DocPrint(off_doc,"$$TX+CX,\"PRESENTATION -- SLIDES.SL\"$$\n\n");
    for (i=0;i<sld_cnt;i++) {
      if (i==sld_cur)
	DocPrint(off_doc,"$$BG,LTGRAY$$$$FG,BLACK$$> [%d] %s$$FG$$$$BG$$\n",
	      i+1,sld_title[i]);
      else
	DocPrint(off_doc,"  [%d] %s\n",i+1,sld_title[i]);
    }
    DocPrint(off_doc,"\nENTER EDIT DECK    F5 PRESENT    ESC EXIT");
  }
  OffShowDoc;
}

U0 SlidesPresent()
{
  I64 ch,sc;
  if (!sld_cnt)
    return;
  while (TRUE) {
    SlidesRender(TRUE);
    ch=GetKey(&sc,FALSE,TRUE);
    if (!ch) switch (sc.u8[0]) {
      case SC_CURSOR_RIGHT:
      case SC_CURSOR_DOWN:
      case SC_PAGE_DOWN:
	sld_cur++;
	if (sld_cur>=sld_cnt)
	  sld_cur=0;
	break;
      case SC_CURSOR_LEFT:
      case SC_CURSOR_UP:
      case SC_PAGE_UP:
	sld_cur--;
	if (sld_cur<0)
	  sld_cur=sld_cnt-1;
	break;
      case SC_ESC:	//Scan code path shouldn't happen, but be safe.
	return;
    } else switch (ch) {
      case ' ':
      case '\n':
      case '\r':
	sld_cur++;
	if (sld_cur>=sld_cnt)
	  sld_cur=0;
	break;
      case CH_ESC:
      case CH_SHIFT_ESC:
	return;
    }
  }
}

U0 SlidesRun()
{
  U8 *full;
  Bool show;
  full=OffPath("Slides.SL");
  if (!FileFind(full)) {
    //First run: create a small default deck.
    U8 *deck=SlidesDefaultDeck();
    FileWrite(full,deck,StrLen(deck));
    Free(deck);
  }
  Free(full);
  SlidesLoad;
  if (!sld_cnt) {
    sld_cnt=1;
    sld_title[0]=StrNew("EMPTY PRESENTATION");
  }
  sld_cur=0;
  show=TRUE;
  while (TRUE) {
    I64 ch,sc;
    if (show) {
      SlidesRender(FALSE);
      show=FALSE;
    }
    ch=GetKey(&sc,FALSE,TRUE);
    if (!ch) switch (sc.u8[0]) {
      case SC_CURSOR_UP:
	if (sld_cur>0) {
	  sld_cur--;
	  show=TRUE;
	}
	break;
      case SC_CURSOR_DOWN:
	if (sld_cur<sld_cnt-1) {
	  sld_cur++;
	  show=TRUE;
	}
	break;
      case SC_F5:
	SlidesPresent;
	show=TRUE;
	break;
    } else switch (ch) {
      case '\n':
      case '\r':
	//Edit the deck as plain text, then reload.
	full=OffPath("Slides.SL");
	try
	  Plain(full);
	catch
	  PutExcept;
	Free(full);
	SlidesLoad;
	if (!sld_cnt) {
	  sld_cnt=1;
	  sld_title[0]=StrNew("EMPTY PRESENTATION");
	}
	if (sld_cur>=sld_cnt)
	  sld_cur=sld_cnt-1;
	show=TRUE;
	break;
      case 'p':
      case 'P':
	SlidesPresent;
	show=TRUE;
	break;
      case CH_ESC:
      case CH_SHIFT_ESC:
	SlidesFree;
	return;
    }
  }
}

//--------------------------------------------------------------------
//[5] Calculator.

U0 CalcRun()
{
  U8 *st,buf[64];
  F64 v;
  Bool ok;
  DocClear(off_doc);
  DocPrint(off_doc,"$$TX+CX,\"CALCULATOR -- EMPTY LINE QUITS\"$$\n\n");
  while (TRUE) {
    DocPrint(off_doc,"\n  > ");
    OffShowDoc;
    st=GetStr("CALC> ","",0);
    if (!st || !*st) {
      Free(st);
      break;
    }
    v=OffEval(st,&ok,NULL);
    if (ok)
      OffNumToStr(v,buf);
    if (ok)
      DocPrint(off_doc,"  = %s\n",buf);
    else
      DocPrint(off_doc,"  = ERR\n");
    Free(st);
    if (off_doc->line>80) {
      DocClear(off_doc);
      DocPrint(off_doc,"$$TX+CX,\"CALCULATOR -- EMPTY LINE QUITS\"$$\n\n");
    }
  }
}

//--------------------------------------------------------------------
//Launcher.

U0 OffSuiteMenu()
{
  I64 sel;
  Bool show;
  sel=0;
  show=TRUE;
  while (TRUE) {
    I64 ch,sc;
    if (show) {
      DocClear(off_doc);
      DocPrint(off_doc,"$$TX+CX,\"$$FG,LTCYAN$$HOLY OFFICE$$FG$$\"$$\n\n");
      DocPrint(off_doc,"  [1] WRITER ....... WORD PROCESSOR (DOLDOC .DD)\n");
      DocPrint(off_doc,"  [2] NOTES ........ PLAIN TEXT EDITOR (.TXT)\n");
      DocPrint(off_doc,"  [3] SPREADSHEET .. FORMULAS, REFS, RANGES\n");
      DocPrint(off_doc,"  [4] PRESENTATION . SLIDE SHOWS\n");
      DocPrint(off_doc,"  [5] CALCULATOR ... EXPRESSIONS\n");
      DocPrint(off_doc,"  [X] EXIT\n");
      DocPrint(off_doc,"\n");
      if (sel==0)
	DocPrint(off_doc,"$$BG,LTGRAY$$$$FG,BLACK$$> %s$$FG$$$$BG$$\n",
	      "UP/DOWN + ENTER TO CHOOSE");
      OffShowDoc;
      show=FALSE;
    }
    ch=GetKey(&sc,FALSE,TRUE);
    if (!ch) switch (sc.u8[0]) {
      case SC_CURSOR_UP:
	if (sel>0) {
	  sel--;
	  show=TRUE;
	}
	break;
      case SC_CURSOR_DOWN:
	if (sel<4) {
	  sel++;
	  show=TRUE;
	}
	break;
    } else switch (ch) {
      case '1': OffWriter; show=TRUE; break;
      case '2': OffNotes; show=TRUE; break;
      case '3': SheetRun; show=TRUE; break;
      case '4': SlidesRun; show=TRUE; break;
      case '5': CalcRun; show=TRUE; break;
      case 'x':
      case 'X':
      case CH_ESC:
      case CH_SHIFT_ESC:
	return;
    }
  }
}

U0 OffSuiteMain()
{
  CDoc *old_put_doc,*old_display_doc;
  SettingsPush;
  WinMax;
  off_doc=DocNew;
  old_put_doc=Fs->put_doc;
  old_display_doc=Fs->display_doc;
  OffSuiteMenu;
  Fs->put_doc=old_put_doc;
  Fs->display_doc=old_display_doc;
  DocDel(off_doc);
  SettingsPop;
}

OffSuiteMain;