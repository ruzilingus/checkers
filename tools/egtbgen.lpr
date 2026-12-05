program egtbgen;

{ Строит эндшпильную базу (Endgame.pas) — все позиции до 4 фигур — и пишет её в файл.
  Ходы делает генератор движка (Engine.pas), так что правила у базы и у игры одни.

  Порядок: составы с меньшим числом фигур раньше (туда ведут взятия), при том же числе фигур —
  с меньшим числом шашек (туда ведёт превращение). Состав (A, B) решается вместе с (B, A): ход
  из позиции (A, B) ведёт в позицию с ходом соперника, а это (B, A) после поворота доски.
  Внутри пары — проходы n = 0, 1, 2, …: на проходе 0 проигрыш получают позиции без ходов, на
  проходе n позиция получает значение n, если n нечётно и есть ход в позицию со значением n - 1
  (проигрыш соперника), или n чётно, все ходы ведут в выигрыши соперника и самый долгий из
  них — n - 1. Что не получило значения, когда проходы перестали что-то менять, — ничья.

  Запуск: egtbgen <файл базы>        — построить: <файл> и сжатый <файл>.z для ресурса;
          egtbgen check <файл базы>  — проверить готовую на один ход (CheckAll).
  Сборка (из корня проекта): fpc -Mdelphi -O2 -Fu. -FUlib/egtb -FElib/egtb -B tools/egtbgen.lpr }

{$mode delphi}{$H+}
{$Q-}{$R-}

uses
  SysUtils, Classes, Math, zstream, Engine, Endgame;

var
  Binom: array[0..32, 0..EgMaxPieces] of Integer;
  KI, KJ: array[0..31] of Integer;  // номер тёмного поля → вертикаль, горизонталь

{ Набор полей по номеру R: N полей из Total, по возрастанию в S. }
procedure Unrank(R, N, Total: Integer; var S: array of Integer);
var
  t, x: Integer;
begin
  x := Total - 1;
  for t := N downto 1 do
  begin
    while Binom[x, t] > R do
      Dec(x);
    S[t - 1] := x;
    Dec(R, Binom[x, t]);
    Dec(x);
  end;
end;

{ Позиция ячейки Idx состава (WM, WK, BM, BK) на Board, ход белых; False — фигуры совпали. }
function Decode(WM, WK, BM, BK, Idx: Integer): Boolean;
var
  SWM, SWK, SBM, SBK: array[0..EgMaxPieces] of Integer;
  t: Integer;
  Ok: Boolean;

  procedure Put(k, v: Integer);
  begin
    if Board[KI[k], KJ[k]] <> 0 then
      Ok := False;
    Board[KI[k], KJ[k]] := v;
  end;

begin
  Unrank(Idx mod Binom[32, BK], BK, 32, SBK);
  Idx := Idx div Binom[32, BK];
  Unrank(Idx mod Binom[32, WK], WK, 32, SWK);
  Idx := Idx div Binom[32, WK];
  Unrank(Idx mod Binom[28, BM], BM, 28, SBM);
  Idx := Idx div Binom[28, BM];
  Unrank(Idx, WM, 28, SWM);
  FillChar(Board, SizeOf(Board), 0);
  Ok := True;
  for t := 0 to WM - 1 do
    Put(SWM[t], 1);
  for t := 0 to BM - 1 do
    Put(SBM[t] + 4, 2);
  for t := 0 to WK - 1 do
    Put(SWK[t], 11);
  for t := 0 to BK - 1 do
    Put(SBK[t], 12);
  Result := Ok;
end;

{ Значение позиции Board с ходом стороны Side для неё; у неё нет фигур — проигрыш (0). }
function Lookup(Side: Integer): Integer;
var
  M: array[1..2, 1..2] of QWord;  // [сторона, 1 — шашки, 2 — дамки]
  i, j, v: Integer;
begin
  FillChar(M, SizeOf(M), 0);
  for i := 1 to 8 do
    for j := 1 to 8 do
    begin
      v := Board[i, j];
      if v <> 0 then
        M[v mod 10, v div 10 + 1] := M[v mod 10, v div 10 + 1] or (QWord(1) shl ((i - 1) * 8 + (j - 1)));
    end;
  Result := EgIndex(M[1, 1], M[1, 2], M[2, 1], M[2, 2], Side);
  if Result < 0 then
    Result := 0  // ходить некем: у соперника фигуры есть всегда — он только что ходил
  else
    Result := EgData[Result];
end;

{ Значения позиций после всех ходов белых в позиции Board — для чёрных, на ходу: Vals[0..Count - 1].
  False — ходить нечем. }
function Successors(var Vals: array of Integer; out Count: Integer): Boolean;
var
  i: Integer;
  Saved: TBoard;
begin
  Saved := Board;
  CaptureMoves(1, CapCnt[1], CapList[1]);
  if CapCnt[1] > 0 then
  begin
    Count := CapCnt[1];
    for i := 1 to Count do
    begin
      ApplyCapture(1, CapList[1][i]);
      Vals[i - 1] := Lookup(2);
      Board := Saved;
    end;
  end
  else
  begin
    SimpleMoves(1, SimCnt[1], SimList[1]);
    Count := SimCnt[1];
    for i := 1 to Count do
    begin
      ApplySimple(1, SimList[1][i]);
      Vals[i - 1] := Lookup(2);
      Board := Saved;
    end;
  end;
  Result := Count > 0;
end;

{ Решает пару составов (WM, WK, BM, BK) и (BM, BK, WM, WK). }
procedure SolvePair(WM, WK, BM, BK: Integer);
var
  Sig: array[0..1, 0..3] of Integer;
  NSig, s, n, i, Count, Best, Idle, LastN, MaxExt, Idx, Base, Size: Integer;
  Vals: array[0..ListCap - 1] of Integer;
  Changed, AllWin: Boolean;
begin
  Sig[0, 0] := WM; Sig[0, 1] := WK; Sig[0, 2] := BM; Sig[0, 3] := BK;
  Sig[1, 0] := BM; Sig[1, 1] := BK; Sig[1, 2] := WM; Sig[1, 3] := WK;
  NSig := 2;
  if (WM = BM) and (WK = BK) then
    NSig := 1;
  for s := 0 to NSig - 1 do
    FillChar(EgData[EgOffset(Sig[s, 0], Sig[s, 1], Sig[s, 2], Sig[s, 3])],
      EgSize(Sig[s, 0], Sig[s, 1], Sig[s, 2], Sig[s, 3]), EgDraw);
  n := 0;
  Idle := 0;
  LastN := 0;
  MaxExt := 0;  // наибольшее значение среди ходов в уже решённые составы
  while n < EgUnused do
  begin
    Changed := False;
    for s := 0 to NSig - 1 do
    begin
      Base := EgOffset(Sig[s, 0], Sig[s, 1], Sig[s, 2], Sig[s, 3]);
      Size := EgSize(Sig[s, 0], Sig[s, 1], Sig[s, 2], Sig[s, 3]);
      for Idx := 0 to Size - 1 do
      begin
        if EgData[Base + Idx] <> EgDraw then
          Continue;
        if not Decode(Sig[s, 0], Sig[s, 1], Sig[s, 2], Sig[s, 3], Idx) then
        begin
          EgData[Base + Idx] := EgUnused;
          Continue;
        end;
        if not Successors(Vals, Count) then
        begin
          EgData[Base + Idx] := 0;  // ходить нечем — проигрыш
          Changed := True;
          Continue;
        end;
        if n = 0 then
        begin
          for i := 0 to Count - 1 do
            if (Vals[i] < EgUnused) and (Vals[i] > MaxExt) then
              MaxExt := Vals[i];
        end
        else if Odd(n) then
        begin
          for i := 0 to Count - 1 do
            if Vals[i] = n - 1 then
            begin
              EgData[Base + Idx] := n;
              Changed := True;
              Break;
            end;
        end
        else
        begin
          AllWin := True;
          Best := -1;
          for i := 0 to Count - 1 do
          begin
            if (Vals[i] >= EgUnused) or not Odd(Vals[i]) then
            begin
              AllWin := False;
              Break;
            end;
            if Vals[i] > Best then
              Best := Vals[i];
          end;
          if AllWin and (Best = n - 1) then
          begin
            EgData[Base + Idx] := n;
            Changed := True;
          end;
        end;
      end;
    end;
    if Changed then
    begin
      Idle := 0;
      LastN := n;
    end
    else
      Inc(Idle);
    // дальше проходы ничего не дадут: два пустых подряд и выше всех известных значений
    if (Idle >= 2) and (n > MaxExt + 1) and (n > LastN + 1) then
      Break;
    Inc(n);
  end;
end;

{ Проверка готовой базы на один ход: значение каждой позиции пересчитывается по значениям после
  её ходов (ходить нечем — 0; есть ход в проигрыш соперника — на 1 больше самого быстрого; все
  ходы в выигрыши соперника — на 1 больше самого долгого; иначе ничья). Не зависит от проходов
  SolvePair: ловит и долгие выигрыши, которые перебор сверки (verify/egtbcheck) не достаёт.
  Возвращает число расхождений. }
function CheckAll: Integer;
var
  WM, WK, BM, BK, Idx, Base, Count, i, Expect, MinLoss, MaxWin: Integer;
  Vals: array[0..ListCap - 1] of Integer;
  AnyDraw: Boolean;
begin
  Result := 0;
  for WM := 0 to 3 do
    for WK := 0 to 3 do
      for BM := 0 to 3 do
        for BK := 0 to 3 do
        begin
          if (WM + WK + BM + BK > EgMaxPieces) or (WM + WK = 0) or (BM + BK = 0) then
            Continue;
          Base := EgOffset(WM, WK, BM, BK);
          for Idx := 0 to EgSize(WM, WK, BM, BK) - 1 do
          begin
            if not Decode(WM, WK, BM, BK, Idx) then
            begin
              if EgData[Base + Idx] <> EgUnused then
                Inc(Result);
              Continue;
            end;
            if not Successors(Vals, Count) then
              Expect := 0
            else
            begin
              MinLoss := MaxInt;
              MaxWin := -1;
              AnyDraw := False;
              for i := 0 to Count - 1 do
                if Vals[i] >= EgUnused then
                  AnyDraw := True
                else if Odd(Vals[i]) then
                  MaxWin := Max(MaxWin, Vals[i])
                else
                  MinLoss := Min(MinLoss, Vals[i]);
              if MinLoss < MaxInt then
                Expect := MinLoss + 1
              else if AnyDraw then
                Expect := EgDraw
              else
                Expect := MaxWin + 1;
            end;
            if EgData[Base + Idx] <> Expect then
            begin
              Inc(Result);
              if Result <= 10 then
                WriteLn(Format('mismatch %dm%dK v %dm%dK #%d: base %d, expected %d  %s',
                  [WM, WK, BM, BK, Idx, EgData[Base + Idx], Expect, BoardToText(Board)]));
            end;
          end;
        end;
end;

procedure Stats(WM, WK, BM, BK: Integer);
var
  i, Base, Win, Loss, Dr, Mx: Integer;
  v: Byte;
begin
  Win := 0; Loss := 0; Dr := 0; Mx := 0;
  Base := EgOffset(WM, WK, BM, BK);
  for i := Base to Base + EgSize(WM, WK, BM, BK) - 1 do
  begin
    v := EgData[i];
    if v = EgDraw then
      Inc(Dr)
    else if v < EgUnused then
    begin
      if Odd(v) then Inc(Win) else Inc(Loss);
      if v > Mx then Mx := v;
    end;
  end;
  WriteLn(Format('%dm%dK v %dm%dK: win %d, draw %d, loss %d, max %d plies', [WM, WK, BM, BK, Win, Dr, Loss, Mx]));
end;

var
  i, j, k, n, Men, WM, WK, BM, BK: Integer;
  F: TFileStream;
  Z: TCompressionStream;
  T0: TDateTime;
begin
  Poddavki := False;
  SearchIdle := nil;
  for i := 0 to 32 do
    for j := 0 to EgMaxPieces do
      if j = 0 then
        Binom[i, j] := 1
      else if i = 0 then
        Binom[i, j] := 0
      else
        Binom[i, j] := Binom[i - 1, j - 1] + Binom[i - 1, j];
  k := 0;
  for j := 1 to 8 do
    for i := 1 to 8 do
      if (i + j) mod 2 = 0 then
      begin
        KI[k] := i;
        KJ[k] := j;
        Inc(k);
      end;
  if ParamStr(1) = 'check' then
  begin
    if not EgLoadFile(ParamStr(2)) then
    begin
      WriteLn('no base ', ParamStr(2));
      Halt(2);
    end;
    n := CheckAll;
    WriteLn('positions ', EgTotal, ', mismatches: ', n);
    if n > 0 then
      Halt(1);
    Exit;
  end;
  SetLength(EgData, EgTotal);
  T0 := Now;
  for n := 2 to EgMaxPieces do
    for Men := 0 to n do
      for WM := 0 to 3 do
        for WK := 0 to 3 do
          for BM := 0 to 3 do
            for BK := 0 to 3 do
            begin
              if (WM + WK + BM + BK <> n) or (WM + BM <> Men) or (WM + WK = 0) or (BM + BK = 0) then
                Continue;
              if (WM > BM) or ((WM = BM) and (WK > BK)) then
                Continue;  // пара решается один раз
              SolvePair(WM, WK, BM, BK);
              Stats(WM, WK, BM, BK);
              if (WM <> BM) or (WK <> BK) then
                Stats(BM, BK, WM, WK);
              WriteLn('  ', FormatDateTime('nn:ss', Now - T0));
            end;
  F := TFileStream.Create(ParamStr(1), fmCreate);
  try
    F.WriteBuffer(EgData[0], Length(EgData));
  finally
    F.Free;
  end;
  WriteLn('written ', ParamStr(1), ', ', Length(EgData), ' bytes');
  // сжатый файл для ресурса программы (egtb.rc → egtb.res): ячейки, где фигуры совпали,
  // заполнены предыдущим значением — так база сжимается лучше, а читать их некому
  for i := 1 to Length(EgData) - 1 do
    if EgData[i] = EgUnused then
      EgData[i] := EgData[i - 1];
  F := TFileStream.Create(ChangeFileExt(ParamStr(1), '.z'), fmCreate);
  try
    Z := TCompressionStream.Create(clMax, F);
    try
      Z.WriteBuffer(EgData[0], Length(EgData));
    finally
      Z.Free;
    end;
    WriteLn('written ', ChangeFileExt(ParamStr(1), '.z'), ', ', F.Size, ' bytes');
  finally
    F.Free;
  end;
end.
