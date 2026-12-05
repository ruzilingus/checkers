unit Endgame;

{ Эндшпильная база обычной игры (в поддавках не используется): все позиции до 4 фигур.
  Значение позиции — байт: число полуходов до конца партии при лучшей игре обеих сторон, со
  стороны того, кто ходит; нечётное — он выигрывает, чётное — проигрывает (0 — ходить нечем),
  EgDraw — ничья. Правила ничьей окна (повторение, 15 ходов дамками) база не учитывает.

  Хранятся только позиции с ходом белых: позиция с ходом чёрных — та же, повёрнутая на 180° со
  сменой цветов. Составы фигур (белые шашки, белые дамки, чёрные шашки, чёрные дамки) идут
  подряд, внутри состава номер позиции такой: поля фигур одного вида по возрастанию
  s1 < s2 < … дают номер C(s1, 1) + C(s2, 2) + … (система сочетаний), четыре номера — разряды
  одного числа. Поле — номер тёмного поля 0..31 по горизонталям снизу, в горизонтали слева
  направо, как в BoardToText; шашки белых стоят на полях 0..27, чёрных — на 4..31 (номер
  считается от 4). Ячейки, где фигуры разных видов совпали, не используются. Базу строит
  tools/egtbgen.lpr. }

{$mode delphi}

interface

const
  EgMaxPieces = 4;
  EgDraw = 255;
  EgUnused = 254;  // ячейка, где фигуры совпали

var
  { Все составы подряд; пусто — базы нет. }
  EgData: array of Byte;

{ Число ячеек состава и его начало в EgData. }
function EgSize(WM, WK, BM, BK: Integer): Integer;
function EgOffset(WM, WK, BM, BK: Integer): Integer;
{ Число ячеек всей базы. }
function EgTotal: Integer;

{ Номер позиции в EgData. Маски фигур — как у движка (бит (X - 1) * 8 + (Y - 1)), ходит
  сторона Side. -1 — фигур больше EgMaxPieces, у одной из сторон их нет или шашка стоит на поле
  своего превращения (в игре так не бывает). }
function EgIndex(Men1, Kings1, Men2, Kings2: QWord; Side: Integer): Integer;

{ Значение позиции из базы; -1 — позиции в базе нет или база не загружена. }
function EgValue(Men1, Kings1, Men2, Kings2: QWord; Side: Integer): Integer;

{ Загружает базу из файла; False — файла нет или он другого размера. }
function EgLoadFile(const FileName: string): Boolean;

implementation

uses
  SysUtils, Classes;

var
  Binom: array[0..32, 0..EgMaxPieces] of Integer;
  BitK: array[0..63] of Integer;  // бит маски → номер тёмного поля
  Offsets: array[0..3, 0..3, 0..3, 0..3] of Integer;
  Total: Integer;

function EgSize(WM, WK, BM, BK: Integer): Integer;
begin
  Result := Binom[28, WM] * Binom[28, BM] * Binom[32, WK] * Binom[32, BK];
end;

function EgOffset(WM, WK, BM, BK: Integer): Integer;
begin
  Result := Offsets[WM, WK, BM, BK];
end;

function EgTotal: Integer;
begin
  Result := Total;
end;

{ Поля маски M по возрастанию номера (Flip — номер поля 31 - k, минус Shift) в S; число полей. }
function Squares(M: QWord; Flip: Boolean; Shift: Integer; var S: array of Integer): Integer;
var
  k, t: Integer;
begin
  Result := 0;
  while M <> 0 do
  begin
    k := BitK[BsfQWord(M)];
    M := M and (M - 1);
    if Flip then
      k := 31 - k;
    Dec(k, Shift);
    // вставка по возрастанию: полей не больше трёх
    t := Result;
    while (t > 0) and (S[t - 1] > k) do
    begin
      S[t] := S[t - 1];
      Dec(t);
    end;
    S[t] := k;
    Inc(Result);
  end;
end;

{ Номер набора полей S[0] < S[1] < … < S[N - 1]. }
function Rank(const S: array of Integer; N: Integer): Integer;
var
  t: Integer;
begin
  Result := 0;
  for t := 0 to N - 1 do
    Inc(Result, Binom[S[t], t + 1]);
end;

function EgIndex(Men1, Kings1, Men2, Kings2: QWord; Side: Integer): Integer;
var
  OwnMen, OwnKings, OppMen, OppKings, All: QWord;
  SWM, SWK, SBM, SBK: array[0..EgMaxPieces] of Integer;
  WM, WK, BM, BK, n: Integer;
  Flip: Boolean;
begin
  All := Men1 or Kings1 or Men2 or Kings2;
  n := 0;
  while (All <> 0) and (n < EgMaxPieces) do
  begin
    All := All and (All - 1);
    Inc(n);
  end;
  if All <> 0 then
    Exit(-1);
  Flip := Side = 2;
  if Flip then
  begin
    OwnMen := Men2; OwnKings := Kings2; OppMen := Men1; OppKings := Kings1;
  end
  else
  begin
    OwnMen := Men1; OwnKings := Kings1; OppMen := Men2; OppKings := Kings2;
  end;
  if (OwnMen or OwnKings = 0) or (OppMen or OppKings = 0) then
    Exit(-1);
  WM := Squares(OwnMen, Flip, 0, SWM);
  WK := Squares(OwnKings, Flip, 0, SWK);
  BM := Squares(OppMen, Flip, 4, SBM);
  BK := Squares(OppKings, Flip, 0, SBK);
  // шашка на поле своего превращения в игре не стоит — такой позиции в базе нет
  if ((WM > 0) and (SWM[WM - 1] > 27)) or ((BM > 0) and (SBM[0] < 0)) then
    Exit(-1);
  Result := Offsets[WM, WK, BM, BK]
    + ((Rank(SWM, WM) * Binom[28, BM] + Rank(SBM, BM)) * Binom[32, WK] + Rank(SWK, WK)) * Binom[32, BK]
    + Rank(SBK, BK);
end;

function EgValue(Men1, Kings1, Men2, Kings2: QWord; Side: Integer): Integer;
begin
  if Length(EgData) = 0 then
    Exit(-1);
  Result := EgIndex(Men1, Kings1, Men2, Kings2, Side);
  if Result >= 0 then
    Result := EgData[Result];
end;

function EgLoadFile(const FileName: string): Boolean;
var
  F: TFileStream;
begin
  Result := False;
  if not FileExists(FileName) then
    Exit;
  F := TFileStream.Create(FileName, fmOpenRead or fmShareDenyWrite);
  try
    if F.Size <> Total then
      Exit;
    SetLength(EgData, Total);
    F.ReadBuffer(EgData[0], Total);
    Result := True;
  finally
    F.Free;
  end;
end;

procedure Init;
var
  i, j, x, y, WM, WK, BM, BK: Integer;
begin
  for i := 0 to 32 do
    for j := 0 to EgMaxPieces do
      if j = 0 then
        Binom[i, j] := 1
      else if i = 0 then
        Binom[i, j] := 0
      else
        Binom[i, j] := Binom[i - 1, j - 1] + Binom[i - 1, j];
  for i := 0 to 63 do
  begin
    x := i shr 3 + 1;
    y := i and 7 + 1;
    BitK[i] := (y - 1) * 4 + (x - 1) div 2;
  end;
  // составы — в том же порядке, в каком их пишет генератор
  Total := 0;
  for WM := 0 to 3 do
    for WK := 0 to 3 do
      for BM := 0 to 3 do
        for BK := 0 to 3 do
        begin
          Offsets[WM, WK, BM, BK] := Total;
          if (WM + WK + BM + BK <= EgMaxPieces) and (WM + WK > 0) and (BM + BK > 0) then
            Inc(Total, EgSize(WM, WK, BM, BK));
        end;
end;

initialization
  Init;

end.
