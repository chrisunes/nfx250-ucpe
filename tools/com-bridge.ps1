# COM3 sharing bridge for the NFX250 console.
#   Viewer port 127.0.0.1:3333  - PuTTY (Raw). Read-only, unless the flag file below exists.
#   Control port 127.0.0.1:3334 - Claude. Can always write.
#   Flag file: allow-user-write.flag next to this script. Present = viewer input goes to the box.
# Start:  powershell -ExecutionPolicy Bypass -File com-bridge.ps1 [-Baud 9600]
param([string]$Port = 'COM3', [int]$Baud = 9600, [int]$ViewPort = 3333, [int]$CtlPort = 3334)

$flag = Join-Path $PSScriptRoot 'allow-user-write.flag'
$sp = New-Object System.IO.Ports.SerialPort $Port, $Baud, 'None', 8, 'One'
$sp.DtrEnable = $true; $sp.RtsEnable = $true; $sp.ReadTimeout = 1
$sp.Open()
$lo = [System.Net.IPAddress]::Loopback
$lv = New-Object System.Net.Sockets.TcpListener $lo, $ViewPort; $lv.Start()
$lc = New-Object System.Net.Sockets.TcpListener $lo, $CtlPort;  $lc.Start()
$clients = New-Object System.Collections.ArrayList
Write-Host "Bridge: $Port @ $Baud  viewer=127.0.0.1:$ViewPort (read-only)  control=127.0.0.1:$CtlPort"
Write-Host "Viewer write is $(if (Test-Path $flag) {'ON'} else {'OFF'}). Ctrl+C to stop."
$buf = New-Object byte[] 4096
$lastFlag = Test-Path $flag

function Send-All([byte[]]$data, [int]$n) {
    foreach ($c in @($clients)) {
        try { $c.S.Write($data, 0, $n) } catch { $c.T.Close(); [void]$clients.Remove($c) }
    }
}
function Send-Viewers([string]$msg) {
    $b = [Text.Encoding]::ASCII.GetBytes("`r`n[bridge] $msg`r`n")
    foreach ($c in @($clients)) { if (-not $c.Ctl) { try { $c.S.Write($b, 0, $b.Length) } catch {} } }
}

try {
    while ($true) {
        foreach ($l in @(@{L = $lv; Ctl = $false }, @{L = $lc; Ctl = $true })) {
            while ($l.L.Pending()) {
                $t = $l.L.AcceptTcpClient(); $t.NoDelay = $true
                $o = [pscustomobject]@{ T = $t; S = $t.GetStream(); Ctl = $l.Ctl }
                [void]$clients.Add($o)
                Write-Host "$(Get-Date -Format HH:mm:ss) $(if ($o.Ctl) {'control'} else {'viewer'}) connected"
                if (-not $o.Ctl) {
                    $m = [Text.Encoding]::ASCII.GetBytes("[bridge] connected to $Port @ $Baud, read-only until Claude asks you to type`r`n")
                    $o.S.Write($m, 0, $m.Length)
                }
            }
        }
        $f = Test-Path $flag
        if ($f -ne $lastFlag) { Send-Viewers $(if ($f) { 'YOU MAY TYPE NOW' } else { 'read-only again' }); $lastFlag = $f }

        $n = $sp.BytesToRead
        if ($n -gt 0) { $n = $sp.Read($buf, 0, [Math]::Min($n, $buf.Length)); Send-All $buf $n }

        foreach ($c in @($clients)) {
            try {
                if (-not $c.T.Connected) { throw 'gone' }
                if ($c.T.Available -gt 0) {
                    $k = $c.S.Read($buf, 0, [Math]::Min($c.T.Available, $buf.Length))
                    if ($k -le 0) { throw 'gone' }
                    if ($c.Ctl -or $f) { $sp.Write($buf, 0, $k) }
                }
            } catch { $c.T.Close(); [void]$clients.Remove($c) }
        }
        Start-Sleep -Milliseconds 15
    }
} finally {
    foreach ($c in @($clients)) { $c.T.Close() }
    $lv.Stop(); $lc.Stop(); $sp.Close()
}
