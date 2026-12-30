; DocFiller v0.10
; Заполняет бланк инвентаризации в iikoFront.
; Кнопка видна только если открыто окно кассы и на экране найден маркер инвентаризации.
; Нужны: AutoHotkey 1.1, Python 3, credentials.json, Картинка.png, config.ini

#NoEnv
#SingleInstance Force
#Persistent
SetWorkingDir %A_ScriptDir%
CoordMode, Pixel, Screen
SendMode, Input
SetKeyDelay, -1, 0
SetTitleMatchMode, 2

AppVersion = 0.10
IniRead, UpdateUrl, config.ini, script, update_url, https://github.com/tsyndra/docfiller/releases/latest/download/DocFiller.zip
IniRead, ReleaseApi, config.ini, script, release_api, https://api.github.com/repos/tsyndra/docfiller/releases/latest
IniRead, UpdateStatus, config.ini, script, update_status, update_status.txt
IniRead, WindowTitle, config.ini, script, window, iikoFront
IniRead, ImageFile, config.ini, script, image, Картинка.png
IniRead, CacheFile, config.ini, script, cache, articles_cache.txt
IniRead, StatusFile, config.ini, script, status, fetch_status.txt
IniRead, LogFile, config.ini, script, log, docfiller.log
IniRead, PythonCmd, config.ini, script, python, python
IniRead, SearchInWindow, config.ini, script, search_in_window, 1
IniRead, SearchX1, config.ini, script, search_x1, 0
IniRead, SearchY1, config.ini, script, search_y1, 0
IniRead, SearchX2, config.ini, script, search_x2, 150
IniRead, SearchY2, config.ini, script, search_y2, 150
IniRead, PollMs, config.ini, script, poll_ms, 100
IniRead, SendDelay, config.ini, script, send_delay_ms, 120
IniRead, NeedConfirm, config.ini, script, confirm, 1
IniRead, Prefix, config.ini, barcode, prefix, 20
IniRead, Suffix, config.ini, barcode, suffix, 00010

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

    RunWait, %PythonCmd% fetch_articles.py,, Hide
    FileRead, StatusText, %StatusFile%
    StatusText := Trim(StatusText)
    LogLine("обновление списка: " . StatusText)
    if (SubStr(StatusText, 1, 2) != "OK")
    {
        if FileExist(CacheFile)
        {
            MsgBox, 52, DocFiller, Таблицу прочитать не удалось.`n%StatusText%`n`nВзять артикулы из прошлого кэша?
            IfMsgBox, No
            {
                LogLine("отправка отменена: нет свежего списка")
                return
            }
            LogLine("взят прошлый кэш артикулов")
        }
        else
        {
            MsgBox, 16, DocFiller, Не удалось получить артикулы.`n%StatusText%
            return
        }
    }

    Articles := []
    Loop, Read, %CacheFile%
    {
        Line := Trim(A_LoopReadLine)
        if (Line != "")
            Articles.Push(Line)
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
    if !FileExist(A_ScriptDir . "\update.ps1")
    {
        LogLine("обновление пропущено: нет update.ps1")
        return
    }
    LogLine("проверка обновления, сейчас " . AppVersion)
    RunWait, powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%A_ScriptDir%\update.ps1" -LocalVersion "%AppVersion%" -TargetDir "%A_ScriptDir%" -RunningPath "%A_ScriptFullPath%" -ReleaseApi "%ReleaseApi%" -UpdateUrl "%UpdateUrl%",, Hide
    if !FileExist(UpdateStatus)
    {
        LogLine("обновление: нет ответа")
        if (SilentUpdate != 1)
            MsgBox, 16, DocFiller, Не удалось проверить обновление.
        return
    }
    FileRead, UpdateText, %UpdateStatus%
    UpdateText := Trim(UpdateText)
    LogLine("обновление: " . UpdateText)
    if (SubStr(UpdateText, 1, 11) = "UPDATED_EXE")
    {
        Run, %A_ScriptDir%\update_swap.cmd, %A_ScriptDir%, Hide
        ExitApp
    }
    if (SubStr(UpdateText, 1, 7) = "UPDATED")
    {
        Reload
        return
    }
    if (SilentUpdate = 1)
        return
    if (SubStr(UpdateText, 1, 4) = "SAME")
    {
        MsgBox, 64, DocFiller, Уже установлена актуальная версия: %AppVersion%
        return
    }
    MsgBox, 16, DocFiller, Не удалось обновить.`n%UpdateText%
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
    global WindowTitle, ImageFile, SearchInWindow
    global SearchX1, SearchY1, SearchX2, SearchY2

    if !WinExist(WindowTitle)
        return 0
    if !FileExist(ImageFile)
        return 0

    if (SearchInWindow = 1)
    {
        WinGetPos, WinX, WinY, WinW, WinH, %WindowTitle%
        if (WinW < 1 || WinH < 1)
            return 0
        X1 := WinX
        Y1 := WinY
        X2 := WinX + WinW
        Y2 := WinY + WinH
    }
    else
    {
        X1 := SearchX1
        Y1 := SearchY1
        X2 := SearchX2
        Y2 := SearchY2
    }

    ImageSearch, FoundX, FoundY, %X1%, %Y1%, %X2%, %Y2%, %ImageFile%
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
