[CmdletBinding(DefaultParameterSetName = 'Watch')]
param(
    [Parameter(ParameterSetName = 'Watch')]
    [ValidateRange(1, 120)]
    [int]$DurationSeconds = 35,

    [Parameter(Mandatory, ParameterSetName = 'Review')]
    [datetime]$Since,

    [Parameter(ParameterSetName = 'Review')]
    [datetime]$Until = (Get-Date),

    [string]$LogDirectory = (Join-Path $env:APPDATA 'discord/logs')
)

$ErrorActionPreference = 'Stop'
if ($PSCmdlet.ParameterSetName -eq 'Watch') {
    $Since = Get-Date
    Write-Host "Join the Discord voice channel now. Observing for $DurationSeconds seconds."
    Start-Sleep -Seconds $DurationSeconds
    $Until = Get-Date
}
if ($Until -lt $Since) { throw 'The end of the observation must follow its start.' }
$timestampFormat = 'yyyy-MM-dd HH:mm:ss.fff'
$culture = [Globalization.CultureInfo]::InvariantCulture
$prefix = '^\[(?<time>\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3})\].*?\[RTCConnection[^\]]*\]\s*(?<message>.*)$'

$readLogs = 0
$sequence = 0
$events = foreach ($name in @('renderer_js.old.log', 'renderer_js.log')) {
    $path = Join-Path $LogDirectory $name
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { continue }
    try {
        $lines = Get-Content -LiteralPath $path -Encoding UTF8 -Tail 25000
    } catch {
        throw 'Could not read a Discord renderer log.'
    }
    $readLogs++
    foreach ($line in $lines) {
        if ($line -notmatch $prefix) { continue }
        $message = $Matches['message']
        $time = [datetime]::MinValue
        if (![datetime]::TryParseExact($Matches['time'], $timestampFormat, $culture, 'None', [ref]$time) -or
            $time -lt $Since -or $time -gt $until) { continue }

        # Emit only fixed event names and the numeric WebSocket close code.
        $labels = switch -Regex ($message) {
            '^Connecting to RTC server\b' { 'Voice server connection requested' }
            '^Connected to RTC server\b' { 'RTC server reported connected' }
            '^RTC connected to .* server:' { 'Media server reported connected' }
            '^Sending UDP .* to RTC server\b' { 'Discord logged sending voice UDP' }
            '^RTC connection state:.*[=-]>\s*RTC_CONNECTED\s*$' { 'Discord reached RTC_CONNECTED' }
            '^RTC connection state:.*[=-]>\s*RTC_DISCONNECTED\s*$' { 'Discord reached RTC_DISCONNECTED' }
            '\berror\b.{0,100}\bwebsocket\b|\bwebsocket\b.{0,100}\berror\b' { 'Voice WebSocket error' }
            '^Disconnected from RTC server\b.*\bcode:\s*(?<code>[1-4]\d{3})\b' { "Voice WebSocket closed ($($Matches['code']))" }
        }
        foreach ($label in $labels) {
            [pscustomobject]@{ Time = $time; Order = $sequence; Event = $label }
            $sequence++
        }
    }
}

if ($readLogs -eq 0) { throw 'No Discord renderer log found. Launch the desktop Discord client first.' }
if (!$events) { Write-Output 'No recognized voice events in this interval.'; return }

$events | Sort-Object Time, Order | ForEach-Object {
    '{0}  {1}' -f $_.Time.ToString($timestampFormat, $culture), $_.Event
}
