unit EndgameData;

{ Эндшпильная база (Endgame.pas) в ресурсе программы: при запуске распаковывается в EgData.
  Ресурс egtb.res собирается из сжатого файла генератора (tools/egtbgen.lpr, tools/egtb.rc).
  Модуль отдельный, чтобы генератору, который базу строит, ресурс не был нужен. Ресурс
  повреждён или другого размера (база для другой нумерации) — программа работает без базы. }

{$mode delphi}

interface

implementation

uses
  Windows, Classes, zstream, Endgame;

{$R egtb.res}

procedure Load;
var
  R: TResourceStream;
  Z: TDecompressionStream;
  Extra: Byte;
begin
  if FindResource(HInstance, 'EGTB', RT_RCDATA) = 0 then
    Exit;
  try
    R := TResourceStream.Create(HInstance, 'EGTB', RT_RCDATA);
    try
      Z := TDecompressionStream.Create(R);
      try
        SetLength(EgData, EgTotal);
        Z.ReadBuffer(EgData[0], EgTotal);
        if Z.Read(Extra, 1) <> 0 then  // данных больше, чем ячеек: база не для этой нумерации
          SetLength(EgData, 0);
      finally
        Z.Free;
      end;
    finally
      R.Free;
    end;
  except
    SetLength(EgData, 0);  // данных меньше или они повреждены
  end;
end;

initialization
  Load;

end.
