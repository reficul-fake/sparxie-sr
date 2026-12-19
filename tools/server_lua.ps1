param(
    [ValidateSet('status','events','load','unload','reload','enable','disable','eval')]
    [string]$Action = 'status',
    [string]$Value = '',
    [string]$Peer = '',
    [UInt64]$After = 0,
    [string]$BaseUrl = 'http://127.0.0.1:23302'
)
$ErrorActionPreference = 'Stop'
if ($Action -eq 'status') {
    $result = Invoke-RestMethod -Uri "$BaseUrl/lua/status"
} elseif ($Action -eq 'events') {
    $result = Invoke-RestMethod -Uri "$BaseUrl/lua/events?after=$After"
} else {
    $body = @{ action = $Action }
    if ($Peer) { $body.peer = $Peer }
    if ($Action -eq 'eval') { $body.code = $Value }
    if ($Action -eq 'load' -or $Action -eq 'unload') { $body.file = $Value }
    $result = Invoke-RestMethod -Uri "$BaseUrl/lua" -Method Post -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes(($body | ConvertTo-Json -Compress)))
}
$result | ConvertTo-Json -Depth 32
