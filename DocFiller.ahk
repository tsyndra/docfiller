; DocFiller v0.11
; Один exe: артикулы из Google-таблицы, кнопка на экране инвентаризации iikoFront,
; автозапуск и самостоятельное обновление. Рядом нужны credentials.json и Картинка.png.

#NoEnv
#SingleInstance Force
#Persistent
SetWorkingDir %A_ScriptDir%
CoordMode, Pixel, Screen
SendMode, Input
SetKeyDelay, -1, 0
SetTitleMatchMode, 2
FileEncoding, UTF-8

AppVersion = 0.11
SpreadsheetId = 1dEkM99X64q8RpgPch-hO839Mi2-4xhYCLil9fBsPtYM
SheetName = Sheet1
PadWidth = 5
Prefix = 20
Suffix = 00010
WindowTitle = iikoFront
ImageFile = %A_ScriptDir%\Картинка.png
CredFile = %A_ScriptDir%\credentials.json
CacheFile = %A_ScriptDir%\articles_cache.txt
LogFile = %A_ScriptDir%\docfiller.log
ReleaseApi = https://api.github.com/repos/tsyndra/docfiller/releases/latest
UpdateExeUrl = https://github.com/tsyndra/docfiller/releases/latest/download/DocFiller.exe
PollMs = 100
SendDelay = 120
NeedConfirm = 1

Prov := 0
Busy := 0
AbortSend := 0

Menu, Tray, NoStandard
Menu, Tray, Add, Версия %AppVersion%, TrayShowVersion
Menu, Tray, Add, Обновить, TrayUpdate
Menu, Tray, Add
Menu, Tray, Add, Выход, TrayExit
Menu, Tray, Tip, DocFiller %AppVersion%
Menu, Tray, Default, Версия %AppVersion%
LogLine("старт версия " . AppVersion)
Gosub, EnsureAutostart
SilentUpdate := 1
Gosub, CheckUpdate
SilentUpdate := 0

Loop
{
    if (Busy = 0)
    {
        if (InventoryReady())
        {
            if (Prov = 0)
            {
                Gui, Destroy
                Gui, +LastFound +AlwaysOnTop -Caption +ToolWindow
                Gui, Color, 3F4140
                Gui, Font, s10 cFFFFFF, Segoe UI
                Gui, Add, Button, w350 h54 gSendBlank, БЛАНК
                Gui, Show, y20 x480 NoActivate, DocFiller
                Prov := 1
                LogLine("кнопка показана: открыта инвентаризация")
            }
        }
        else if (Prov = 1)
        {
            Gui, Destroy
            Prov := 0
            LogLine("кнопка скрыта: экран инвентаризации закрыт")
        }
    }
    Sleep, %PollMs%
}
return

SendBlank:
    if (Busy = 1)
        return
    Busy := 1
    AbortSend := 0
    Gosub, LoadArticles
    Busy := 0
return

Esc::
    AbortSend := 1
return

LoadArticles:
    if !InventoryReady()
    {
        LogLine("отправка отменена: нет окна iikoFront или маркера инвентаризации")
        MsgBox, 48, DocFiller, Откройте документ инвентаризации в iikoFront.
        return
    }

    FetchError := ""
    Articles := FetchArticles(FetchError)
    if (FetchError != "")
    {
        LogLine("обновление списка: ERR " . FetchError)
        if FileExist(CacheFile)
        {
            MsgBox, 52, DocFiller, Таблицу прочитать не удалось.`n%FetchError%`n`nВзять артикулы из прошлого кэша?
            IfMsgBox, No
            {
                LogLine("отправка отменена: нет свежего списка")
                return
            }
            Articles := ReadCache()
            LogLine("взят прошлый кэш артикулов")
        }
        else
        {
            MsgBox, 16, DocFiller, Не удалось получить артикулы.`n%FetchError%
            return
        }
    }
    else
    {
        WriteCache(Articles)
        LogLine("обновление списка: OK " . Articles.MaxIndex())
    }

    Count := Articles.MaxIndex()
    if (Count = "")
        Count := 0
    if (Count < 1)
    {
        LogLine("список артикулов пуст")
        MsgBox, 16, DocFiller, Список артикулов пуст.
        return
    }

    if (NeedConfirm = 1)
    {
        MsgBox, 52, DocFiller, Отправить %Count% артикулов в инвентаризацию?`nКоличество будет 1, потом его можно поправить.`nEsc прерывает отправку.
        IfMsgBox, No
        {
            LogLine("отправка отменена пользователем")
            return
        }
    }

    if !InventoryReady()
    {
        LogLine("отправка отменена: экран инвентаризации закрыт до старта")
        MsgBox, 48, DocFiller, Экран инвентаризации закрыт. Отправка не начата.
        return
    }

    WinActivate, %WindowTitle%
    WinWaitActive, %WindowTitle%,, 2
    LogLine("старт отправки: " . Count . " позиций")
    Sent := 0
    Loop, %Count%
    {
        if (AbortSend = 1)
        {
            LogLine("прервано после " . Sent . " из " . Count)
            MsgBox, 48, DocFiller, Отправка прервана. Ушло: %Sent% из %Count%.
            return
        }
        if !InventoryReady()
        {
            LogLine("экран инвентаризации пропал после " . Sent . " из " . Count)
            MsgBox, 48, DocFiller, Экран инвентаризации закрыт. Ушло: %Sent% из %Count%.
            return
        }
        Article := Articles[A_Index]
        Barcode := MakeEan13(Article)
        if (Barcode = "")
        {
            LogLine("пропуск " . A_Index . "/" . Count . " " . Article)
            continue
        }
        WinActivate, %WindowTitle%
        SendInput, %Barcode%{Enter}
        Sent += 1
        LogLine(A_Index . "/" . Count . " " . Article . " " . Barcode)
        Sleep, %SendDelay%
    }
    LogLine("отправлено " . Sent . " из " . Count)
    TrayTip, DocFiller %AppVersion%, Отправлено: %Sent%, 3
return

TrayShowVersion:
    MsgBox, 64, DocFiller, Текущая версия: %AppVersion%
return

TrayUpdate:
    if (Busy = 1)
    {
        MsgBox, 48, DocFiller, Сейчас идёт отправка. Дождитесь окончания или нажмите Esc.
        return
    }
    SilentUpdate := 0
    Gosub, CheckUpdate
return

EnsureAutostart:
    RegRead, CurrentRun, HKCU, Software\Microsoft\Windows\CurrentVersion\Run, DocFiller
    if (CurrentRun != A_ScriptFullPath)
    {
        RegWrite, REG_SZ, HKCU, Software\Microsoft\Windows\CurrentVersion\Run, DocFiller, %A_ScriptFullPath%
        LogLine("автозапуск: " . A_ScriptFullPath)
    }
return

CheckUpdate:
    LogLine("проверка обновления, сейчас " . AppVersion)
    RemoteVersion := ""
    UpdateError := ""
    if !GetRemoteVersion(RemoteVersion, UpdateError)
    {
        LogLine("обновление: ERR " . UpdateError)
        if (SilentUpdate != 1)
            MsgBox, 16, DocFiller, Не удалось проверить обновление.`n%UpdateError%
        return
    }
    if (VersionNumber(RemoteVersion) <= VersionNumber(AppVersion))
    {
        LogLine("обновление: SAME " . RemoteVersion)
        if (SilentUpdate != 1)
            MsgBox, 64, DocFiller, Уже установлена актуальная версия: %AppVersion%
        return
    }
    if !A_IsCompiled
    {
        LogLine("обновление: нужен exe")
        if (SilentUpdate != 1)
            MsgBox, 16, DocFiller, Обновление ставится только для DocFiller.exe.
        return
    }
    Staged := A_ScriptFullPath . ".new"
    if !DownloadFile(UpdateExeUrl, Staged, UpdateError)
    {
        FileDelete, %Staged%
        LogLine("обновление: ERR " . UpdateError)
        if (SilentUpdate != 1)
            MsgBox, 16, DocFiller, Не удалось скачать обновление.`n%UpdateError%
        return
    }
    FileGetSize, StagedSize, %Staged%
    StagedFile := FileOpen(Staged, "r")
    StagedMagic := StagedFile.Read(2)
    StagedFile.Close()
    if (StagedSize < 100000 || StagedMagic != "MZ")
    {
        FileDelete, %Staged%
        LogLine("обновление: ERR скачанный файл не похож на программу")
        if (SilentUpdate != 1)
            MsgBox, 16, DocFiller, Скачанный файл не похож на программу.
        return
    }
    SwapCmd := A_Temp . "\docfiller_swap.cmd"
    FileDelete, %SwapCmd%
    SwapText := "@echo off`r`nping 127.0.0.1 -n 3 >nul`r`nmove /Y """ . Staged . """ """ . A_ScriptFullPath . """`r`nstart """" """ . A_ScriptFullPath . """`r`ndel """ . SwapCmd . """`r`n"
    SwapFile := FileOpen(SwapCmd, "w", "CP866")
    SwapFile.Write(SwapText)
    SwapFile.Close()
    LogLine("обновление: скачана " . RemoteVersion)
    Run, %SwapCmd%,, Hide
    ExitApp
return

TrayExit:
    if (Busy = 1)
    {
        MsgBox, 48, DocFiller, Сейчас идёт отправка. Дождитесь окончания или нажмите Esc.
        return
    }
    LogLine("выход")
    ExitApp
return

InventoryReady()
{
    global WindowTitle, ImageFile

    if !WinExist(WindowTitle)
        return 0
    if !FileExist(ImageFile)
        return 0

    WinGetPos, WinX, WinY, WinW, WinH, %WindowTitle%
    if (WinW < 1 || WinH < 1)
        return 0
    X2 := WinX + WinW
    Y2 := WinY + WinH
    ImageSearch, FoundX, FoundY, %WinX%, %WinY%, %X2%, %Y2%, %ImageFile%
    return (ErrorLevel = 0)
}

MakeEan13(Article)
{
    global Prefix, Suffix
    Body := Prefix . Article . Suffix
    if (StrLen(Body) != 12)
        return ""
    Sum := 0
    Loop, 12
    {
        Digit := SubStr(Body, A_Index, 1)
        if A_Index in 1,3,5,7,9,11
            Sum += Digit
        else
            Sum += Digit * 3
    }
    Check := Mod(10 - Mod(Sum, 10), 10)
    return Body . Check
}

LogLine(Text)
{
    global LogFile
    FormatTime, Stamp,, yyyy-MM-dd HH:mm:ss
    FileAppend, %Stamp% %Text%`n, %LogFile%, UTF-8
}

VersionNumber(Value)
{
    StringReplace, Value, Value, v,, All
    StringSplit, Part, Value, .
    Major := Part1 + 0
    Minor := Part2 + 0
    return Major * 1000 + Minor
}

GetRemoteVersion(ByRef RemoteVersion, ByRef UpdateError)
{
    global ReleaseApi
    Body := ""
    Status := HttpText("GET", ReleaseApi, "", "", Body, UpdateError)
    if (Status != 200)
    {
        if (UpdateError = "")
            UpdateError := "GitHub ответил " . Status
        return 0
    }
    if !RegExMatch(Body, """tag_name""\s*:\s*""v?([^""]+)""", Match)
    {
        UpdateError := "в ответе GitHub нет версии"
        return 0
    }
    RemoteVersion := Match1
    return 1
}

FetchArticles(ByRef FetchError)
{
    global CredFile, SpreadsheetId, SheetName, PadWidth
    Articles := []
    if !FileExist(CredFile)
    {
        FetchError := "рядом с программой нет credentials.json"
        return Articles
    }
    FileRead, CredText, %CredFile%
    if !RegExMatch(CredText, """client_email""\s*:\s*""([^""]+)""", EmailMatch)
    {
        FetchError := "в credentials.json нет client_email"
        return Articles
    }
    if !RegExMatch(CredText, """private_key""\s*:\s*""((?:\\.|[^""\\])*)""", KeyMatch)
    {
        FetchError := "в credentials.json нет private_key"
        return Articles
    }
    PrivateKey := KeyMatch1
    StringReplace, PrivateKey, PrivateKey, \n, `n, All
    Token := GoogleToken(EmailMatch1, PrivateKey, FetchError)
    if (Token = "")
        return Articles

    Range := SheetName . "!A:A"
    Url := "https://sheets.googleapis.com/v4/spreadsheets/" . SpreadsheetId . "/values/" . UriEncode(Range) . "?valueRenderOption=FORMATTED_VALUE&majorDimension=ROWS"
    Headers := "Authorization: Bearer " . Token
    Body := ""
    Loop, 5
    {
        Status := HttpText("GET", Url, Headers, "", Body, FetchError)
        if (Status = 200)
            break
        if (Status = 401 || Status = 403 || A_Index = 5)
        {
            if (FetchError = "")
                FetchError := "таблица ответила " . Status
            return Articles
        }
        Sleep, % A_Index * 1000
    }

    Seen := {}
    Pos := 1
    while (Pos := RegExMatch(Body, """((?:\\.|[^""\\])*)""", Cell, Pos))
    {
        Pos += StrLen(Cell)
        Value := Cell1
        StringReplace, Value, Value, %A_Space%, , All
        if Value is not digit
            continue
        while (StrLen(Value) < PadWidth)
            Value := "0" . Value
        if (Seen[Value])
            continue
        Seen[Value] := 1
        Articles.Push(Value)
    }
    if (Articles.MaxIndex() = "")
        FetchError := "в таблице нет ни одного числового артикула"
    return Articles
}

GoogleToken(Email, PrivateKey, ByRef FetchError)
{
    Now := UnixTime()
    Exp := Now + 3600
    Header := "{""alg"":""RS256"",""typ"":""JWT""}"
    Claim := "{""iss"":""" . Email . """,""scope"":""https://www.googleapis.com/auth/spreadsheets.readonly"",""aud"":""https://oauth2.googleapis.com/token"",""iat"":" . Now . ",""exp"":" . Exp . "}"
    SigningInput := B64UrlText(Header) . "." . B64UrlText(Claim)
    Signature := RsaSign(SigningInput, PrivateKey, FetchError)
    if (Signature = "")
        return ""
    Assertion := SigningInput . "." . Signature
    Form := "grant_type=" . UriEncode("urn:ietf:params:oauth:grant-type:jwt-bearer") . "&assertion=" . UriEncode(Assertion)
    Body := ""
    Status := HttpText("POST", "https://oauth2.googleapis.com/token", "Content-Type: application/x-www-form-urlencoded", Form, Body, FetchError)
    if (Status != 200)
    {
        if (FetchError = "")
            FetchError := "Google не выдал доступ, код " . Status
        return ""
    }
    if !RegExMatch(Body, """access_token""\s*:\s*""([^""]+)""", TokenMatch)
    {
        FetchError := "Google не вернул access_token"
        return ""
    }
    return TokenMatch1
}

UnixTime()
{
    Stamp := A_NowUTC
    EnvSub, Stamp, 19700101000000, Seconds
    return Stamp
}

HttpText(Method, Url, Headers, Body, ByRef ResponseText, ByRef ErrorText)
{
    ResponseText := ""
    ErrorText := ""
    try
    {
        Req := ComObjCreate("WinHttp.WinHttpRequest.5.1")
        Req.SetTimeouts(10000, 10000, 20000, 60000)
        Req.Open(Method, Url, false)
        Req.SetRequestHeader("User-Agent", "DocFiller")
        if (Headers != "")
        {
            Loop, Parse, Headers, `n, `r
            {
                if (A_LoopField = "")
                    continue
                Sep := InStr(A_LoopField, ":")
                Req.SetRequestHeader(Trim(SubStr(A_LoopField, 1, Sep - 1)), Trim(SubStr(A_LoopField, Sep + 1)))
            }
        }
        if (Body != "")
            Req.Send(Body)
        else
            Req.Send()
        ResponseText := Req.ResponseText
        return Req.Status
    }
    catch Err
    {
        ErrorText := Err.Message
        return 0
    }
}

DownloadFile(Url, Path, ByRef ErrorText)
{
    ErrorText := ""
    try
    {
        Req := ComObjCreate("WinHttp.WinHttpRequest.5.1")
        Req.SetTimeouts(10000, 10000, 20000, 120000)
        Req.Open("GET", Url, false)
        Req.SetRequestHeader("User-Agent", "DocFiller")
        Req.Send()
        if (Req.Status != 200)
        {
            ErrorText := "скачивание ответило " . Req.Status
            return 0
        }
        Stream := ComObjCreate("ADODB.Stream")
        Stream.Type := 1
        Stream.Open()
        Stream.Write(Req.ResponseBody)
        Stream.SaveToFile(Path, 2)
        Stream.Close()
        return 1
    }
    catch Err
    {
        ErrorText := Err.Message
        return 0
    }
}

UriEncode(Text)
{
    Encoded := ""
    Loop, Parse, Text
    {
        Char := A_LoopField
        Code := Asc(Char)
        if (Char ~= "[0-9A-Za-z\-_.~]")
            Encoded .= Char
        else
            Encoded .= "%" . Format("{:02X}", Code)
    }
    return Encoded
}

B64UrlText(Text)
{
    Len := StrPut(Text, "UTF-8") - 1
    VarSetCapacity(Buf, Len)
    StrPut(Text, &Buf, "UTF-8")
    return B64UrlBin(&Buf, Len)
}

B64UrlBin(Ptr, Len)
{
    Flags := 0x1 | 0x40000000
    Size := 0
    DllCall("crypt32\CryptBinaryToString", "Ptr", Ptr, "UInt", Len, "UInt", Flags, "Ptr", 0, "UIntP", Size)
    VarSetCapacity(Out, Size * 2)
    DllCall("crypt32\CryptBinaryToString", "Ptr", Ptr, "UInt", Len, "UInt", Flags, "Str", Out, "UIntP", Size)
    StringReplace, Out, Out, +, -, All
    StringReplace, Out, Out, /, _, All
    StringReplace, Out, Out, =, , All
    StringReplace, Out, Out, `r, , All
    StringReplace, Out, Out, `n, , All
    return Out
}

RsaSign(Text, PrivateKey, ByRef ErrorText)
{
    ErrorText := ""
    if !PemToBlob(PrivateKey, Blob, BlobLen)
    {
        ErrorText := "не удалось прочитать ключ Google"
        return ""
    }
    Len := StrPut(Text, "UTF-8") - 1
    VarSetCapacity(Data, Len)
    StrPut(Text, &Data, "UTF-8")
    if !Sha256(&Data, Len, Hash)
    {
        ErrorText := "не удалось подписать запрос"
        return ""
    }

    Alg := 0
    Key := 0
    Status := DllCall("bcrypt\BCryptOpenAlgorithmProvider", "PtrP", Alg, "WStr", "RSA", "Ptr", 0, "UInt", 0, "UInt")
    if (Status != 0)
    {
        ErrorText := "Windows не открыл RSA"
        return ""
    }
    Status := DllCall("bcrypt\BCryptImportKeyPair", "Ptr", Alg, "Ptr", 0, "WStr", "RSAPRIVATEBLOB", "PtrP", Key, "Ptr", &Blob, "UInt", BlobLen, "UInt", 0, "UInt")
    if (Status != 0)
    {
        DllCall("bcrypt\BCryptCloseAlgorithmProvider", "Ptr", Alg, "UInt", 0)
        ErrorText := "Windows не принял ключ Google"
        return ""
    }

    VarSetCapacity(Pad, A_PtrSize, 0)
    ShaName := "SHA256"
    NumPut(&ShaName, Pad, 0, "Ptr")
    SigLen := 0
    DllCall("bcrypt\BCryptSignHash", "Ptr", Key, "Ptr", &Pad, "Ptr", &Hash, "UInt", 32, "Ptr", 0, "UInt", 0, "UIntP", SigLen, "UInt", 2, "UInt")
    VarSetCapacity(Sig, SigLen)
    Status := DllCall("bcrypt\BCryptSignHash", "Ptr", Key, "Ptr", &Pad, "Ptr", &Hash, "UInt", 32, "Ptr", &Sig, "UInt", SigLen, "UIntP", SigLen, "UInt", 2, "UInt")
    DllCall("bcrypt\BCryptDestroyKey", "Ptr", Key)
    DllCall("bcrypt\BCryptCloseAlgorithmProvider", "Ptr", Alg, "UInt", 0)
    if (Status != 0)
    {
        ErrorText := "подпись запроса не удалась"
        return ""
    }
    return B64UrlBin(&Sig, SigLen)
}

Sha256(Ptr, Len, ByRef Hash)
{
    Prov := 0
    HashHandle := 0
    if !DllCall("advapi32\CryptAcquireContext", "PtrP", Prov, "Ptr", 0, "Ptr", 0, "UInt", 24, "UInt", 0xF0000000)
        return 0
    if !DllCall("advapi32\CryptCreateHash", "Ptr", Prov, "UInt", 0x800C, "Ptr", 0, "UInt", 0, "PtrP", HashHandle)
    {
        DllCall("advapi32\CryptReleaseContext", "Ptr", Prov, "UInt", 0)
        return 0
    }
    DllCall("advapi32\CryptHashData", "Ptr", HashHandle, "Ptr", Ptr, "UInt", Len, "UInt", 0)
    VarSetCapacity(Hash, 32)
    HashLen := 32
    Ok := DllCall("advapi32\CryptGetHashParam", "Ptr", HashHandle, "UInt", 2, "Ptr", &Hash, "UIntP", HashLen, "UInt", 0)
    DllCall("advapi32\CryptDestroyHash", "Ptr", HashHandle)
    DllCall("advapi32\CryptReleaseContext", "Ptr", Prov, "UInt", 0)
    return Ok
}

PemToBlob(Pem, ByRef Blob, ByRef BlobLen)
{
    Body := Pem
    Body := RegExReplace(Body, "-----[^-]+-----", "")
    Body := RegExReplace(Body, "\s+", "")
    if !B64Decode(Body, Der, DerLen)
        return 0
    Pos := 0
    if (AsnTake(Der, DerLen, Pos, 0x30) < 1)
        return 0
    VerLen := AsnTake(Der, DerLen, Pos, 0x02)
    if (VerLen < 1)
        return 0
    Pos += VerLen
    AlgLen := AsnTake(Der, DerLen, Pos, 0x30)
    if (AlgLen < 1)
        return 0
    Pos += AlgLen
    OctLen := AsnTake(Der, DerLen, Pos, 0x04)
    if (OctLen < 1)
        return 0
    if (AsnTake(Der, DerLen, Pos, 0x30) < 1)
        return 0
    Numbers := []
    Loop, 6
    {
        IntLen := AsnTake(Der, DerLen, Pos, 0x02)
        if (IntLen < 1)
            return 0
        Start := Pos
        while (IntLen > 1 && NumGet(Der, Start, "UChar") = 0)
        {
            Start += 1
            IntLen -= 1
        }
        Numbers.Push({Start: Start, Len: IntLen})
        Pos += IntLen + (Start - Pos)
    }

    Mod := Numbers[2]
    Exp := Numbers[3]
    P1 := Numbers[5]
    P2 := Numbers[6]
    BlobLen := 24 + Exp.Len + Mod.Len + P1.Len + P2.Len
    VarSetCapacity(Blob, BlobLen, 0)
    NumPut(0x32415352, Blob, 0, "UInt")
    NumPut(Mod.Len * 8, Blob, 4, "UInt")
    NumPut(Exp.Len, Blob, 8, "UInt")
    NumPut(Mod.Len, Blob, 12, "UInt")
    NumPut(P1.Len, Blob, 16, "UInt")
    NumPut(P2.Len, Blob, 20, "UInt")
    Offset := 24
    Offset := CopyBytes(Blob, Offset, Der, Exp.Start, Exp.Len)
    Offset := CopyBytes(Blob, Offset, Der, Mod.Start, Mod.Len)
    Offset := CopyBytes(Blob, Offset, Der, P1.Start, P1.Len)
    CopyBytes(Blob, Offset, Der, P2.Start, P2.Len)
    return 1
}

CopyBytes(ByRef Dest, DestOff, ByRef Src, SrcOff, Len)
{
    Loop, %Len%
        NumPut(NumGet(Src, SrcOff + A_Index - 1, "UChar"), Dest, DestOff + A_Index - 1, "UChar")
    return DestOff + Len
}

AsnTake(ByRef Der, DerLen, ByRef Pos, Tag)
{
    if (Pos >= DerLen || NumGet(Der, Pos, "UChar") != Tag)
        return -1
    Pos += 1
    if (Pos >= DerLen)
        return -1
    First := NumGet(Der, Pos, "UChar")
    Pos += 1
    if (First < 128)
        return First
    Count := First & 127
    Len := 0
    Loop, %Count%
    {
        if (Pos >= DerLen)
            return -1
        Len := (Len << 8) | NumGet(Der, Pos, "UChar")
        Pos += 1
    }
    return Len
}

B64Decode(Text, ByRef Out, ByRef OutLen)
{
    Flags := 0x1
    Size := 0
    if !DllCall("crypt32\CryptStringToBinary", "Str", Text, "UInt", 0, "UInt", Flags, "Ptr", 0, "UIntP", Size, "Ptr", 0, "Ptr", 0)
        return 0
    VarSetCapacity(Out, Size)
    if !DllCall("crypt32\CryptStringToBinary", "Str", Text, "UInt", 0, "UInt", Flags, "Ptr", &Out, "UIntP", Size, "Ptr", 0, "Ptr", 0)
        return 0
    OutLen := Size
    return 1
}

ReadCache()
{
    global CacheFile
    Articles := []
    Loop, Read, %CacheFile%
    {
        Line := Trim(A_LoopReadLine)
        if (Line != "")
            Articles.Push(Line)
    }
    return Articles
}

WriteCache(Articles)
{
    global CacheFile
    FileDelete, %CacheFile%
    Text := ""
    Loop, % Articles.MaxIndex()
        Text .= Articles[A_Index] . "`n"
    FileAppend, %Text%, %CacheFile%, UTF-8
}
