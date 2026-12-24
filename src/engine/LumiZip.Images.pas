unit LumiZip.Images;

{ What archives have in common whose files are read one after the other from a source of bytes: disk images, WIM. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  LumiZip.Types,
  LumiZip.Decoders;
{$ENDREGION}

type
  TImageArchive = class abstract(TArchive)
  protected
    { AItem's contents, for the caller to free. It raises when they cannot be read }
    function OpenItem(AItem: TArchiveItem): TByteSource; virtual; abstract;
    { the item was read to its end }
    procedure CheckItem(AItem: TArchiveItem; const AHash: TBytes); virtual;
    { CheckItem wants the SHA-1 }
    function WantsHash(AItem: TArchiveItem): Boolean; virtual;
    { the order they are best read in }
    procedure SortItems(var AItems: TArchiveItems); virtual;
    procedure AddItem(AItem: TArchiveItem; const APath: string);
  public
    procedure Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState); override;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.Classes,
  System.Hash;
{$ENDREGION}

procedure TImageArchive.AddItem(AItem: TArchiveItem; const APath: string);
begin
  AItem.Position := FItems.Count;
  AItem.SetPath(APath);
  FItems.Add(AItem);
end;

procedure TImageArchive.CheckItem(AItem: TArchiveItem; const AHash: TBytes);
begin
end;

function TImageArchive.WantsHash(AItem: TArchiveItem): Boolean;
begin
  Result := False;
end;

procedure TImageArchive.SortItems(var AItems: TArchiveItems);
begin
end;

procedure TImageArchive.Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);

  procedure Take(AItem: TArchiveItem; const ABuffer: TBytes);
  begin
    AState.Current := AItem.Path;
    if AItem.Kind = ikLink then
      AState.AddProblem(AItem.Path + Tr(': 링크는 풀지 않습니다.'));
    var Target: TStream := if AItem.Kind = ikLink then nil else ASink.Open(AItem);
    if Target = nil then
    begin
      AState.Advance(Max(AItem.Size, 0));
      Exit;
    end;
    var Complete := False;
    var Source: TByteSource := nil;
    var Done: Int64 := 0;
    try
      { the list names it, but it is not in this file }
      if AItem.Size < 0 then
        raise EArchiveProblem.Create(Tr('내용이 이 파일에 없습니다.'));
      if AItem.Size > 0 then
      begin
        Source := OpenItem(AItem);
        var Hash := THashSHA1.Create;
        var Hashed := WantsHash(AItem);
        while Done < AItem.Size do
        begin
          AState.Check;
          var Count := Source.Read(@ABuffer[0], Integer(Min(Int64(Length(ABuffer)), AItem.Size - Done)));
          if Count <= 0 then
            raise EArchiveProblem.Create(Tr('파일이 잘렸습니다. 뒷부분이 없습니다.'));
          if Hashed then
            Hash.Update(ABuffer[0], Count);
          Target.WriteBuffer(ABuffer[0], Count);
          Inc(Done, Count);
          AState.Advance(Count);
        end;
        if Hashed then
          CheckItem(AItem, Hash.HashAsBytes);
      end;
      Complete := True;
    finally
      Source.Free;
      ASink.Close(AItem, Target, Complete);
      if not Complete then
        AState.Advance(Max(AItem.Size, 0) - Done);
    end;
  end;

begin
  var Wanted: TArchiveItems := if AItems = nil then FItems.ToArray else Copy(AItems);
  var Total: Int64 := 0;
  for var Item in Wanted do
    Inc(Total, Max(Item.Size, 0));
  AState.Start(Total, Length(Wanted));
  SortItems(Wanted);
  var Buffer: TBytes;
  SetLength(Buffer, 1 shl 18);
  for var Item in Wanted do
  begin
    AState.Check;
    try
      Take(Item, Buffer);
    except
      on EJobCancelled do
        raise;
      on Problem: Exception do
        AState.AddProblem(Item.Path + ': ' + Problem.Message);
    end;
    AState.ItemDone;
  end;
end;

end.
