unit Engine;

{ Движок шашек: доска, генерация ходов, оценка и перебор. Без зависимостей от форм, чтобы
  его можно было проверять отдельно от окна.

  Доска — TBoard[вертикаль, горизонталь], обе от 1 до 8, поле a1 = [1, 1].
  Значения клеток: 0 — пусто, 1 — белая шашка, 11 — белая дамка, 2 — чёрная шашка,
  12 — чёрная дамка. Стороны: 1 — белые, 2 — чёрные.

  Уровень N — это перебор на N полных ходов (ход стороны и ответ соперника), то есть 2N
  полуходов: альфа-бета с таблицей транспозиций и доигрыванием взятий в листьях. Оценка —
  материал с бонусом за продвижение, подвижность, охрану тыла и центр.

  Версия, которая играет ход в ход как программа 2003 года (полный перебор вместе с двумя
  её ошибками), — в git под меткой original-2003. }

{$mode delphi}{$H+}
{$Q-}{$R-}

interface

uses
  Windows, Math;

const
  MaxDepth = 10;   // уровней перебора
  MaxJumps = 12;   // прыжков в одном взятии
  Inf = 666666666;
  { Оценки дальше MateBound от нуля — выигрыш или проигрыш: Inf минус расстояние до конца партии
    в полуходах от корня. }
  MateBound = Inf - 1000;
  { Ходов в одном списке, с большим запасом: взятия сначала записываются все, включая
    неполные серии дамки, и только потом лишние выбрасываются. }
  ListCap = 400;

type
  TBoard = array[1..8, 1..8] of Integer;

  TSq = record
    X, Y: Integer;
  end;

  { Простой ход: откуда и куда. }
  TSimpleMove = record
    FX, FY, TX, TY: Integer;
  end;

  { Взятие целиком: Path[0] — исходное поле, Path[k] и Caps[k] — приземление и побитая
    фигура k-го прыжка. }
  TMove = record
    Len: Integer;
    Path: array[0..MaxJumps] of TSq;
    Caps: array[0..MaxJumps] of TSq;
  end;
  TMoveList = array[1..ListCap] of TMove;
  TSimpleList = array[1..ListCap] of TSimpleMove;
  TIntList = array[1..ListCap] of Integer;
  PMoveList = ^TMoveList;
  PSimpleList = ^TSimpleList;
  PIntList = ^TIntList;

var
  Board: TBoard;

  Closing: Boolean;     // окно закрывается: перебор прерывается
  StopSearch: Boolean;  // запрошена остановка перебора
  Poddavki: Boolean;    // игра в поддавки
  { Уровни по умолчанию. }
  WhiteLevel: Integer = 7;
  BlackLevel: Integer = 7;

  { Списки ходов по номеру стороны. Ходы стороны, которая ходит сейчас (игрока или после
    перебора — компьютера): число взятий и простых ходов, сами ходы; оценки ходов корня
    последнего перебора — в RootValues, на тех же местах, что ходы в списке. }
  CapCnt, SimCnt: array[1..2] of Integer;
  CapList: array[1..2] of TMoveList;
  SimList: array[1..2] of TSimpleList;
  RootValues: array[1..2] of TIntList;

  { Датчик случайных чисел Delphi 5: тот же ряд, что в программе 2003 года. }
  DRandSeed: LongWord;
  FixedSeed: Boolean;  // без Randomize: ряд случайных чисел с нуля, партии повторяются

  { Вызывается раз в IdleEvery узлов перебора: окно обрабатывает сообщения. }
  SearchIdle: procedure;

procedure DRandomize;
function DRandom(Range: Integer): Integer;
function PromoRow(Side: Integer): Integer; inline;
function Level(Side: Integer): Integer;
procedure CopyBoard(out Dst: TBoard; const Src: TBoard);
function BoardsEqual(const A, B: TBoard): Boolean;
procedure InitBoard(out B: TBoard);
procedure NewBoard;
function BoardToText(const B: TBoard): string;
procedure TextToBoard(const S: string; out B: TBoard);
procedure SideScores(const Bd: TBoard; out W, B: Integer);
function Eval(Side: Integer): Integer;
procedure CaptureMoves(Side: Integer; var Count: Integer; var List: TMoveList);
procedure SimpleMoves(Side: Integer; var Count: Integer; var List: TSimpleList);
procedure ApplyCapture(Side: Integer; const M: TMove);
procedure ApplySimple(Side: Integer; const M: TSimpleMove); inline;
procedure UndoSimple(const M: TSimpleMove; Piece: Integer); inline;
function Search(Side, Depth: Integer): Integer;
function FullSearch(Side, Depth: Integer): Integer;
function PickRootMove(Side, Count, Best: Integer): Integer;
function RootCount(Side, Depth: Integer): Integer;

implementation

uses
  Endgame;

var
  { Ходы узлов перебора: [сторона, глубина]. }
  CapCntD, SimCntD: array[1..2, 1..MaxDepth] of Integer;
  CapListD: array[1..2, 1..MaxDepth] of TMoveList;
  SimListD: array[1..2, 1..MaxDepth] of TSimpleList;

procedure DRandomize;
var
  T: TSystemTime;
begin
  GetLocalTime(T);
  DRandSeed := ((T.wHour * 60 + T.wMinute) * 60 + T.wSecond) * 1000 + T.wMilliseconds;
end;

function DRandom(Range: Integer): Integer;
begin
  DRandSeed := DRandSeed * $08088405 + 1;
  Result := Integer((UInt64(DRandSeed) * LongWord(Range)) shr 32);
end;

{ ---------- Доска ---------- }

function PromoRow(Side: Integer): Integer;
begin
  if Side = 1 then
    Result := 8
  else
    Result := 1;
end;

function Level(Side: Integer): Integer;
begin
  if Side = 1 then
    Result := WhiteLevel
  else
    Result := BlackLevel;
end;

{ Копирует доску целиком: одно присваивание быстрее обхода тёмных полей, а светлые поля
  всегда пусты. }
procedure CopyBoard(out Dst: TBoard; const Src: TBoard);
begin
  Dst := Src;
end;

function BoardsEqual(const A, B: TBoard): Boolean;
var
  i, j: Integer;
begin
  Result := True;
  i := 1;
  while (i < 9) and Result do
  begin
    j := 1;
    while (j < 9) and Result do
    begin
      if A[i, j] <> B[i, j] then
        Result := False;
      Inc(j);
    end;
    Inc(i);
  end;
end;

procedure InitBoard(out B: TBoard);
var
  i, j: Integer;
begin
  for i := 1 to 8 do
    for j := 1 to 8 do
      B[i, j] := 0;
  for i := 1 to 8 do
    for j := 1 to 3 do
      if (i + j) mod 2 = 0 then
        B[i, j] := 1;
  for i := 1 to 8 do
    for j := 6 to 8 do
      if (i + j) mod 2 = 0 then
        B[i, j] := 2;
end;

procedure NewBoard;
var
  B: TBoard;
begin
  InitBoard(B);
  Board := B;
end;

const
  { Буквы клеток в позиции строкой: 0 — '.', 1 — 'w', 2 — 'b', 11 — 'W', 12 — 'B'. }
  CellChar: array[0..12] of Char = ('.', 'w', 'b', '?', '?', '?', '?', '?', '?', '?', '?',
    'W', 'B');

{ Позиция строкой: 32 символа .wbWB — горизонтали 1..8, в каждой тёмные поля слева направо.
  Так позицию пишет журнал окна (/log) и читает игрок матча (verify/player). }
function BoardToText(const B: TBoard): string;
var
  i, j: Integer;
begin
  Result := '';
  for j := 1 to 8 do
    for i := 1 to 8 do
      if (i + j) mod 2 = 0 then
        Result := Result + CellChar[B[i, j]];
end;

{ Позиция из строки BoardToText; другие буквы — пустые поля. }
procedure TextToBoard(const S: string; out B: TBoard);
var
  i, j, k: Integer;
begin
  k := 1;
  for j := 1 to 8 do
    for i := 1 to 8 do
    begin
      B[i, j] := 0;
      if (i + j) mod 2 = 0 then
      begin
        case S[k] of
          'w': B[i, j] := 1;
          'b': B[i, j] := 2;
          'W': B[i, j] := 11;
          'B': B[i, j] := 12;
        end;
        Inc(k);
      end;
    end;
end;

type
  { Где стоят фигуры: [сторона], бит (X - 1) * 8 + (Y - 1) — поле (X, Y), по порядку битов —
    тот же порядок полей, что у обхода доски по вертикалям. }
  TMasks = record
    Men, Kings: array[1..2] of QWord;
  end;

var
  { Маски позиции Board. Внутри перебора генерация ходов и оценка (процедуры с окончанием M)
    обходят по ним только фигуры, а не все 32 тёмных поля. Маски строит корень перебора, дальше
    их ведут ход и отмена хода; публичные CaptureMoves, SimpleMoves и FullSearch строят их
    заново по доске. }
  Masks: TMasks;

{ Число единичных битов. Обычная функция, не inline: FPC 3.2.2, встроив этот цикл в другую
  inline-процедуру, на выражении-аргументе возвращает 0. PopCnt без -CpCOREI — вызов
  подпрограммы, а фигур мало, и цикл по битам быстрее. }
function BitCount(m: QWord): Integer;
begin
  Result := 0;
  while m <> 0 do
  begin
    Inc(Result);
    m := m and (m - 1);
  end;
end;

{ Бит поля (X, Y) в масках. }
function SqBit(X, Y: Integer): QWord; inline;
begin
  Result := QWord(1) shl ((X - 1) * 8 + (Y - 1));
end;

{ Маски фигур доски Bd. }
procedure MasksOf(const Bd: TBoard; out Mk: TMasks);
var
  i, j, v: Integer;
begin
  Mk := Default(TMasks);
  for i := 1 to 8 do
    for j := 1 to 8 do
    begin
      v := Bd[i, j];
      case v of
        1, 2: Mk.Men[v] := Mk.Men[v] or SqBit(i, j);
        11, 12: Mk.Kings[v - 10] := Mk.Kings[v - 10] or SqBit(i, j);
      end;
    end;
end;

{ Маски по доске Board. }
procedure BuildMasks;
begin
  MasksOf(Board, Masks);
end;

const
  { Слагаемые оценки обычной игры, не поддавков. EvBack — шашка на c1 или e1 (у чёрных d8 или
    f8): охраняет тыл, не пускает соперника в дамки. EvCenter — шашка в центре: c5, d4, e5, f4.
    EvRow — надбавка шашке на её 2..6-й горизонтали (считая от своего края), EvNear7 и
    EvNearFree7 — на 7-й, когда поле превращения впереди занято и когда свободно. EvKing — к
    цене дамки, EvKingMain — дамке на большаке (a1-h8). EvFile — шашке по её вертикали, от a до h.
    Веса подобраны SPSA по партиям движка с самим собой и проверены матчами против прежних
    (verify/match.py). }
  EvBack = 577;
  EvCenter = 324;
  EvRow: array[2..6] of Integer = (-9, -243, -121, -152, 675);
  EvNear7 = 749;
  EvNearFree7 = 3005;
  EvKing = -6844;
  EvKingMain = 684;
  EvFile: array[1..8] of Integer = (-145, -129, -31, 0, 0, -31, -129, -145);
  { Поля большака a1-h8 в масках. }
  MainDiag = QWord($8040201008040201);

{ Слагаемые оценки доски Bd с масками Mk: обходятся только шашки, дамки считаются числом битов.
  W и B — фигуры белых и чёрных: шашка 10000 + 100 за каждую горизонталь от своего края (первая —
  100), +1 за каждое свободное поле впереди, дамка 30000. PW и PB — слагаемые обычной игры. }
procedure EvalParts(const Bd: TBoard; const Mk: TMasks; out W, B, PW, PB: Integer); inline;
var
  m: QWord;
  n, i, j: Integer;
begin
  W := 30000 * BitCount(Mk.Kings[1]);
  B := 30000 * BitCount(Mk.Kings[2]);
  PW := EvKing * BitCount(Mk.Kings[1]) + EvKingMain * BitCount(Mk.Kings[1] and MainDiag);
  PB := EvKing * BitCount(Mk.Kings[2]) + EvKingMain * BitCount(Mk.Kings[2] and MainDiag);
  m := Mk.Men[1];
  while m <> 0 do
  begin
    n := BsfQWord(m);
    m := m and (m - 1);
    i := n shr 3 + 1;
    j := n and 7 + 1;
    W := W + 10000 + j * 100;
    if (i > 1) and (Bd[i - 1, j + 1] = 0) then
      Inc(W);
    if (i < 8) and (Bd[i + 1, j + 1] = 0) then
      Inc(W);
    if (j = 1) and ((i = 3) or (i = 5)) then
      Inc(PW, EvBack);
    if ((j = 4) and ((i = 4) or (i = 6))) or ((j = 5) and ((i = 3) or (i = 5))) then
      Inc(PW, EvCenter);
    Inc(PW, EvFile[i]);
    if (j >= 2) and (j <= 6) then
      Inc(PW, EvRow[j])
    else if j = 7 then
    begin
      if ((i > 1) and (Bd[i - 1, 8] = 0)) or ((i < 8) and (Bd[i + 1, 8] = 0)) then
        Inc(PW, EvNearFree7)
      else
        Inc(PW, EvNear7);
    end;
  end;
  m := Mk.Men[2];
  while m <> 0 do
  begin
    n := BsfQWord(m);
    m := m and (m - 1);
    i := n shr 3 + 1;
    j := n and 7 + 1;
    B := B + 10900 - j * 100;
    if (i > 1) and (Bd[i - 1, j - 1] = 0) then
      Inc(B);
    if (i < 8) and (Bd[i + 1, j - 1] = 0) then
      Inc(B);
    if (j = 8) and ((i = 4) or (i = 6)) then
      Inc(PB, EvBack);
    if ((j = 4) and ((i = 4) or (i = 6))) or ((j = 5) and ((i = 3) or (i = 5))) then
      Inc(PB, EvCenter);
    Inc(PB, EvFile[i]);
    if (j >= 3) and (j <= 7) then
      Inc(PB, EvRow[9 - j])
    else if j = 2 then
    begin
      if ((i > 1) and (Bd[i - 1, 1] = 0)) or ((i < 8) and (Bd[i + 1, 1] = 0)) then
        Inc(PB, EvNearFree7)
      else
        Inc(PB, EvNear7);
    end;
  end;
end;

{ Оценки белых (W) и чёрных (B) позиции Bd по отдельности — для полосок перевеса в окне:
  только фигуры, в поддавках со знаком минус. }
procedure SideScores(const Bd: TBoard; out W, B: Integer);
var
  PW, PB: Integer;
  Mk: TMasks;
begin
  MasksOf(Bd, Mk);
  EvalParts(Bd, Mk, W, B, PW, PB);
  if Poddavki then
  begin
    W := -W;
    B := -B;
  end;
end;

{ Оценка позиции Board с масками Masks для Side: разность её оценки и соперника, в обычной
  игре — с охраной тыла и центром, в поддавках фигуры идут со знаком минус. Для перебора. }
function EvalM(Side: Integer): Integer;
var
  W, B, PW, PB: Integer;
begin
  EvalParts(Board, Masks, W, B, PW, PB);
  if Poddavki then
  begin
    W := -W;
    B := -B;
  end
  else
  begin
    W := W + PW;
    B := B + PB;
  end;
  if Side = 1 then
    Result := W - B
  else
    Result := B - W;
end;

{ То же, что EvalM, в позиции Board (маски строятся заново). }
function Eval(Side: Integer): Integer;
begin
  BuildMasks;
  Result := EvalM(Side);
end;

{ ---------- Генерация ходов ---------- }

const
  { Направления по диагоналям в порядке, в котором серии взятий попадают в список:
    влево-вниз, вправо-вверх, влево-вверх, вправо-вниз. Влево поля приземления дамки
    перебираются от дальнего к ближнему, вправо — от ближнего к дальнему. От порядка зависят
    номера ходов, а значит, и случайный выбор среди равных. }
  DirX: array[1..4] of Integer = (-1, 1, -1, 1);
  DirY: array[1..4] of Integer = (-1, 1, 1, -1);

var
  { Генератор взятий на время одного вызова CaptureMoves: свои и чужие фигуры, горизонталь
    превращения, список для серий и текущая серия (поля и побитые фигуры). }
  GenMan, GenKing, GenEMan, GenEKing, GenPromo: Integer;
  GenCount: PInteger;
  GenList: PMoveList;
  GenPath, GenCaps: array[0..MaxJumps] of TSq;

{ Дописывает в список текущую серию из N прыжков. }
procedure AddSeries(N: Integer);
var
  t: Integer;
  M: ^TMove;
begin
  Inc(GenCount^);
  M := @GenList^[GenCount^];
  M^.Len := N;
  M^.Path[0] := GenPath[0];
  for t := 1 to N do
  begin
    M^.Path[t] := GenPath[t];
    M^.Caps[t] := GenCaps[t];
  end;
end;

function JumpsFrom(X, Y, Len: Integer): Boolean; forward;

{ Прыжок (Len + 1)-й в серии: фигура с (X, Y) бьёт (CX, CY) и встаёт на (i, j); затем
  продолжения серии. Побитая фигура на это время помечается своей шашкой: её нельзя бить
  второй раз и через неё нельзя перепрыгнуть. }
procedure Jump(X, Y, i, j, CX, CY, Len: Integer);
var
  Piece, Captured: Integer;
begin
  Piece := Board[X, Y];
  Captured := Board[CX, CY];
  if j = GenPromo then
    Board[i, j] := GenKing
  else
    Board[i, j] := Piece;
  Board[X, Y] := 0;
  Board[CX, CY] := GenMan;
  GenPath[Len + 1].X := i;
  GenPath[Len + 1].Y := j;
  GenCaps[Len + 1].X := CX;
  GenCaps[Len + 1].Y := CY;
  if not JumpsFrom(i, j, Len + 1) then
    AddSeries(Len + 1);
  Board[X, Y] := Piece;
  Board[CX, CY] := Captured;
  Board[i, j] := 0;
end;

{ Все продолжения серии с поля (X, Y) после Len прыжков; серия, которую продолжить нельзя,
  дописывается в список. Шашка бьёт соседнюю фигуру соперника через одно поле; дамка — первую
  фигуру на диагонали, если это не своя, на любое свободное поле за ней. False — бить с поля
  нечего. }
function JumpsFrom(X, Y, Len: Integer): Boolean;
var
  d, dx, dy, i, j, CX, CY, n, k, v: Integer;
  LX, LY: array[1..7] of Integer;
begin
  Result := False;
  if Board[X, Y] = GenMan then
    for d := 1 to 4 do
    begin
      i := X + 2 * DirX[d];
      j := Y + 2 * DirY[d];
      if (i < 1) or (i > 8) or (j < 1) or (j > 8) or (Board[i, j] <> 0) then
        Continue;
      v := Board[X + DirX[d], Y + DirY[d]];
      if (v = GenEMan) or (v = GenEKing) then
      begin
        Result := True;
        Jump(X, Y, i, j, X + DirX[d], Y + DirY[d], Len);
      end;
    end
  else
    for d := 1 to 4 do
    begin
      dx := DirX[d];
      dy := DirY[d];
      i := X + dx;
      j := Y + dy;
      while (i >= 1) and (i <= 8) and (j >= 1) and (j <= 8) and (Board[i, j] = 0) do
      begin
        Inc(i, dx);
        Inc(j, dy);
      end;
      if (i < 1) or (i > 8) or (j < 1) or (j > 8) then
        Continue;
      v := Board[i, j];
      if (v = GenMan) or (v = GenKing) then
        Continue;
      CX := i;
      CY := j;
      n := 0;
      Inc(i, dx);
      Inc(j, dy);
      while (i >= 1) and (i <= 8) and (j >= 1) and (j <= 8) and (Board[i, j] = 0) do
      begin
        Inc(n);
        LX[n] := i;
        LY[n] := j;
        Inc(i, dx);
        Inc(j, dy);
      end;
      if n > 0 then
        Result := True;
      if dx < 0 then
        for k := n downto 1 do
          Jump(X, Y, LX[k], LY[k], CX, CY, Len)
      else
        for k := 1 to n do
          Jump(X, Y, LX[k], LY[k], CX, CY, Len);
    end;
end;

{ Все взятия стороны. Бить обязательно до конца: серия, которая совпадает с началом более
  длинной (те же поля и те же побитые), выбрасывается. }
procedure CaptureMovesM(Side: Integer; var Count: Integer; var List: TMoveList);
var
  i, j, k, s, a, b, n: Integer;
  Same: Boolean;
  m: QWord;
begin
  Count := 0;
  GenMan := Side;
  GenKing := Side + 10;
  GenEMan := 3 - Side;
  GenEKing := 13 - Side;
  GenPromo := PromoRow(Side);
  GenCount := @Count;
  GenList := @List;
  m := Masks.Men[Side] or Masks.Kings[Side];
  while m <> 0 do
  begin
    n := BsfQWord(m);
    m := m and (m - 1);
    i := n shr 3 + 1;
    j := n and 7 + 1;
    GenPath[0].X := i;
    GenPath[0].Y := j;
    JumpsFrom(i, j, 0);
  end;
  for a := 1 to Count do
    for b := 1 to Count do
      if List[a].Len < List[b].Len then
      begin
        s := 1;
        Same := True;
        while (s <= List[a].Len) and Same do
        begin
          if (List[a].Path[s - 1].X <> List[b].Path[s - 1].X)
            or (List[a].Path[s - 1].Y <> List[b].Path[s - 1].Y)
            or (List[a].Caps[s].X <> List[b].Caps[s].X)
            or (List[a].Caps[s].Y <> List[b].Caps[s].Y) then
            Same := False;
          Inc(s);
        end;
        if Same then
          List[a].Path[0].X := -1;
      end;
  a := 1;
  while a <= Count do
    if List[a].Path[0].X = -1 then
    begin
      for k := a to Count - 1 do
        List[k] := List[k + 1];
      Dec(Count);
    end
    else
      Inc(a);
end;

{ Все взятия стороны в позиции Board (маски строятся заново). }
procedure CaptureMoves(Side: Integer; var Count: Integer; var List: TMoveList);
begin
  BuildMasks;
  CaptureMovesM(Side, Count, List);
end;

{ Все простые ходы стороны: сначала шашки, затем дамки; фигуры — по вертикалям от a к h, в
  вертикали — от первой горизонтали к восьмой. Шашка ходит сначала влево, потом вправо; дамка —
  на поля диагонали, параллельной a1–h8, слева направо, затем диагонали, параллельной a8–h1, так
  же. От порядка зависят номера ходов, а значит, и случайный выбор среди равных. }
procedure SimpleMovesM(Side: Integer; var Count: Integer; var List: TSimpleList);
var
  i, j, dy, n: Integer;
  m: QWord;

  procedure Add(FX, FY, TX, TY: Integer);
  begin
    Inc(Count);
    List[Count].FX := FX;
    List[Count].FY := FY;
    List[Count].TX := TX;
    List[Count].TY := TY;
  end;

  { Ходы дамки с (X, Y) по диагонали с наклоном DY (1 — как a1–h8, -1 — как a8–h1) слева
    направо: левее дамки — от дальнего поля к ближнему, правее — от ближнего к дальнему. Луч
    кончается перед первым занятым полем. }
  procedure KingDiagonal(X, Y, DY: Integer);
  var
    n, t: Integer;
  begin
    n := 0;
    while (X - n > 1) and (Y - DY * (n + 1) >= 1) and (Y - DY * (n + 1) <= 8) and
      (Board[X - n - 1, Y - DY * (n + 1)] = 0) do
      Inc(n);
    for t := n downto 1 do
      Add(X, Y, X - t, Y - DY * t);
    t := 1;
    while (X + t <= 8) and (Y + DY * t >= 1) and (Y + DY * t <= 8) and
      (Board[X + t, Y + DY * t] = 0) do
    begin
      Add(X, Y, X + t, Y + DY * t);
      Inc(t);
    end;
  end;

begin
  Count := 0;
  if Side = 1 then
    dy := 1
  else
    dy := -1;
  m := Masks.Men[Side];
  while m <> 0 do
  begin
    n := BsfQWord(m);
    m := m and (m - 1);
    i := n shr 3 + 1;
    j := n and 7 + 1;
    if (i > 1) and (Board[i - 1, j + dy] = 0) then
      Add(i, j, i - 1, j + dy);
    if (i < 8) and (Board[i + 1, j + dy] = 0) then
      Add(i, j, i + 1, j + dy);
  end;
  m := Masks.Kings[Side];
  while m <> 0 do
  begin
    n := BsfQWord(m);
    m := m and (m - 1);
    i := n shr 3 + 1;
    j := n and 7 + 1;
    KingDiagonal(i, j, 1);
    KingDiagonal(i, j, -1);
  end;
end;

{ Все простые ходы стороны в позиции Board (маски строятся заново). }
procedure SimpleMoves(Side: Integer; var Count: Integer; var List: TSimpleList);
begin
  BuildMasks;
  SimpleMovesM(Side, Count, List);
end;

{ Делает взятие M стороны Side: фигура переходит с Path[0] на Path[Len] (поля могут совпасть —
  серия вернулась на исходное поле), побитые снимаются. Шашка, которая хоть раз приземлилась на
  горизонтали превращения, в конце хода — дамка: по правилам она превращается посреди серии и
  дальше бьёт как дамка (так серии строит Jump). }
procedure ApplyCapture(Side: Integer; const M: TMove);
var
  k, Opp: Integer;
  c: QWord;
begin
  // маски ведутся вместе с доской: фигура уходит с исходного поля, побитые снимаются
  c := SqBit(M.Path[0].X, M.Path[0].Y);
  if Board[M.Path[0].X, M.Path[0].Y] = Side + 10 then
    Masks.Kings[Side] := Masks.Kings[Side] and not c
  else
    Masks.Men[Side] := Masks.Men[Side] and not c;
  Opp := 3 - Side;
  for k := 1 to M.Len do
  begin
    c := not SqBit(M.Caps[k].X, M.Caps[k].Y);
    Masks.Men[Opp] := Masks.Men[Opp] and c;
    Masks.Kings[Opp] := Masks.Kings[Opp] and c;
  end;
  Board[M.Path[M.Len].X, M.Path[M.Len].Y] := Board[M.Path[0].X, M.Path[0].Y];
  if (M.Path[M.Len].X <> M.Path[0].X) or (M.Path[M.Len].Y <> M.Path[0].Y) then
    Board[M.Path[0].X, M.Path[0].Y] := 0;
  for k := 1 to M.Len do
  begin
    Board[M.Caps[k].X, M.Caps[k].Y] := 0;
    if M.Path[k].Y = PromoRow(Side) then
      Board[M.Path[M.Len].X, M.Path[M.Len].Y] := Side + 10;
  end;
  c := SqBit(M.Path[M.Len].X, M.Path[M.Len].Y);  // и встаёт на поле приземления
  if Board[M.Path[M.Len].X, M.Path[M.Len].Y] = Side + 10 then
    Masks.Kings[Side] := Masks.Kings[Side] or c
  else
    Masks.Men[Side] := Masks.Men[Side] or c;
end;

procedure ApplySimple(Side: Integer; const M: TSimpleMove);
var
  f, t: QWord;
begin
  f := SqBit(M.FX, M.FY);  // маски ведутся вместе с доской
  t := SqBit(M.TX, M.TY);
  if Board[M.FX, M.FY] = Side + 10 then
    Masks.Kings[Side] := Masks.Kings[Side] xor f xor t
  else if M.TY = PromoRow(Side) then
  begin
    Masks.Men[Side] := Masks.Men[Side] xor f;
    Masks.Kings[Side] := Masks.Kings[Side] or t;
  end
  else
    Masks.Men[Side] := Masks.Men[Side] xor f xor t;
  if M.TY = PromoRow(Side) then
    Board[M.TX, M.TY] := Side + 10
  else
    Board[M.TX, M.TY] := Board[M.FX, M.FY];
  Board[M.FX, M.FY] := 0;
end;

{ Отменяет простой ход M; Piece — фигура, которая ходила (до превращения). Поле, куда шёл
  простой ход, было пустым, поэтому копия всей доски не нужна. }
procedure UndoSimple(const M: TSimpleMove; Piece: Integer);
var
  s: Integer;
  f, t: QWord;
begin
  s := Piece mod 10;  // маски ведутся вместе с доской; шашка могла стать дамкой
  f := SqBit(M.FX, M.FY);
  t := SqBit(M.TX, M.TY);
  if Piece > 10 then
    Masks.Kings[s] := Masks.Kings[s] xor t xor f
  else if Board[M.TX, M.TY] = Piece then
    Masks.Men[s] := Masks.Men[s] xor t xor f
  else
  begin
    Masks.Kings[s] := Masks.Kings[s] and not t;
    Masks.Men[s] := Masks.Men[s] or f;
  end;
  Board[M.FX, M.FY] := Piece;
  Board[M.TX, M.TY] := 0;
end;

type
  TCapVals = array[1..MaxJumps] of Integer;

{ Запоминает фигуру, которая бьёт взятием M, и побитые фигуры — для UndoCapture. }
procedure SaveCapture(const M: TMove; out Piece: Integer; out CV: TCapVals); inline;
var
  k: Integer;
begin
  Piece := Board[M.Path[0].X, M.Path[0].Y];
  for k := 1 to M.Len do
    CV[k] := Board[M.Caps[k].X, M.Caps[k].Y];
end;

{ Отменяет взятие M: поле приземления пустеет, фигура Piece — на исходное поле, побитые — на
  места. Поле приземления до взятия было пустым или совпадало с исходным. }
procedure UndoCapture(const M: TMove; Piece: Integer; const CV: TCapVals); inline;
var
  k: Integer;
begin
  Board[M.Path[M.Len].X, M.Path[M.Len].Y] := 0;
  Board[M.Path[0].X, M.Path[0].Y] := Piece;
  for k := 1 to M.Len do
    Board[M.Caps[k].X, M.Caps[k].Y] := CV[k];
end;

{$IFDEF CHECKHASMOVE}
{ Есть ли у стороны простой ход — обходом фигур, для сверки с HasMoveM. }
function HasMoveLoop(Side: Integer): Boolean;
var
  m: QWord;
  n, i, j, dy: Integer;
begin
  Result := True;
  if Side = 1 then
    dy := 1
  else
    dy := -1;
  m := Masks.Men[Side];
  while m <> 0 do
  begin
    n := BsfQWord(m);
    m := m and (m - 1);
    i := n shr 3 + 1;
    j := n and 7 + 1;
    if (j + dy >= 1) and (j + dy <= 8) and (((i > 1) and (Board[i - 1, j + dy] = 0))
      or ((i < 8) and (Board[i + 1, j + dy] = 0))) then
      Exit;
  end;
  m := Masks.Kings[Side];
  while m <> 0 do
  begin
    n := BsfQWord(m);
    m := m and (m - 1);
    i := n shr 3 + 1;
    j := n and 7 + 1;
    if ((i > 1) and (j > 1) and (Board[i - 1, j - 1] = 0))
      or ((i > 1) and (j < 8) and (Board[i - 1, j + 1] = 0))
      or ((i < 8) and (j > 1) and (Board[i + 1, j - 1] = 0))
      or ((i < 8) and (j < 8) and (Board[i + 1, j + 1] = 0)) then
      Exit;
  end;
  Result := False;
end;
{$ENDIF}

const
  DarkSquares = QWord($AA55AA55AA55AA55);  // тёмные поля: бит (X - 1) * 8 + (Y - 1), X + Y чётно

{ Есть ли у стороны простой ход: у шашки — свободное поле впереди, у дамки — свободное соседнее
  поле. Считается масками без обхода фигур: shl 9 — шаг на (X + 1, Y + 1), shr 7 — на
  (X - 1, Y + 1), shl 7 — на (X + 1, Y - 1), shr 9 — на (X - 1, Y - 1). Шаг за край доски уходит
  за пределы слова или попадает на светлое поле, которого нет в DarkSquares. }
function HasMoveM(Side: Integer): Boolean;
var
  Free, Up, Down: QWord;
begin
  Free := DarkSquares and not (Masks.Men[1] or Masks.Men[2] or Masks.Kings[1] or Masks.Kings[2]);
  Up := Masks.Kings[Side];  // кто ходит к восьмой горизонтали (Y + 1)
  Down := Up;  // кто ходит к первой (Y - 1)
  if Side = 1 then
    Up := Up or Masks.Men[1]
  else
    Down := Down or Masks.Men[2];
  Result := (((Up shl 9) or (Up shr 7) or (Down shl 7) or (Down shr 9)) and Free) <> 0;
  {$IFDEF CHECKHASMOVE}
  if Result <> HasMoveLoop(Side) then
  begin
    WriteLn('HasMoveM mismatch');
    Halt(3);
  end;
  {$ENDIF}
end;

{ ---------- Перебор ---------- }

const
  { Сообщения окна обрабатываются раз в IdleEvery узлов: обработка в каждом узле заметно
    замедляет перебор, а за IdleEvery узлов проходят миллисекунды. }
  IdleEvery = 256;

var
  IdleLeft: Integer;  // узлов до следующей обработки сообщений

{ Узел перебора: раз в IdleEvery узлов окно обрабатывает сообщения. }
procedure SearchPoll;
begin
  if Assigned(SearchIdle) then
  begin
    Dec(IdleLeft);
    if IdleLeft <= 0 then
    begin
      IdleLeft := IdleEvery;
      SearchIdle;
    end;
  end;
end;

{ На доске не больше четырёх фигур (EgMaxPieces) — позиция может быть в эндшпильной базе:
  после снятия четырёх младших битов масок ничего не осталось. Проверка в каждом узле перебора,
  поэтому встраивается, а сама база спрашивается только в эндшпиле (EgProbe). }
function FewPieces: Boolean; inline;
var
  All: QWord;
begin
  All := Masks.Men[1] or Masks.Men[2] or Masks.Kings[1] or Masks.Kings[2];
  All := All and (All - 1);
  All := All and (All - 1);
  All := All and (All - 1);
  All := All and (All - 1);
  Result := All = 0;
end;

const
  { Ответ EgProbe. }
  ProbeNone = 0;     // позиции в базе нет
  ProbeDecided = 1;  // выигрыш или проигрыш: оценка готова
  ProbeDraw = 2;     // ничья
  { Ничья из базы стоит оценку позиции, уменьшенную в DrawScale раз, — в позиции без взятий
    (DrawValue): если бы все ничьи стоили 0, в ничейной позиции все ходы были бы равны, и движок
    отдавал бы фигуры, не теряя ничьей. Так из ничьих выбирается та, где больше материала, а
    любая ничья хуже перевеса и лучше проигрыша за пределами базы. Позиции со взятием оценка не
    верна (фигура вот-вот будет снята), поэтому там узел делает взятия, а базу спрашивают уже
    после них. }
  DrawScale = 16;

{ Позиция Board (маски Masks, не больше четырёх фигур — FewPieces) с ходом Mover в эндшпильной
  базе (Endgame.pas). ProbeDecided — V: оценка для Mover в мерах перебора, конец партии через
  d полуходов от узла — Inf - (Ply + d) или -Inf + (Ply + d). ProbeDraw — ничья, оценку даёт
  узел (DrawValue). ProbeNone — позиции в базе нет: поддавки, база не загружена или у стороны
  нет фигур. }
function EgProbe(Mover, Ply: Integer; out V: Integer): Integer;
var
  d: Integer;
begin
  Result := ProbeNone;
  if Poddavki or (Length(EgData) = 0) then
    Exit;
  d := EgValue(Masks.Men[1], Masks.Kings[1], Masks.Men[2], Masks.Kings[2], Mover);
  if (d < 0) or (d = EgUnused) then
    Exit;
  if d = EgDraw then
    Exit(ProbeDraw);
  if Odd(d) then
    V := Inf - (Ply + d)
  else
    V := -Inf + (Ply + d);
  Result := ProbeDecided;
end;

{ Оценка ничьей из базы для Mover в позиции без взятий (см. DrawScale). }
function DrawValue(Mover: Integer): Integer; inline;
begin
  Result := EvalM(Mover) div DrawScale;
end;

{ Доигрывание взятий в листьях (quiescence search), в том числе в поддавках. Бить
  обязательно, поэтому позиция, где ходящая сторона может бить, ещё не решена: без
  доигрывания размен, начатый на последнем ходу перебора, оценивается так, будто ответить на
  него нельзя. Взятия разыгрываются до позиции, где ходящей стороне бить нечего, и
  оценивается уже она. Если у неё нет и простого хода (фигуры заперты или их не осталось),
  партия кончена: это проигрыш, в поддавках выигрыш, а не оценка по материалу. Окно
  (Alpha, Beta) — как в альфа-бете, с бесконечным окном это полный перебор взятий. }

const
  MaxQPly = 32;  // взятий подряд не больше, чем фигур на доске

var
  QCnt: array[1..MaxQPly] of Integer;
  QList: array[1..MaxQPly] of TMoveList;

{ Оценка листа для ходящей стороны Mover (negamax): лучшее для неё взятие, а позиция после
  него оценивается для соперника — со знаком минус и перевёрнутым окном (-Beta, -Alpha).
  QPly — номер взятия подряд (строка QCnt и QList), Ply — полуходов от корня. }
function QSearch(Mover, Alpha, Beta, QPly, Ply: Integer): Integer;
var
  SavedMasks: TMasks;
  m, V, Piece: Integer;
  CV: TCapVals;
  Drawn: Boolean;
begin
  Drawn := False;
  if FewPieces then
    case EgProbe(Mover, Ply, V) of
      ProbeDecided: Exit(V);
      ProbeDraw: Drawn := True;
    end;
  if QPly > MaxQPly then
    Exit(EvalM(Mover));
  CaptureMovesM(Mover, QCnt[QPly], QList[QPly]);
  if QCnt[QPly] = 0 then
  begin
    if Drawn then
      Exit(DrawValue(Mover));
    if HasMoveM(Mover) then
      Exit(EvalM(Mover));
    if Poddavki then  // ходить нечем — конец партии
      Exit(Inf - Ply);
    Exit(-Inf + Ply);
  end;
  Result := -Inf;
  for m := 1 to QCnt[QPly] do
  begin
    SaveCapture(QList[QPly][m], Piece, CV);
    SavedMasks := Masks;
    ApplyCapture(Mover, QList[QPly][m]);
    V := -QSearch(3 - Mover, -Beta, -Alpha, QPly + 1, Ply + 1);
    UndoCapture(QList[QPly][m], Piece, CV);
    Masks := SavedMasks;
    Result := Max(Result, V);
    Alpha := Max(Alpha, Result);
    if Alpha >= Beta then
      Break;
  end;
end;

function FullSearchM(Side, Depth, Ply: Integer): Integer; forward;

{ Худший для Side результат по всем ответам соперника на уже сделанный ход; листья — после
  доигрывания взятий. Ply — полуходов от корня до позиции, где отвечает соперник. }
function ReplyValue(Side, Depth, Ply: Integer): Integer;
var
  SavedMasks: TMasks;
  Opp, r, Piece, V: Integer;
  Save2: TBoard;
  Mv: TSimpleMove;
  Drawn: Boolean;
begin
  Opp := 3 - Side;
  Drawn := False;
  if FewPieces then
    case EgProbe(Opp, Ply, V) of
      ProbeDecided: Exit(-V);
      ProbeDraw: Drawn := True;
    end;
  CaptureMovesM(Opp, CapCntD[Opp, Depth], CapListD[Opp, Depth]);
  Result := Inf;
  for r := 1 to CapCntD[Opp, Depth] do
  begin
    CopyBoard(Save2, Board);
    SavedMasks := Masks;
    ApplyCapture(Opp, CapListD[Opp, Depth][r]);
    if Depth = 1 then
      Result := Min(Result, QSearch(Side, -Inf - 1, Inf + 1, 1, Ply + 1))
    else
      Result := Min(Result, FullSearchM(Side, Depth - 1, Ply + 1));
    CopyBoard(Board, Save2);
    Masks := SavedMasks;
  end;
  if CapCntD[Opp, Depth] = 0 then
  begin
    if Drawn then
      Exit(-DrawValue(Opp));
    SimpleMovesM(Opp, SimCntD[Opp, Depth], SimListD[Opp, Depth]);
    if SimCntD[Opp, Depth] = 0 then  // сопернику ходить нечем — конец партии
      if Poddavki then
        Result := -Inf + Ply
      else
        Result := Inf - Ply;
    for r := 1 to SimCntD[Opp, Depth] do
    begin
      Mv := SimListD[Opp, Depth][r];
      Piece := Board[Mv.FX, Mv.FY];
      ApplySimple(Opp, Mv);
      if Depth = 1 then
        Result := Min(Result, QSearch(Side, -Inf - 1, Inf + 1, 1, Ply + 1))
      else
        Result := Min(Result, FullSearchM(Side, Depth - 1, Ply + 1));
      UndoSimple(Mv, Piece);
    end;
  end;
end;

{ Полный перебор без отсечений: лучшая для Side оценка на Depth полных ходов вперёд. Эталон
  для проверки альфа-беты (verify/abcheck). На корне (Depth = уровень стороны) оценки ходов
  пишутся в RootValues[Side]; у вложенных узлов Depth меньше, и туда они не пишут. Ply —
  полуходов от корня: конец партии оценивается как в альфа-бете, Inf минус расстояние. }
function FullSearchM(Side, Depth, Ply: Integer): Integer;
var
  SavedMasks: TMasks;
  m, V, Piece: Integer;
  Save1: TBoard;
  Mv: TSimpleMove;
  Drawn: Boolean;
begin
  Result := -Inf;
  SearchPoll;
  if Closing or StopSearch then
    Exit;
  Drawn := False;
  if (Ply > 0) and FewPieces then  // корень ходы перебирает всегда: ему нужны RootValues
    case EgProbe(Side, Ply, V) of
      ProbeDecided: Exit(V);
      ProbeDraw: Drawn := True;
    end;
  CaptureMovesM(Side, CapCntD[Side, Depth], CapListD[Side, Depth]);
  if CapCntD[Side, Depth] > 0 then
    for m := 1 to CapCntD[Side, Depth] do
    begin
      CopyBoard(Save1, Board);
      SavedMasks := Masks;
      ApplyCapture(Side, CapListD[Side, Depth][m]);
      V := ReplyValue(Side, Depth, Ply + 1);
      if Depth = Level(Side) then
        RootValues[Side][m] := V;
      Result := Max(Result, V);
      CopyBoard(Board, Save1);
      Masks := SavedMasks;
    end
  else
  begin
    if Drawn then
      Exit(DrawValue(Side));
    SimpleMovesM(Side, SimCntD[Side, Depth], SimListD[Side, Depth]);
    if SimCntD[Side, Depth] = 0 then  // ходить нечем — конец партии
      if Poddavki then
        Result := Inf - Ply
      else
        Result := -Inf + Ply;
    for m := 1 to SimCntD[Side, Depth] do
    begin
      Mv := SimListD[Side, Depth][m];
      Piece := Board[Mv.FX, Mv.FY];
      ApplySimple(Side, Mv);
      V := ReplyValue(Side, Depth, Ply + 1);
      if Depth = Level(Side) then
        RootValues[Side][m] := V;
      Result := Max(Result, V);
      UndoSimple(Mv, Piece);
    end;
  end;
end;

{ Полный перебор в позиции Board (маски строятся заново). }
function FullSearch(Side, Depth: Integer): Integer;
begin
  BuildMasks;
  Result := FullSearchM(Side, Depth, 0);
end;

{ ---------- Альфа-бета ---------- }

{ Альфа-бета даёт ту же оценку лучшего хода, что и полный перебор, но пропускает ветки,
  которые на неё повлиять не могут: если соперник уже нашёл ответ хуже для Side, чем
  известный Side вариант (Alpha), остальные его ответы не смотрятся, и наоборот (Beta).
  Узел возвращает точную оценку, если она внутри окна (Alpha, Beta); если нет — границу:
  не больше Alpha — оценка не выше возвращённой, не меньше Beta — не ниже.

  Отсекается тем больше, чем раньше смотрится сильный ход. Простой ход, давший отсечение,
  скорее всего даст его и в соседних позициях той же глубины (ход-убийца, killer move), а
  частые отсечения копятся в истории по полям «откуда — куда» (history heuristic): такие ходы
  смотрятся первыми. Сортировка по оценке позиции стоит дороже, чем экономит. На оценку
  внутри окна порядок не влияет, поэтому лучшая оценка и набор равных лучших ходов те же,
  что при порядке генерации; ходы корня не переставляются.

  Одна и та же позиция получается разными перестановками ходов, особенно у дамок. Итог узла
  запоминается в таблице транспозиций (transposition table) по ключу позиции (Zobrist
  hashing) и виду узла. Оценка узла зависит только от позиции, вида узла и оставшейся
  глубины, поэтому запись той же глубины заменяет перебор: точная оценка — точная, граница
  отвечает узлу, если решает его при новом окне. Запись другой глубины даёт только ход,
  который смотрится первым. }

const
  TTBits = 20;
  TTMask = 1 shl TTBits - 1;
  TTExact = 1;  // оценка точная
  TTLower = 2;  // оценка не ниже Value
  TTUpper = 3;  // оценка не выше Value

type
  { Запись таблицы транспозиций. }
  TTransEntry = record
    Key: QWord;
    Value: Integer;
    Gen: Word;
    Depth, Flag: Byte;
    MFX, MFY, MTX, MTY: Byte;  // лучший простой ход узла; MFX = 0 — нет
  end;
  PTransEntry = ^TTransEntry;

var
  { Ходы-убийцы: два последних простых хода, давших отсечение на этой глубине;
    [False] — ходы Side, [True] — ответы соперника. }
  Killers: array[Boolean, 1..MaxDepth, 1..2] of TSimpleMove;
  { История отсечений простых ходов: [сторона, FX, FY, TX, TY]. }
  History: array[1..2, 1..8, 1..8, 1..8, 1..8] of Integer;
  { Оценки порядка ходов узла, по тем же индексам, что Killers. }
  Scores: array[Boolean, 1..MaxDepth] of TIntList;
  TT: array[0..TTMask] of TTransEntry;
  TTGen: Word;  // номер перебора: записи прежних переборов считаются пустыми
  { Ключи Zobrist: [вертикаль, горизонталь, значение клетки]; у пустой клетки — 0. }
  Zobrist: array[1..8, 1..8, -1..12] of QWord;
  ZReply: QWord;  // добавка к ключу узла ответа соперника

{ Заполняет ключи Zobrist постоянным рядом (splitmix64): перебор не зависит от запуска. }
procedure InitZobrist;
var
  S, Z: QWord;
  i, j, v: Integer;
begin
  S := QWord($9E3779B97F4A7C15);
  for i := 1 to 8 do
    for j := 1 to 8 do
      for v := -1 to 12 do
      begin
        S := S + QWord($9E3779B97F4A7C15);
        Z := S;
        Z := (Z xor (Z shr 30)) * QWord($BF58476D1CE4E5B9);
        Z := (Z xor (Z shr 27)) * QWord($94D049BB133111EB);
        Z := Z xor (Z shr 31);
        if v = 0 then
          Zobrist[i, j, v] := 0
        else
          Zobrist[i, j, v] := Z;
      end;
  ZReply := Zobrist[1, 2, 1];  // светлое поле: на доске не встречается
end;

{ Ключ позиции на доске. }
function BoardKey: QWord;
var
  i, j: Integer;
begin
  Result := 0;
  for i := 1 to 8 do
  begin
    if i mod 2 = 0 then
      j := 2
    else
      j := 1;
    while j < 9 do
    begin
      Result := Result xor Zobrist[i, j, Board[i, j]];
      Inc(j, 2);
    end;
  end;
end;

{ Ищет узел Key в таблице. Move — лучший простой ход из записи (MFX = 0 — нет). True, если
  запись той же глубины решает узел при окне (Alpha, Beta); тогда её оценка — в V. Выигрыш
  в записи отсчитан от узла, а не от корня, и здесь переводится к корню по Ply: та же позиция
  на другом расстоянии от корня — тот же выигрыш, но ближе или дальше. }
function TTProbe(Key: QWord; Depth, Alpha, Beta, Ply: Integer; out V: Integer;
  out Move: TSimpleMove): Boolean;
var
  E: PTransEntry;
  T: Integer;
begin
  Result := False;
  E := @TT[Key and TTMask];
  if (E^.Gen <> TTGen) or (E^.Key <> Key) then
  begin
    Move.FX := 0;
    Exit;
  end;
  Move.FX := E^.MFX;
  Move.FY := E^.MFY;
  Move.TX := E^.MTX;
  Move.TY := E^.MTY;
  T := E^.Value;  // выигрыш хранится от узла, здесь — от корня
  if T > MateBound then
    Dec(T, Ply)
  else if T < -MateBound then
    Inc(T, Ply);
  if E^.Depth = Depth then
    case E^.Flag of
      TTExact: Result := True;
      TTLower: Result := T >= Beta;
      TTUpper: Result := T <= Alpha;
    end;
  if Result then
    V := T;
end;

{ Запоминает итог V узла Key, посчитанного с окном (Alpha, Beta). Прерванный перебор итога
  не даёт и не запоминается. Запись другой позиции этого перебора с большей глубиной не
  вытесняется: её перебор стоил дороже. Ply — полуходов от корня до узла (см. TTProbe). }
procedure TTStore(Key: QWord; Depth, V, Alpha, Beta, Ply: Integer; const Move: TSimpleMove);
var
  E: PTransEntry;
begin
  if Closing or StopSearch then
    Exit;
  E := @TT[Key and TTMask];
  if (E^.Gen = TTGen) and (E^.Key <> Key) and (E^.Depth > Depth) then
    Exit;
  E^.Key := Key;
  E^.Gen := TTGen;
  E^.Depth := Depth;
  if V > MateBound then  // выигрыш — от узла, а не от корня
    E^.Value := V + Ply
  else if V < -MateBound then
    E^.Value := V - Ply
  else
    E^.Value := V;
  if V <= Alpha then
    E^.Flag := TTUpper
  else if V >= Beta then
    E^.Flag := TTLower
  else
    E^.Flag := TTExact;
  E^.MFX := Move.FX;
  E^.MFY := Move.FY;
  E^.MTX := Move.TX;
  E^.MTY := Move.TY;
end;

{ Новый перебор: записи таблицы от прежних больше не действуют. }
procedure TTNewSearch;
begin
  if TTGen = High(TTGen) then
  begin
    FillChar(TT, SizeOf(TT), 0);
    TTGen := 0;
  end;
  Inc(TTGen);
end;

{ Ключ позиции после взятия M по ключу Key до него: меняются только клетки «откуда», «куда»
  (это может быть одна клетка — дамка вернулась на поле) и побитые. Piece — фигура, которая
  била, CV — побитые фигуры (SaveCapture), Board — доска после взятия. }
function KeyAfterCapture(Key: QWord; const M: TMove; Piece: Integer; const CV: TCapVals): QWord;
var
  k: Integer;
begin
  Result := Key;
  with M.Path[0] do
    Result := Result xor Zobrist[X, Y, Piece] xor Zobrist[X, Y, Board[X, Y]];
  with M.Path[M.Len] do
    if (X <> M.Path[0].X) or (Y <> M.Path[0].Y) then
      Result := Result xor Zobrist[X, Y, Board[X, Y]];
  for k := 1 to M.Len do
    with M.Caps[k] do
      Result := Result xor Zobrist[X, Y, CV[k]] xor Zobrist[X, Y, Board[X, Y]];
end;

{ Ключ позиции после простого хода M по ключу Key до него; Piece — фигура, которая ходила,
  Board — доска после хода. }
function KeyAfterSimple(Key: QWord; const M: TSimpleMove; Piece: Integer): QWord; inline;
begin
  Result := Key xor Zobrist[M.FX, M.FY, Piece] xor Zobrist[M.TX, M.TY, Board[M.TX, M.TY]];
end;

function SameMove(const A, B: TSimpleMove): Boolean; inline;
begin
  Result := (A.FX = B.FX) and (A.FY = B.FY) and (A.TX = B.TX) and (A.TY = B.TY);
end;

{ Оценки порядка простых ходов узла: первым ход из таблицы транспозиций (First), затем
  ходы-убийцы глубины, остальные по истории. }
procedure ScoreMoves(const L: TSimpleList; Count, Mover: Integer; Reply: Boolean;
  Depth: Integer; const First: TSimpleMove);
var
  k: Integer;
  S: PIntList;
begin
  S := @Scores[Reply, Depth];
  for k := 1 to Count do
    if SameMove(L[k], First) then
      S^[k] := MaxInt
    else if SameMove(L[k], Killers[Reply, Depth, 1]) then
      S^[k] := MaxInt - 1
    else if SameMove(L[k], Killers[Reply, Depth, 2]) then
      S^[k] := MaxInt - 2
    else
      with L[k] do
        S^[k] := History[Mover, FX, FY, TX, TY];
end;

{ Ставит на место m ход с наибольшей оценкой порядка среди m..Count; при равных оценках
  остаётся порядок генерации. }
procedure PickMove(var L: TSimpleList; Reply: Boolean; Depth, m, Count: Integer);
var
  k, Best, V: Integer;
  S: PIntList;
  T: TSimpleMove;
begin
  S := @Scores[Reply, Depth];
  Best := m;
  for k := m + 1 to Count do
    if S^[k] > S^[Best] then
      Best := k;
  if Best <> m then
  begin
    T := L[m];
    L[m] := L[Best];
    L[Best] := T;
    V := S^[m];
    S^[m] := S^[Best];
    S^[Best] := V;
  end;
end;

{ Простой ход M стороны Mover дал отсечение на глубине Depth. }
procedure StoreCutoff(const M: TSimpleMove; Mover: Integer; Reply: Boolean; Depth: Integer);
var
  H: PInteger;
  a, b, c, d, s: Integer;
begin
  if not SameMove(M, Killers[Reply, Depth, 1]) then
  begin
    Killers[Reply, Depth, 2] := Killers[Reply, Depth, 1];
    Killers[Reply, Depth, 1] := M;
  end;
  H := @History[Mover, M.FX, M.FY, M.TX, M.TY];
  Inc(H^, Depth * Depth);
  if H^ > 1 shl 28 then  // далеко от оценок ходов-убийц (MaxInt)
    for s := 1 to 2 do
      for a := 1 to 8 do
        for b := 1 to 8 do
          for c := 1 to 8 do
            for d := 1 to 8 do
              History[s, a, b, c, d] := History[s, a, b, c, d] shr 1;
end;

{ Узел альфа-беты в форме negamax: оценка позиции для ходящей стороны Mover при окне
  (Alpha, Beta). Позиция после хода оценивается для соперника — со знаком минус и окном
  (-Beta, -Alpha), так что максимум и минимум считает одна функция. Reply — узел ответа
  соперника стороне корня: после него глубина уменьшается, а на глубине 1 начинается
  доигрывание взятий; у него свой ключ в таблице транспозиций (ZReply) и свои ходы-убийцы.
  PosKey — ключ позиции (BoardKey): у детей он считается по клеткам, которые изменил ход, а не
  обходом всей доски. Окно опрашивается и перебор прерывается в узлах стороны корня. Ply —
  полуходов от корня: конец партии через Ply полуходов стоит Inf - Ply (проигрыш -Inf + Ply),
  поэтому из выигрышей выбирается самый быстрый, а проигрыш оттягивается. }
function ABNode(Mover, Depth, Alpha, Beta: Integer; Reply: Boolean; PosKey: QWord;
  Ply: Integer): Integer;
var
  SavedMasks: TMasks;
  m, Count, Piece, V, Alpha0, Beta0: Integer;
  CV: TCapVals;
  Key, ChildKey: QWord;
  First, Best, Mv: TSimpleMove;
  Drawn: Boolean;

  { Оценка для Mover позиции после его хода с окном (A, B); ChildKey — её ключ. }
  function Child(A, B: Integer): Integer;
  begin
    if not Reply then
      Result := -ABNode(3 - Mover, Depth, -B, -A, True, ChildKey, Ply + 1)
    else if Depth = 1 then
      Result := -QSearch(3 - Mover, -B, -A, 1, Ply + 1)
    else
      Result := -ABNode(3 - Mover, Depth - 1, -B, -A, False, ChildKey, Ply + 1);
  end;

  { Оценка m-го хода (principal variation search): первый ход — с окном (Alpha, Beta), остальные
    сначала с нулевым окном (Alpha, Alpha + 1): доказать, что ход не лучше найденного, дешевле,
    чем посчитать его оценку. Оказался лучше — пересчёт с окном (Alpha, Beta). Оценка внутри
    окна та же, что без нулевого окна; меняются только границы. }
  function PVChild(m: Integer): Integer;
  begin
    if m = 1 then
      Exit(Child(Alpha, Beta));
    Result := Child(Alpha, Alpha + 1);
    if (Result > Alpha) and (Result < Beta) then
      Result := Child(Alpha, Beta);
  end;

begin
  Result := -Inf;
  if not Reply then
  begin
    SearchPoll;
    if Closing or StopSearch then
      Exit;
  end;
  {$IFDEF CHECKMASKS}  // отладка: маски сверяются с доской в каждом узле
  SavedMasks := Masks;
  BuildMasks;
  if (SavedMasks.Men[1] <> Masks.Men[1]) or (SavedMasks.Men[2] <> Masks.Men[2])
    or (SavedMasks.Kings[1] <> Masks.Kings[1]) or (SavedMasks.Kings[2] <> Masks.Kings[2]) then
  begin
    WriteLn('MASKS MISMATCH');
    Halt(4);
  end;
  {$ENDIF}
  {$IFDEF CHECKKEY}
  if PosKey <> BoardKey then
  begin
    WriteLn('KEY MISMATCH');
    Halt(3);
  end;
  {$ENDIF}
  Drawn := False;
  if FewPieces then
    case EgProbe(Mover, Ply, V) of
      ProbeDecided: Exit(V);
      ProbeDraw: Drawn := True;
    end;
  Key := PosKey;
  if Reply then
    Key := Key xor ZReply;
  if TTProbe(Key, Depth, Alpha, Beta, Ply, V, First) then
    Exit(V);
  Alpha0 := Alpha;
  Beta0 := Beta;
  Best.FX := 0;
  CaptureMovesM(Mover, CapCntD[Mover, Depth], CapListD[Mover, Depth]);
  Count := CapCntD[Mover, Depth];
  if Count > 0 then
  begin
    for m := 1 to Count do
    begin
      SaveCapture(CapListD[Mover, Depth][m], Piece, CV);
      SavedMasks := Masks;
      ApplyCapture(Mover, CapListD[Mover, Depth][m]);
      ChildKey := KeyAfterCapture(PosKey, CapListD[Mover, Depth][m], Piece, CV);
      V := PVChild(m);
      UndoCapture(CapListD[Mover, Depth][m], Piece, CV);
      Masks := SavedMasks;
      Result := Max(Result, V);
      Alpha := Max(Alpha, Result);
      if Alpha >= Beta then
        Break;
    end;
  end
  else
  begin
    if Drawn then
      Exit(DrawValue(Mover));
    SimpleMovesM(Mover, SimCntD[Mover, Depth], SimListD[Mover, Depth]);
    Count := SimCntD[Mover, Depth];
    if Count = 0 then  // ходить нечем — конец партии: чем раньше выигрыш, тем он дороже
      if Poddavki then
        Result := Inf - Ply
      else
        Result := -Inf + Ply;
    ScoreMoves(SimListD[Mover, Depth], Count, Mover, Reply, Depth, First);
    for m := 1 to Count do
    begin
      PickMove(SimListD[Mover, Depth], Reply, Depth, m, Count);
      Mv := SimListD[Mover, Depth][m];
      Piece := Board[Mv.FX, Mv.FY];
      ApplySimple(Mover, Mv);
      ChildKey := KeyAfterSimple(PosKey, Mv, Piece);
      V := PVChild(m);
      UndoSimple(Mv, Piece);
      if (m = 1) or (V > Result) then
        Best := Mv;
      Result := Max(Result, V);
      Alpha := Max(Alpha, Result);
      if Alpha >= Beta then
      begin
        StoreCutoff(Mv, Mover, Reply, Depth);
        Break;
      end;
    end;
  end;
  TTStore(Key, Depth, Result, Alpha0, Beta0, Ply, Best);
end;

{ Корень альфа-беты. Каждый ход сначала проверяется нулевым окном (лучшее - 1, лучшее), а не
  хуже найденного лучшего — пересчитывается с окном (лучшее - 1, бесконечность): оценка точна
  у всякого такого хода, поэтому набор равных лучших ходов — тот же, что у полного перебора, и
  случайный выбор среди них не меняется. Ходы хуже получают лишь верхнюю границу и в выбор не
  попадают.
  Перебор идёт с углублением (iterative deepening): уровни 1, 2, … Depth, и на каждом ходы
  корня смотрятся в порядке оценок предыдущего уровня — лучший первым, тогда остальные
  отсекаются быстрее. Оценки пишутся на места ходов в списке, номера ходов не меняются. }
function ABRoot(Side, Depth: Integer): Integer;
var
  SavedMasks: TMasks;
  m, k, d, n, t, V, Piece: Integer;
  CV: TCapVals;
  Caps: Boolean;
  Save1: TBoard;
  Order: TIntList;
  Vals: PIntList;
  RootKey, ChildKey: QWord;
begin
  Result := -Inf;
  FillChar(Killers, SizeOf(Killers), 0);
  FillChar(History, SizeOf(History), 0);
  TTNewSearch;
  BuildMasks;  // дальше маски ведут ход и отмена хода
  SearchPoll;
  if Closing or StopSearch then
    Exit;
  RootKey := BoardKey;  // дальше ключи узлов считаются по изменённым клеткам
  CaptureMovesM(Side, CapCntD[Side, Depth], CapListD[Side, Depth]);
  Caps := CapCntD[Side, Depth] > 0;
  if Caps then
    n := CapCntD[Side, Depth]
  else
  begin
    SimpleMovesM(Side, SimCntD[Side, Depth], SimListD[Side, Depth]);
    n := SimCntD[Side, Depth];
    if (n = 0) and Poddavki then
      Result := Inf;
  end;
  if n = 0 then
    Exit;
  Vals := @RootValues[Side];
  for k := 1 to n do
    Order[k] := k;
  for d := 1 to Depth do
  begin
    if Closing or StopSearch then
      Exit;
    // по убыванию оценок предыдущего уровня, при равных — в порядке генерации
    if d > 1 then
      for k := 2 to n do
      begin
        t := Order[k];
        m := k - 1;
        while (m >= 1) and (Vals^[Order[m]] < Vals^[t]) do
        begin
          Order[m + 1] := Order[m];
          Dec(m);
        end;
        Order[m + 1] := t;
      end;
    Result := -Inf;
    for k := 1 to n do
    begin
      m := Order[k];
      CopyBoard(Save1, Board);
      SavedMasks := Masks;
      if Caps then
      begin
        SaveCapture(CapListD[Side, Depth][m], Piece, CV);
        ApplyCapture(Side, CapListD[Side, Depth][m]);
        ChildKey := KeyAfterCapture(RootKey, CapListD[Side, Depth][m], Piece, CV);
      end
      else
      begin
        with SimListD[Side, Depth][m] do
          Piece := Board[FX, FY];
        ApplySimple(Side, SimListD[Side, Depth][m]);
        ChildKey := KeyAfterSimple(RootKey, SimListD[Side, Depth][m], Piece);
      end;
      if Result = -Inf then
        V := -ABNode(3 - Side, d, -Inf - 1, 1 - Result, True, ChildKey, 1)
      else
      begin
        // нулевое окно (лучшее - 1, лучшее): не хуже ли ход лучшего; не хуже — точная оценка
        V := -ABNode(3 - Side, d, -Result, 1 - Result, True, ChildKey, 1);
        if V >= Result then
          V := -ABNode(3 - Side, d, -Inf - 1, 1 - Result, True, ChildKey, 1);
      end;
      Vals^[m] := V;
      Result := Max(Result, V);
      CopyBoard(Board, Save1);
      Masks := SavedMasks;
    end;
  end;
end;

{ Перебор для хода компьютера: Depth — уровень стороны. }
function Search(Side, Depth: Integer): Integer;
begin
  IdleLeft := 1;  // сообщения обрабатываются уже в корне
  Result := ABRoot(Side, Depth);
end;

{ Ход компьютера после Search с итогом Best: номер случайного хода среди Count ходов корня с
  оценкой Best (в CapList или SimList стороны). Не нашлось ни одного — первый ход. }
function PickRootMove(Side, Count, Best: Integer): Integer;
var
  i, n: Integer;
  Cand: TIntList;
begin
  n := 0;
  for i := 1 to Count do
    if RootValues[Side][i] = Best then
    begin
      Inc(n);
      Cand[n] := i;
    end;
  if n = 0 then
    Result := 1
  else
    Result := Cand[DRandom(n) + 1];
end;

{ Число ходов корня после Search(Side, Depth) или FullSearch(Side, Depth): взятий, если они
  есть, иначе простых. Для проверок (verify/). }
function RootCount(Side, Depth: Integer): Integer;
begin
  if CapCntD[Side, Depth] > 0 then
    Result := CapCntD[Side, Depth]
  else
    Result := SimCntD[Side, Depth];
end;

initialization
  InitZobrist;

end.
