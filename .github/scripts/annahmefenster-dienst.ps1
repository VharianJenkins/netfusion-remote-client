# NetFusion Remote: Prüft die Gegenstelle des Annahmefensters mit den Rechten, die es im Betrieb gibt:
# Der Dienst läuft als SYSTEM, das Annahmefenster als Benutzer. Geplante Aufgaben starten dafür die
# Bausteine aus src/ipc/cm_tests.rs. Läuft nur auf GitHub, nie auf einem eigenen PC.
param([Parameter(Mandatory)][string]$Programm)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'Nur für GitHub Actions' }

$ordner = Join-Path $env:RUNNER_TEMP "nf-cm-$([guid]::NewGuid())"
New-Item -ItemType Directory $ordner | Out-Null
$kopie = Join-Path $ordner 'anderes-programm.exe'
Copy-Item $Programm $kopie
$aufgaben = [Collections.Generic.List[string]]::new()

# Konto ohne Administratorrechte. Es gilt nur für diesen Lauf, das zufällige Kennwort wird nirgends ausgegeben.
$standardkonto = "nfcm$(Get-Random -Maximum 99999)"
$kennwort = [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(24)) + 'aA1!'
New-LocalUser $standardkonto -Password (ConvertTo-SecureString $kennwort -AsPlainText -Force) | Out-Null
# Leistungsprotokollbenutzer: Diese Gruppe darf geplante Aufgaben ausführen, ist aber nicht Administrator
foreach ($gruppe in 'S-1-5-32-545', 'S-1-5-32-559') {
    Add-LocalGroupMember -SID $gruppe -Member $standardkonto -ErrorAction SilentlyContinue
}
icacls $ordner /grant "${standardkonto}:(OI)(CI)M" "${env:USERNAME}:(OI)(CI)M" | Out-Null
icacls $Programm /grant "${standardkonto}:RX" "${env:USERNAME}:RX" | Out-Null

function New-Befehl($name, $exe, $test, $variable, $pipe) {
    $datei = Join-Path $ordner "$name.cmd"
    @(
        '@echo off'
        "set `"PATH=$env:PATH`""
        "set `"$variable=$pipe`""
        "`"$exe`" --exact ipc::cm_tests::$test --nocapture > `"$ordner\$name.log`" 2>&1"
    ) | Set-Content -Encoding oem $datei
    $datei
}

function Start-Als($wer, $name, $datei) {
    if ($wer -eq 'Runner') {
        Start-Process cmd.exe -ArgumentList '/c', "`"$datei`"" -WindowStyle Hidden
        return
    }
    if ($wer -eq 'Eingeschränkt') {
        # Dasselbe Konto in derselben Windows-Sitzung, aber ohne Administratorrechte
        runas.exe /trustlevel:0x20000 "cmd.exe /c $datei" | Out-Null
        return
    }
    $aktion = New-ScheduledTaskAction -Execute 'cmd.exe' -Argument "/c `"$datei`""
    $aufgaben.Add("nf-cm-$name")
    if ($wer -eq 'Standard') {
        Register-ScheduledTask -TaskName "nf-cm-$name" -Action $aktion -User "$env:COMPUTERNAME\$standardkonto" `
            -Password $kennwort -RunLevel Limited | Out-Null
        Start-ScheduledTask -TaskName "nf-cm-$name"
        return
    }
    $benutzer = "$env:USERDOMAIN\$env:USERNAME"
    $konto = switch ($wer) {
        'SYSTEM' { New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest }
        'Benutzer' { New-ScheduledTaskPrincipal -UserId $benutzer -LogonType S4U -RunLevel Limited }
        'Administrator' { New-ScheduledTaskPrincipal -UserId $benutzer -LogonType S4U -RunLevel Highest }
    }
    Register-ScheduledTask -TaskName "nf-cm-$name" -Action $aktion -Principal $konto | Out-Null
    Start-ScheduledTask -TaskName "nf-cm-$name"
}

function Wait-Text($name, $muster) {
    $log = Join-Path $ordner "$name.log"
    foreach ($i in 1..300) {
        $text = if (Test-Path $log) { Get-Content -Raw $log }
        if ($text -match $muster) { return $text }
        Start-Sleep -Milliseconds 200
    }
    throw "$name ohne Ergebnis: $text"
}

function Get-Zeile($text) { ($text -split "`r?`n" | Where-Object { $_ -match 'Sitzung' }) -replace '^.*(?=Sitzung)' }

# Fremd: Vorher öffnet der Runner in seiner Windows-Sitzung ein Fenster unter dem Namen aus dem Betrieb
$faelle = @(
    @{ Name = 'dienst-eigenes';           Server = 'SYSTEM';        Fenster = 'Benutzer'; Exe = $Programm; Soll = 'angenommen' }
    @{ Name = 'dienst-anderes';           Server = 'SYSTEM';        Fenster = 'Benutzer'; Exe = $kopie;    Soll = 'abgelehnt' }
    @{ Name = 'dienst-andere-sitzung';    Server = 'SYSTEM';        Fenster = 'Runner';   Exe = $Programm; Soll = 'abgelehnt' }
    @{ Name = 'dienst-standardkonto';     Server = 'SYSTEM';        Fenster = 'Standard'; Exe = $Programm; Soll = 'angenommen' }
    @{ Name = 'dienst-standard-anderes';  Server = 'SYSTEM';        Fenster = 'Standard'; Exe = $kopie;    Soll = 'abgelehnt' }
    @{ Name = 'portabel-eigenes';         Server = 'Benutzer';      Fenster = 'Benutzer'; Exe = $Programm; Soll = 'angenommen' }
    @{ Name = 'portabel-anderes';         Server = 'Benutzer';      Fenster = 'Benutzer'; Exe = $kopie;    Soll = 'abgelehnt' }
    @{ Name = 'portabel-standardkonto';   Server = 'Standard';      Fenster = 'Standard'; Exe = $Programm; Soll = 'angenommen' }
    @{ Name = 'portabel-rechte';          Server = 'Administrator'; Fenster = 'Standard'; Exe = $Programm; Soll = 'abgelehnt' }
    @{ Name = 'portabel-weniger-rechte';  Server = 'Runner';        Fenster = 'Eingeschränkt'; Exe = $Programm; Soll = 'abgelehnt' }
    @{ Name = 'dienst-benutzerwechsel';   Server = 'SYSTEM';        Fenster = 'Standard'; Exe = $Programm; Soll = 'angenommen'; Fremd = $true }
)
# Woran die Rechte und Sitzungen der Prozesse zu erkennen sind
$merkmal = @{
    SYSTEM        = 'SYSTEM true'
    Benutzer      = 'SYSTEM false'
    Administrator = 'SYSTEM false, erhoeht Some\(true\)'
    Standard      = 'SYSTEM false, erhoeht Some\(false\)'
    Eingeschränkt = 'SYSTEM false, erhoeht Some\(false\)'
    Runner        = 'SYSTEM false, erhoeht Some\(true\)'
}
function Get-Sitzung($zeile) { [regex]::Match($zeile, 'Sitzung (\w+\(\d+\))').Groups[1].Value }

$fehler = 0
try {
    foreach ($fall in $faelle) {
        $name = $fall.Name
        $pipe = if ($fall.Fremd) { 'betrieb' } else { "\\.\pipe\nf-cm-test-$([guid]::NewGuid())" }
        try {
            "$name"
            $anderes = if ($fall.Fremd) {
                Start-Als 'Runner' "$name-anderes" (New-Befehl "$name-anderes" $Programm 'stellt_die_pipe' 'NF_TEST_CM_PIPE' $pipe)
                Get-Zeile (Wait-Text "$name-anderes" 'Sitzung.* bereit|panicked')
            }
            if ($anderes) { "  Anderes: $anderes" }
            Start-Als $fall.Fenster "$name-fenster" (New-Befehl "$name-fenster" $fall.Exe 'stellt_die_pipe' 'NF_TEST_CM_PIPE' $pipe)
            $fenster = Get-Zeile (Wait-Text "$name-fenster" 'Sitzung.* bereit|panicked')
            "  Fenster: $fenster"
            Start-Als $fall.Server "$name-server" (New-Befehl "$name-server" $Programm 'verbindet_sich_mit_der_pipe' 'NF_TEST_CM_CLIENT' $pipe)
            $server = Get-Zeile (Wait-Text "$name-server" 'Ergebnis: \w+|panicked')
            "  Server:  $server, erwartet: $($fall.Soll)"

            if ($server -notmatch "Ergebnis: $($fall.Soll)") { throw 'anderes Ergebnis als erwartet' }
            if ($fenster -notmatch $merkmal[$fall.Fenster] -or $server -notmatch $merkmal[$fall.Server]) {
                throw 'Prozess läuft mit anderen Rechten als vorgesehen'
            }
            $gleich = (Get-Sitzung $fenster) -eq (Get-Sitzung $server)
            if ($gleich -eq ($name -eq 'dienst-andere-sitzung')) { throw 'Windows-Sitzungen passen nicht zum Fall' }
            if ($anderes -and (Get-Sitzung $anderes) -eq (Get-Sitzung $server)) { throw 'Das andere Fenster ist in derselben Sitzung' }
        } catch {
            "::error::${name}: $_"
            Get-ChildItem $ordner -Filter "$name-*.log" | ForEach-Object { "--- $($_.Name)"; Get-Content $_ }
            $fehler++
        }
    }
} finally {
    foreach ($aufgabe in $aufgaben) {
        Stop-ScheduledTask -TaskName $aufgabe -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $aufgabe -Confirm:$false -ErrorAction SilentlyContinue
    }
    Remove-LocalUser $standardkonto -ErrorAction SilentlyContinue
}
if ($fehler) { throw "$fehler Fall/Fälle fehlgeschlagen" }
'Alle Fälle wie erwartet'
