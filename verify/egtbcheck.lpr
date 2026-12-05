program egtbcheck;

{ Сверка эндшпильной базы (Endgame.pas) с перебором движка на случайных позициях до 4 фигур.
  Перебор глубины D (Search, база в нём не участвует) обязан:
    — найти выигрыш или проигрыш ровно за d полуходов, если база говорит «d», и d <= D;
    — не находить ни выигрыша, ни проигрыша, если база говорит «ничья»;
    — найденный выигрыш или проигрыш за d' полуходов — тот же исход в базе, и d <= d'
      (перебор может найти не самый быстрый путь: за горизонтом он доигрывает только взятия).
  База — из ресурса программы (EndgameData), то есть та, что поставляется, или из файла генератора
  (для проверки самой сверки на испорченной базе). Перебор её брать не должен, поэтому на время
  перебора EgData пуст: иначе база сверялась бы сама с собой.
  Запуск: egtbcheck <позиций> <глубина> [зерно] [файл базы] }

{$mode delphi}{$H+}

uses
  SysUtils, Engine, Endgame, EndgameData, TestKit;

var
  Total, Depth, c, Side, i, j, v, s, d, Bad, Decided, Draws: Integer;
  M: array[1..2, 1..2] of QWord;
  Saved: TBoard;
  Base: array of Byte;

procedure Report(const Why: string);
begin
  Inc(Bad);
  if Bad <= 10 then
    WriteLn(Why, ': side ', Side, ', base ', v, ', search ', s, '  ', BoardToText(Saved));
end;

begin
  if (ParamCount > 3) and not EgLoadFile(ParamStr(4)) then
  begin
    WriteLn('no base ', ParamStr(4));
    Halt(2);
  end;
  if Length(EgData) = 0 then
  begin
    WriteLn('no base');
    Halt(2);
  end;
  Base := EgData;
  Total := StrToInt(ParamStr(1));
  Depth := StrToInt(ParamStr(2));
  Seed := 1;
  if ParamCount > 2 then
    Seed := StrToInt(ParamStr(3));
  Poddavki := False;
  SearchIdle := nil;
  Bad := 0;
  Decided := 0;
  Draws := 0;
  for c := 1 to Total do
  begin
    RandomBoard(2, False);
    Side := 1 + c mod 2;
    Saved := Board;
    FillChar(M, SizeOf(M), 0);
    for i := 1 to 8 do
      for j := 1 to 8 do
        if Board[i, j] <> 0 then
          M[Board[i, j] mod 10, Board[i, j] div 10 + 1] :=
            M[Board[i, j] mod 10, Board[i, j] div 10 + 1] or (QWord(1) shl ((i - 1) * 8 + (j - 1)));
    EgData := Base;
    v := EgValue(M[1, 1], M[1, 2], M[2, 1], M[2, 2], Side);
    EgData := nil;  // перебор — без базы
    WhiteLevel := Depth;
    BlackLevel := Depth;
    StopSearch := False;
    s := Search(Side, Depth);
    Board := Saved;
    if v = EgDraw then
    begin
      Inc(Draws);
      if Abs(s) > MateBound then
        Report('search decided a draw');
      Continue;
    end;
    if (v < 0) or (v >= EgUnused) then
    begin
      Report('not in base');
      Continue;
    end;
    Inc(Decided);
    if Abs(s) > MateBound then
    begin
      d := Inf - Abs(s);
      if (s > 0) <> Odd(v) then
        Report('other result')
      else if v > d then
        Report('search faster than base');
    end;
    if v <= Depth then
      if (Odd(v) and (s <> Inf - v)) or (not Odd(v) and (s <> -Inf + v)) then
        Report('distance differs');
  end;
  WriteLn('positions ', Total, ' (decided ', Decided, ', draws ', Draws, '), depth ', Depth, ', mismatches: ', Bad);
  if Bad > 0 then
    Halt(1);
end.
