# Long-running serial console capture (T47): connects to com-bridge.ps1's read-only viewer port and appends
# every console line, prefixed with the PC's local time, to a log file. Never writes to the box. Reconnects if
# the bridge restarts. Stops after -Hours (default 24) or Ctrl+C.
# Start:  powershell -ExecutionPolicy Bypass -File serial-capture.ps1 -Log C:\path\console.log [-Hours 24]
param([Parameter(Mandatory)][string]$Log, [double]$Hours = 24, [int]$ViewPort = 3333)

$end = (Get-Date).AddHours($Hours)
$enc = [Text.Encoding]::ASCII
function Write-Line([string]$s) {
    $s = ($s -replace "`e\[[0-9;?]*[A-Za-z]", '' -replace '[^\x09\x20-\x7e]', '').TrimEnd()
    if ($s) { Add-Content -Path $Log -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $s" -Encoding ascii }
}
Write-Line "[capture] start, until $($end.ToString('yyyy-MM-dd HH:mm'))"
$buf = New-Object byte[] 4096
while ((Get-Date) -lt $end) {
    try {
        $c = New-Object Net.Sockets.TcpClient('127.0.0.1', $ViewPort); $s = $c.GetStream(); $s.ReadTimeout = 1000
        Write-Line '[capture] connected to the bridge'
        $line = ''
        while ((Get-Date) -lt $end -and $c.Connected) {
            try { $n = $s.Read($buf, 0, $buf.Length) } catch [System.IO.IOException] { continue }
            if ($n -le 0) { break }
            $line += $enc.GetString($buf, 0, $n)
            $parts = $line -split "`r`n|`n|`r"
            for ($i = 0; $i -lt $parts.Count - 1; $i++) { Write-Line $parts[$i] }
            $line = $parts[-1]
            if ($line.Length -gt 2000) { Write-Line $line; $line = '' }
        }
        if ($line) { Write-Line $line }
        $c.Close(); Write-Line '[capture] bridge connection closed'
    } catch { Write-Line "[capture] no bridge on port ${ViewPort}: $($_.Exception.Message)" }
    Start-Sleep 5
}
Write-Line '[capture] end'
