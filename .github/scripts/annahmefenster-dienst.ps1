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
    $benutzer = "$env:USERDOMAIN\$env:USERNAME"
    $konto = switch ($wer) {
        'SYSTEM' { New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest }
        'Benutzer' { New-ScheduledTaskPrincipal -UserId $benutzer -LogonType S4U -RunLevel Limited }
        'Administrator' { New-ScheduledTaskPrincipal -UserId $benutzer -LogonType S4U -RunLevel Highest }
    }
    $aktion = New-ScheduledTaskAction -Execute 'cmd.exe' -Argument "/c `"$datei`""
    Register-ScheduledTask -TaskName "nf-cm-$name" -Action $aktion -Principal $konto | Out-Null
    $aufgaben.Add("nf-cm-$name")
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

$faelle = @(
    @{ Name = 'dienst-eigenes';        Server = 'SYSTEM';        Fenster = 'Benutzer'; Exe = $Programm; Soll = 'angenommen' }
    @{ Name = 'dienst-anderes';        Server = 'SYSTEM';        Fenster = 'Benutzer'; Exe = $kopie;    Soll = 'abgelehnt' }
    @{ Name = 'dienst-andere-sitzung'; Server = 'SYSTEM';        Fenster = 'Runner';   Exe = $Programm; Soll = 'abgelehnt' }
    @{ Name = 'portabel-eigenes';      Server = 'Benutzer';      Fenster = 'Benutzer'; Exe = $Programm; Soll = 'angenommen' }
    @{ Name = 'portabel-anderes';      Server = 'Benutzer';      Fenster = 'Benutzer'; Exe = $kopie;    Soll = 'abgelehnt' }
    @{ Name = 'portabel-rechte';       Server = 'Administrator'; Fenster = 'Benutzer'; Exe = $Programm; Soll = 'abgelehnt' }
)
$fehler = 0
try {
    foreach ($fall in $faelle) {
        $name = $fall.Name
        $pipe = "\\.\pipe\nf-cm-$([guid]::NewGuid())"
        Start-Als $fall.Fenster "$name-fenster" (New-Befehl "$name-fenster" $fall.Exe 'stellt_die_pipe' 'NF_TEST_CM_PIPE' $pipe)
        $fenster = Get-Zeile (Wait-Text "$name-fenster" 'Sitzung.* bereit')
        Start-Als $fall.Server "$name-server" (New-Befehl "$name-server" $Programm 'verbindet_sich_mit_der_pipe' 'NF_TEST_CM_CLIENT' $pipe)
        $server = Get-Zeile (Wait-Text "$name-server" 'Ergebnis: \w+|panicked')
        "$name"
        "  Fenster: $fenster"
        "  Server:  $server, erwartet: $($fall.Soll)"
        # Ob ein Fall hier nachstellbar ist, hängt von Sitzung und Rechten auf dem Runner ab
        $sitzung = { param($zeile) [regex]::Match($zeile, 'Sitzung (\w+\(\d+\))').Groups[1].Value }
        if ($name -eq 'dienst-andere-sitzung' -and (& $sitzung $fenster) -eq (& $sitzung $server)) {
            '  nicht nachstellbar: Runner und Dienst sind in derselben Sitzung'
        } elseif ($name -eq 'portabel-rechte' -and $fenster -match 'erhoeht Some\(true\)') {
            '  nicht nachstellbar: Der Benutzer hat hier immer Administratorrechte'
        } elseif ($server -notmatch "Ergebnis: $($fall.Soll)") {
            "::error::${name}: anderes Ergebnis als erwartet"
            Get-Content (Join-Path $ordner "$name-server.log")
            $fehler++
        }
    }
} finally {
    foreach ($aufgabe in $aufgaben) {
        Stop-ScheduledTask -TaskName $aufgabe -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $aufgabe -Confirm:$false -ErrorAction SilentlyContinue
    }
}
if ($fehler) { throw "$fehler Fall/Fälle fehlgeschlagen" }
'Alle nachstellbaren Fälle wie erwartet'
